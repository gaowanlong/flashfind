import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import {
  DirCacheEntry,
  ExcludeChangeResult,
  FileRecord,
  IndexIssue,
  IndexRoot,
  IndexStats,
  IssueCode,
  RootStatus,
  ScanPhase,
  ScanProgress,
  ScanReport,
  SearchRequest,
  SearchResult
} from '../core/Models';
import { SearchIndex } from '../core/SearchIndex';
import { ExcludeMatcher, DEFAULT_EXCLUDES, normalizeExcludeRule } from '../core/ExcludeRules';
import { joinPath, makeFileRecord, nameOfPath, normalizeDirPath, rootDisplayName, stableHash } from '../core/FileClassifier';
import { validateNewName } from '../core/RenameRules';
import { FileSystemScanner, ScanHooks, ScanOutput, ScanRequest } from './FileSystemScanner';
import { PermissionOutcome, PermissionService } from './PermissionService';
import { IndexPersistence, LoadResult, PersistedSnapshot } from './Persistence';

const MAX_STORED_ISSUES: number = 80;

export class InitResult {
  total: number = 0;
  cacheCorrupted: boolean = false;
  cacheMessage: string = '';
  needsAuthCount: number = 0;
}

export class AddRootResult {
  ok: boolean = false;
  existed: boolean = false;
  persistent: boolean = false;
  message: string = '';
  root: IndexRoot | null = null;
}

export class RenameResult {
  ok: boolean = false;
  message: string = '';
  /** 重命名后的新记录（同时已写入内存索引与缓存） */
  renamed: FileRecord | null = null;
  /** 重命名成功但索引缓存写盘失败时为 false，界面据此给出提示 */
  saved: boolean = true;
}

let scanProgressSeq: number = 0;

/**
 * 索引服务（应用层编排）
 * ------------------------------------------------------------------
 * 持有 SearchIndex、根目录列表、排除规则、目录快照与异常列表，
 * 串行化扫描任务，并负责把扫描输出应用到索引、更新元数据与原子落盘。
 * UI 只与本类交互，不直接触碰文件系统或搜索内核。
 */
export class IndexService {
  private context: common.UIAbilityContext;
  private persistence: IndexPersistence;
  private index: SearchIndex = new SearchIndex();
  private roots: IndexRoot[] = [];
  private excludes: string[] = [];
  private dirCaches: Map<string, DirCacheEntry> = new Map();
  private issues: IndexIssue[] = [];
  private scanning: boolean = false;
  private lastSaveOk: boolean = true;
  private lastSaveMessage: string = '';

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.persistence = new IndexPersistence(context);
    this.excludes = DEFAULT_EXCLUDES.slice();
  }

  async init(): Promise<InitResult> {
    const init = new InitResult();
    const load: LoadResult = this.persistence.load();
    if (load.ok && load.snapshot !== null) {
      const snap: PersistedSnapshot = load.snapshot;
      this.roots = snap.roots;
      this.excludes = this.cleanRules(snap.excludes);
      this.issues = snap.issues;
      this.dirCaches = new Map();
      for (let i = 0; i < snap.dirCaches.length; i++) {
        const entry: DirCacheEntry = snap.dirCaches[i];
        if (entry !== null && entry !== undefined && entry.path !== undefined) {
          this.dirCaches.set(entry.path, entry);
        }
      }
      this.index.load(snap.records);
    } else {
      this.roots = [];
      this.excludes = DEFAULT_EXCLUDES.slice();
      this.issues = [];
      this.dirCaches = new Map();
      this.index.load([]);
      if (load.corrupted) {
        init.cacheCorrupted = true;
        init.cacheMessage = load.message;
        this.pushIssue(new IndexIssue('cache_' + Date.now().toString(36), Date.now(), IssueCode.CACHE_CORRUPTED,
          this.persistence.getPath(), '索引缓存损坏，已备份原文件并重新建立空索引', '', load.message));
      }
    }

    // 应用/设备重启后，已持久化的授权必须显式激活；失败则保留缓存可搜索，但标记「需要重新授权」
    for (let i = 0; i < this.roots.length; i++) {
      const root: IndexRoot = this.roots[i];
      if (root.persistent) {
        const outcome: PermissionOutcome = await PermissionService.activateRead(root.uri);
        if (outcome.ok) {
          root.error = '';
          root.writable = outcome.writable;
          if (root.status !== RootStatus.EMPTY) {
            root.status = RootStatus.READY;
          }
        } else {
          root.status = RootStatus.NEEDS_AUTH;
          root.error = '持久化授权已失效，请重新授权';
          init.needsAuthCount++;
          this.pushIssue(new IndexIssue('auth_' + root.id, Date.now(), IssueCode.PERMISSION_DENIED, root.path,
            '「' + root.name + '」需要重新授权，当前仍可搜索上次缓存', root.id, outcome.message));
        }
      } else {
        root.status = RootStatus.NEEDS_AUTH;
        root.error = '上次为临时授权，重启后需重新授权';
        init.needsAuthCount++;
        this.pushIssue(new IndexIssue('auth_' + root.id, Date.now(), IssueCode.PERMISSION_DENIED, root.path,
          '「' + root.name + '」需要重新授权，当前仍可搜索上次缓存', root.id, '会话级授权不会跨进程保留'));
      }
    }
    init.total = this.index.size();
    // 记录激活后的状态（失败也不会抛出）
    this.persist();
    return init;
  }

  private cleanRules(rules: string[]): string[] {
    const out: string[] = [];
    for (let i = 0; i < rules.length; i++) {
      const clean: string = normalizeExcludeRule(rules[i]);
      if (clean.length > 0 && out.indexOf(clean) < 0) {
        out.push(clean);
      }
    }
    return out;
  }

  // ------------------------------------------------------------------
  // 读取状态（返回副本，避免 UI 直接修改内部状态）
  // ------------------------------------------------------------------

  private cloneRoot(root: IndexRoot): IndexRoot {
    const copy: IndexRoot = new IndexRoot();
    copy.id = root.id;
    copy.uri = root.uri;
    copy.path = root.path;
    copy.name = root.name;
    copy.addedAt = root.addedAt;
    copy.lastScanAt = root.lastScanAt;
    copy.lastFullScanAt = root.lastFullScanAt;
    copy.scanDurationMs = root.scanDurationMs;
    copy.fileCount = root.fileCount;
    copy.folderCount = root.folderCount;
    copy.persistent = root.persistent;
    copy.writable = root.writable === true;
    copy.status = root.status;
    copy.error = root.error;
    return copy;
  }

  getRoots(): IndexRoot[] {
    const out: IndexRoot[] = [];
    for (let i = 0; i < this.roots.length; i++) {
      out.push(this.cloneRoot(this.roots[i]));
    }
    return out;
  }

  getRoot(rootId: string): IndexRoot | null {
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        return this.cloneRoot(this.roots[i]);
      }
    }
    return null;
  }

  getExcludes(): string[] {
    return this.excludes.slice();
  }

  /** 最新的异常在前 */
  getIssues(): IndexIssue[] {
    return this.issues.slice().reverse();
  }

  getStats(): IndexStats {
    return this.index.stats();
  }

  isScanning(): boolean {
    return this.scanning;
  }

  wasLastSaveOk(): boolean {
    return this.lastSaveOk;
  }

  getLastSaveMessage(): string {
    return this.lastSaveMessage;
  }

  search(request: SearchRequest): SearchResult {
    return this.index.search(request);
  }

  rebuildStructures(): void {
    this.index.rebuildStructures();
  }

  // ------------------------------------------------------------------
  // 根目录管理
  // ------------------------------------------------------------------

  private generateRootId(path: string): string {
    let id: string = 'root_' + stableHash(path);
    let suffix: number = 1;
    while (this.roots.some((r: IndexRoot) => r.id === id)) {
      suffix++;
      id = 'root_' + stableHash(path) + '_' + suffix.toString();
    }
    return id;
  }

  private removeCacheUnder(prefix: string): number {
    let removed: number = 0;
    const keys: string[] = [];
    this.dirCaches.forEach((entry: DirCacheEntry, key: string) => {
      if (key === prefix || key.startsWith(prefix + '/')) {
        keys.push(key);
      }
    });
    for (let i = 0; i < keys.length; i++) {
      if (this.dirCaches.delete(keys[i])) {
        removed++;
      }
    }
    return removed;
  }

  private collectCacheUnder(prefix: string): Map<string, DirCacheEntry> {
    const out: Map<string, DirCacheEntry> = new Map();
    this.dirCaches.forEach((entry: DirCacheEntry, key: string) => {
      if (key === prefix || key.startsWith(prefix + '/')) {
        out.set(key, entry);
      }
    });
    return out;
  }

  /**
   * 添加系统 Picker 返回的目录 URI。
   * 先尝试持久化只读授权；失败时仍添加为会话级根目录，并记录 PERSIST_FAILED 异常。
   */
  async addRoot(uriText: string): Promise<AddRootResult> {
    const result: AddRootResult = new AddRootResult();
    const cleanUri: string = uriText.trim();
    const path: string = PermissionService.pathFromUri(cleanUri);
    if (cleanUri.length === 0 || path.length === 0) {
      result.message = '无效的文件夹地址';
      return result;
    }
    for (let i = 0; i < this.roots.length; i++) {
      const existing: IndexRoot = this.roots[i];
      if (existing.path === path || existing.uri === cleanUri) {
        result.ok = true;
        result.existed = true;
        result.persistent = existing.persistent;
        result.root = this.cloneRoot(existing);
        result.message = '该文件夹已在索引中';
        return result;
      }
    }
    const root: IndexRoot = new IndexRoot();
    root.id = this.generateRootId(path);
    root.uri = cleanUri;
    root.path = path;
    root.name = rootDisplayName(path);
    root.addedAt = Date.now();
    root.status = RootStatus.EMPTY;
    const outcome: PermissionOutcome = await PermissionService.persistRead(cleanUri);
    root.persistent = outcome.ok;
    root.writable = outcome.writable;
    this.roots.push(root);
    if (!outcome.ok) {
      this.pushIssue(new IndexIssue('persist_' + root.id, Date.now(), IssueCode.PERSIST_FAILED, path,
        '「' + root.name + '」未能持久化授权，重启应用后需重新授权', root.id, outcome.message));
    }
    this.persist();
    result.ok = true;
    result.persistent = outcome.ok;
    result.root = this.cloneRoot(root);
    result.message = outcome.ok ? '' : '已添加，但未能持久化授权，重启后需重新授权';
    return result;
  }

  /**
   * 重新授权已有根目录：用户重新选择文件夹后可指向新路径。
   * 若路径变化，会清除旧根目录的索引与缓存；若路径相同，仅续期授权并清空错误。
   */
  async reauthorizeRoot(rootId: string, uriText: string): Promise<AddRootResult> {
    const result: AddRootResult = new AddRootResult();
    let root: IndexRoot | null = null;
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        root = this.roots[i];
        break;
      }
    }
    if (root === null) {
      result.message = '索引位置不存在';
      return result;
    }
    const cleanUri: string = uriText.trim();
    const newPath: string = PermissionService.pathFromUri(cleanUri);
    if (newPath.length === 0) {
      result.message = '无效的文件夹地址';
      return result;
    }
    const outcome: PermissionOutcome = await PermissionService.persistRead(cleanUri);
    const oldUri: string = root.uri;
    const oldPath: string = root.path;
    if (oldPath !== newPath) {
      this.index.removeRoot(root.id);
      this.removeCacheUnder(oldPath);
      root.path = newPath;
      root.name = rootDisplayName(newPath);
      root.fileCount = 0;
      root.folderCount = 0;
      root.lastScanAt = 0;
      root.lastFullScanAt = 0;
      root.scanDurationMs = 0;
    }
    root.uri = cleanUri;
    root.persistent = outcome.ok;
    root.writable = outcome.writable;
    root.status = RootStatus.EMPTY;
    root.error = outcome.ok ? '' : '未能持久化授权';
    this.clearIssuesForRoot(root.id);
    if (!outcome.ok) {
      this.pushIssue(new IndexIssue('persist_' + root.id, Date.now(), IssueCode.PERSIST_FAILED, root.path,
        '「' + root.name + '」未能持久化授权，重启应用后需重新授权', root.id, outcome.message));
    }
    if (oldUri !== cleanUri) {
      await PermissionService.revokeRead(oldUri);
    }
    this.persist();
    result.ok = true;
    result.persistent = outcome.ok;
    result.root = this.cloneRoot(root);
    result.message = outcome.ok ? '' : '已重新授权，但仅本次会话有效';
    return result;
  }

  /** 移除索引位置；扫描进行中时拒绝，避免与扫描结果写回竞争 */
  async removeRoot(rootId: string): Promise<boolean> {
    if (this.scanning) {
      return false;
    }
    let index: number = -1;
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      return false;
    }
    const root: IndexRoot = this.roots[index];
    this.index.removeRoot(root.id);
    this.removeCacheUnder(root.path);
    this.roots.splice(index, 1);
    this.clearIssuesForRoot(root.id);
    if (root.persistent) {
      await PermissionService.revokeRead(root.uri);
    }
    this.persist();
    return true;
  }

  // ------------------------------------------------------------------
  // 重命名（真实改名 + 索引与缓存同步更新）
  // ------------------------------------------------------------------

  private describeRenameError(error: Object, newName: string): string {
    const err: BusinessError = error as BusinessError;
    const code: number = err.code === undefined ? -1 : err.code;
    const detail: string = err.message === undefined ? '' : err.message;
    if (code === 13900012 || code === 13900001 || code === 201) {
      return '没有重命名权限：请在「索引设置」中对所在文件夹点「重新授权」后再试';
    }
    if (code === 13900002) {
      return '原文件或文件夹已不存在，请按 F5 刷新索引后重试';
    }
    if (code === 13900015) {
      return '同一目录下已存在名为「' + newName + '」的项目';
    }
    if (code === 13900030) {
      return '名称过长（最多 255 字节）';
    }
    if (code === 13900027) {
      return '所在位置是只读文件系统，无法重命名';
    }
    return '重命名失败' + (detail.length > 0 ? '：' + detail : '');
  }

  /** 被重命名的目录本身或内部不能包含已添加的索引位置，否则会让该位置路径失效 */
  private conflictingRootFor(rec: FileRecord): IndexRoot | null {
    if (!rec.isDir) {
      return null;
    }
    for (let i = 0; i < this.roots.length; i++) {
      const root: IndexRoot = this.roots[i];
      if (root.path === rec.path || root.path.startsWith(rec.path + '/')) {
        return root;
      }
    }
    return null;
  }

  /**
   * 把内存索引与目录快照从旧路径迁移到新路径：
   *   - 文件：移除旧记录、写入新记录（类型 / 扩展名 / 高亮键随之更新）；
   *   - 文件夹：整棵子树记录按新前缀重建，目录快照的 key 与 path 同步迁移；
   *   - 父目录快照删除，下一次增量扫描会自然刷新该目录的签名。
   */
  private applyRenameToIndex(rec: FileRecord, newPath: string): FileRecord {
    const oldPath: string = rec.path;
    let renamed: FileRecord;
    if (rec.isDir) {
      const all: FileRecord[] = this.index.exportRecords();
      const movedRecords: FileRecord[] = [];
      for (let i = 0; i < all.length; i++) {
        const item: FileRecord = all[i];
        if (item.path === oldPath || item.path.startsWith(oldPath + '/')) {
          const nextPath: string = newPath + item.path.substring(oldPath.length);
          movedRecords.push(makeFileRecord(nextPath, item.isDir, item.size, item.mtime, item.rootId));
        }
      }
      this.index.removeByPrefix(oldPath);
      for (let i = 0; i < movedRecords.length; i++) {
        this.index.addRecord(movedRecords[i]);
      }

      const keys: string[] = [];
      this.dirCaches.forEach((entry: DirCacheEntry, key: string) => {
        if (key === oldPath || key.startsWith(oldPath + '/')) {
          keys.push(key);
        }
      });
      const movedCaches: DirCacheEntry[] = [];
      for (let i = 0; i < keys.length; i++) {
        const key: string = keys[i];
        const entry: DirCacheEntry | undefined = this.dirCaches.get(key);
        if (entry !== undefined) {
          this.dirCaches.delete(key);
          entry.path = newPath + key.substring(oldPath.length);
          movedCaches.push(entry);
        }
      }
      for (let i = 0; i < movedCaches.length; i++) {
        this.dirCaches.set(movedCaches[i].path, movedCaches[i]);
      }

      const existing: FileRecord | null = this.index.getRecord(newPath);
      renamed = existing !== null ? existing :
        makeFileRecord(newPath, true, 0, rec.mtime, rec.rootId);
    } else {
      renamed = makeFileRecord(newPath, false, rec.size, rec.mtime, rec.rootId);
      this.index.removePath(oldPath);
      this.index.addRecord(renamed);
    }
    // 父目录 mtime 与子项列表已变化：移除其快照，下次 F5 增量扫描会重新列举该目录
    this.dirCaches.delete(rec.dir);
    return renamed;
  }

  /** 系统授权拒绝直接修改目录项（rename 返回无权限）时的错误码判断 */
  private isRenameDenied(error: Object): boolean {
    const err: BusinessError = error as BusinessError;
    const code: number = err.code === undefined ? -1 : err.code;
    return code === 13900012 || code === 13900001 || code === 201;
  }

  /**
   * 直接 rename 被系统授权拒绝时的文件回退：同目录复制为新名称 → 校验大小一致 → 删除原文件。
   * 仅用于“改名”（不做跨目录移动）；任一步失败都会尽量回滚，保证原文件不被误删。
   * 返回空字符串表示成功，否则为给用户看的错误信息。
   */
  private async renameFileByCopy(oldPath: string, newPath: string): Promise<string> {
    try {
      await fs.copyFile(oldPath, newPath);
    } catch (error) {
      if (this.isRenameDenied(error as Object)) {
        return '没有重命名权限：请在「索引设置」中对所在文件夹点「重新授权」后再试';
      }
      const err: BusinessError = error as BusinessError;
      return '重命名失败' + (err.message !== undefined && err.message.length > 0 ? '：' + err.message : '');
    }
    let sameSize: boolean = false;
    try {
      sameSize = fs.statSync(oldPath).size === fs.statSync(newPath).size;
    } catch (error) {
      sameSize = false;
    }
    if (!sameSize) {
      try {
        fs.unlinkSync(newPath);
      } catch (error) {
      }
      return '重命名失败：复制后的文件大小与原文件不一致，已取消操作';
    }
    try {
      await fs.unlink(oldPath);
    } catch (error) {
      try {
        fs.unlinkSync(newPath);
      } catch (rollbackError) {
      }
      if (this.isRenameDenied(error as Object)) {
        return '没有重命名权限：请在「索引设置」中对所在文件夹点「重新授权」后再试';
      }
      const err: BusinessError = error as BusinessError;
      return '重命名失败：无法删除原文件' + (err.message !== undefined && err.message.length > 0 ? '（' + err.message + '）' : '');
    }
    return '';
  }

  /**
   * 重命名索引中的文件 / 文件夹。
   * 仅允许在用户已授权（并具备写入能力）的索引位置内操作；不会移动文件位置。
   * 优先使用系统 rename（原子操作）；部分设备上文件夹授权只允许读写文件内容、不允许改目录项时，
   * 文件会回退为“同目录复制 + 校验 + 删除原文件”，文件夹则提示到文件管理器中处理。
   */
  async renameRecord(oldPath: string, newName: string): Promise<RenameResult> {
    const result: RenameResult = new RenameResult();
    if (this.scanning) {
      result.message = '正在更新索引，请稍候再重命名';
      return result;
    }
    const rec: FileRecord | null = this.index.getRecord(oldPath);
    if (rec === null) {
      result.message = '该项目已不在索引中，请按 F5 刷新索引后重试';
      return result;
    }
    const invalid: string = validateNewName(newName, rec.name);
    if (invalid.length > 0) {
      result.message = invalid;
      return result;
    }
    const blocking: IndexRoot | null = this.conflictingRootFor(rec);
    if (blocking !== null) {
      result.message = '该文件夹包含已添加的索引位置「' + blocking.name + '」，请先在索引设置中调整后再重命名';
      return result;
    }
    const newPath: string = joinPath(rec.dir, newName);
    const caseOnlyRename: boolean = newPath.toLowerCase() === oldPath.toLowerCase();
    if (!caseOnlyRename) {
      let exists: boolean = false;
      try {
        exists = fs.accessSync(newPath);
      } catch (error) {
        exists = false;
      }
      if (exists) {
        result.message = '同一目录下已存在名为「' + newName + '」的项目';
        return result;
      }
    }
    try {
      fs.renameSync(oldPath, newPath);
    } catch (error) {
      if (this.isRenameDenied(error as Object)) {
        if (rec.isDir) {
          result.message = '当前系统授权不支持在闪搜内重命名文件夹，请打开所在位置后在文件管理器中重命名（其中的文件可在此直接重命名）';
          return result;
        }
        if (caseOnlyRename) {
          result.message = '当前系统授权不支持仅修改名称大小写，请改为其他名称或在文件管理器中操作';
          return result;
        }
        const fallbackError: string = await this.renameFileByCopy(oldPath, newPath);
        if (fallbackError.length > 0) {
          result.message = fallbackError;
          return result;
        }
      } else {
        result.message = this.describeRenameError(error as Object, newName);
        return result;
      }
    }
    try {
      const moved: FileRecord = this.applyRenameToIndex(rec, newPath);
      result.saved = this.persist();
      result.ok = true;
      result.renamed = moved;
      return result;
    } catch (error) {
      // 极端情况：文件已改名但索引更新异常，提示用户重建索引以恢复一致
      const err: BusinessError = error as BusinessError;
      result.message = '已重命名文件，但更新索引失败' + (err.message ? '：' + err.message : '') +
        '，请按 F5 刷新索引';
      result.ok = true;
      return result;
    }
  }

  /** 某根目录的增量扫描是否具备缓存条件 */
  canScanIncremental(rootId: string): boolean {
    const root: IndexRoot | null = this.findRoot(rootId);
    if (root === null) {
      return false;
    }
    const cache: Map<string, DirCacheEntry> = this.collectCacheUnder(root.path);
    return cache.size > 0 && (root.lastFullScanAt > 0 || root.lastScanAt > 0);
  }

  private findRoot(rootId: string): IndexRoot | null {
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        return this.roots[i];
      }
    }
    return null;
  }

  // ------------------------------------------------------------------
  // 扫描
  // ------------------------------------------------------------------

  async scanRoot(rootId: string, full: boolean, hooks: ScanHooks): Promise<ScanReport> {
    const report: ScanReport = new ScanReport();
    report.rootId = rootId;
    const root: IndexRoot | null = this.findRoot(rootId);
    if (root === null) {
      report.fatal = true;
      report.errorMessage = '索引位置不存在';
      return report;
    }
    report.rootName = root.name;
    if (this.scanning) {
      report.fatal = true;
      report.errorMessage = '正在更新索引，请稍候';
      return report;
    }
    this.scanning = true;
    const startedAt: number = Date.now();

    const oldCache: Map<string, DirCacheEntry> = full ? new Map() : this.collectCacheUnder(root.path);
    // 请求增量但没有任何目录快照时，自动升级为全量，保证结果完整
    const effectiveFull: boolean = full || oldCache.size === 0 || root.lastFullScanAt === 0;
    report.full = effectiveFull;

    try {
      hooks.onProgress(this.makeProgress(root, ScanPhase.ENUMERATING, 0, 0, 0, root.path, startedAt));
      const output: ScanOutput = await FileSystemScanner.scan(
        new ScanRequest(root, this.excludes.slice(), oldCache, effectiveFull, hooks));
      report.dirsVisited = output.dirsVisited;
      report.dirsSkipped = output.dirsSkipped;
      report.recordsSeen = output.recordsSeen;
      report.durationMs = output.durationMs;

      if (output.fatal) {
        report.fatal = true;
        report.errorMessage = output.fatalMessage;
        report.issueCount = output.issues.length;
        root.status = output.fatalCode === IssueCode.PERMISSION_DENIED ? RootStatus.NEEDS_AUTH : RootStatus.UNAVAILABLE;
        root.error = output.fatalMessage;
        this.replaceIssuesForRoot(root.id, output.issues);
        this.persist();
        report.saveOk = this.lastSaveOk;
        hooks.onProgress(this.makeProgress(root, ScanPhase.DONE, output.dirsVisited, output.dirsSkipped,
          output.recordsSeen, root.path, startedAt));
        return report;
      }

      hooks.onProgress(this.makeProgress(root, ScanPhase.APPLYING, output.dirsVisited, output.dirsSkipped,
        output.recordsSeen, root.path, startedAt));
      if (effectiveFull) {
        this.index.replaceRoot(root.id, output.upserts);
      } else {
        this.index.applyDelta(root.id, output.upserts, output.removedPaths, output.removedPrefixes);
      }

      // 更新目录快照：替换该根目录的全部缓存项
      this.removeCacheUnder(root.path);
      output.cache.forEach((entry: DirCacheEntry, key: string) => {
        this.dirCaches.set(key, entry);
      });

      const stats: IndexStats = this.index.countRoot(root.id);
      const finishedAt: number = Date.now();
      root.fileCount = stats.files;
      root.folderCount = stats.folders;
      root.lastScanAt = finishedAt;
      root.scanDurationMs = output.durationMs;
      if (effectiveFull) {
        root.lastFullScanAt = finishedAt;
      }
      root.status = RootStatus.READY;
      root.error = '';
      this.replaceIssuesForRoot(root.id, output.issues);

      report.upserts = output.upserts.length;
      report.removed = output.removedPaths.length + output.removedPrefixes.length;
      report.issueCount = output.issues.length;

      hooks.onProgress(this.makeProgress(root, ScanPhase.SAVING, output.dirsVisited, output.dirsSkipped,
        output.recordsSeen, root.path, startedAt));
      const ok: boolean = this.persist();
      report.saveOk = ok;
      hooks.onProgress(this.makeProgress(root, ScanPhase.DONE, output.dirsVisited, output.dirsSkipped,
        output.recordsSeen, root.path, startedAt));
      return report;
    } catch (error) {
      // 兜底：扫描/应用阶段出现未预期异常时，索引保持可用并明确提示
      const message: string = error instanceof Error ? error.message : '扫描过程出现未知异常';
      report.fatal = true;
      report.errorMessage = '索引更新异常：' + message;
      root.error = report.errorMessage;
      if (root.status !== RootStatus.NEEDS_AUTH) {
        root.status = RootStatus.UNAVAILABLE;
      }
      this.pushIssue(new IndexIssue('scan_' + Date.now().toString(36) + '_' + (++scanProgressSeq).toString(),
        Date.now(), IssueCode.IO_ERROR, root.path, report.errorMessage, root.id, ''));
      this.persist();
      return report;
    } finally {
      this.scanning = false;
    }
  }

  private makeProgress(root: IndexRoot, phase: ScanPhase, dirsVisited: number, dirsSkipped: number,
    recordsSeen: number, currentPath: string, startedAt: number): ScanProgress {
    const p: ScanProgress = new ScanProgress();
    p.rootId = root.id;
    p.rootName = root.name;
    p.phase = phase;
    p.dirsVisited = dirsVisited;
    p.dirsSkipped = dirsSkipped;
    p.filesSeen = recordsSeen;
    p.currentPath = currentPath;
    p.elapsedMs = Math.max(0, Date.now() - startedAt);
    return p;
  }

  // ------------------------------------------------------------------
  // 排除规则
  // ------------------------------------------------------------------

  private sameRule(a: string, b: string): boolean {
    if (a.includes('/') || b.includes('/')) {
      return a === b;
    }
    return a.toLowerCase() === b.toLowerCase();
  }

  private rebuildMatcher(): ExcludeMatcher {
    return new ExcludeMatcher(this.excludes);
  }

  private refreshRootCounts(): void {
    for (let i = 0; i < this.roots.length; i++) {
      const stats: IndexStats = this.index.countRoot(this.roots[i].id);
      this.roots[i].fileCount = stats.files;
      this.roots[i].folderCount = stats.folders;
    }
  }

  /**
   * 新增排除规则：立即从内存索引和目录快照中移除命中的目录子树。
   * 返回被移除的已索引记录数，便于界面提示「已隐藏 N 项」。
   */
  addExclude(rawRule: string): ExcludeChangeResult {
    const result: ExcludeChangeResult = new ExcludeChangeResult();
    const rule: string = normalizeExcludeRule(rawRule);
    if (rule.length === 0) {
      result.message = '请输入目录名或绝对路径';
      return result;
    }
    for (let i = 0; i < this.excludes.length; i++) {
      if (this.sameRule(this.excludes[i], rule)) {
        result.message = '该排除规则已存在';
        return result;
      }
    }
    this.excludes.push(rule);
    const matcher: ExcludeMatcher = this.rebuildMatcher();
    result.removedRecords = this.index.pruneWhere((rec: FileRecord) =>
      matcher.isRecordExcluded(rec.path, rec.name, rec.isDir));

    // 清理命中的目录快照，避免增量扫描再次进入
    const cacheKeys: string[] = [];
    this.dirCaches.forEach((entry: DirCacheEntry, key: string) => {
      if (matcher.isRecordExcluded(key, nameOfPath(key), true)) {
        cacheKeys.push(key);
      }
    });
    for (let i = 0; i < cacheKeys.length; i++) {
      this.dirCaches.delete(cacheKeys[i]);
    }
    this.refreshRootCounts();
    this.persist();
    result.changed = true;
    result.message = '已排除 "' + rule + '"' + (result.removedRecords > 0 ?
      '，隐藏 ' + result.removedRecords.toString() + ' 项' : '');
    return result;
  }

  /**
   * 删除排除规则：只修改规则并落盘；调用方应随后对所有可用根目录执行全量扫描，
   * 以便重新收录之前被跳过的目录。
   */
  removeExclude(rawRule: string): ExcludeChangeResult {
    const result: ExcludeChangeResult = new ExcludeChangeResult();
    const rule: string = normalizeExcludeRule(rawRule);
    let found: number = -1;
    for (let i = 0; i < this.excludes.length; i++) {
      if (this.sameRule(this.excludes[i], rule)) {
        found = i;
        break;
      }
    }
    if (found < 0) {
      result.message = '规则不存在';
      return result;
    }
    this.excludes.splice(found, 1);
    this.persist();
    result.changed = true;
    result.message = '已移除排除规则，将重新扫描以收录该目录';
    return result;
  }

  // ------------------------------------------------------------------
  // 异常列表与持久化
  // ------------------------------------------------------------------

  private pushIssue(issue: IndexIssue): void {
    // 同一根因（rootId + code + path）只保留最新一条，避免反复扫描产生警告刷屏
    for (let i = this.issues.length - 1; i >= 0; i--) {
      const old: IndexIssue = this.issues[i];
      if (old.code === issue.code && old.path === issue.path && old.rootId === issue.rootId) {
        this.issues.splice(i, 1);
      }
    }
    this.issues.push(issue);
    while (this.issues.length > MAX_STORED_ISSUES) {
      this.issues.shift();
    }
  }

  private replaceIssuesForRoot(rootId: string, fresh: IndexIssue[]): void {
    const kept: IndexIssue[] = [];
    for (let i = 0; i < this.issues.length; i++) {
      const issue: IndexIssue = this.issues[i];
      // 保留全局级异常（如缓存损坏）以及其他根目录的异常
      if (issue.rootId !== rootId) {
        kept.push(issue);
      }
    }
    this.issues = kept;
    for (let i = 0; i < fresh.length; i++) {
      this.issues.push(fresh[i]);
    }
    while (this.issues.length > MAX_STORED_ISSUES) {
      this.issues.shift();
    }
  }

  private clearIssuesForRoot(rootId: string): void {
    this.issues = this.issues.filter((issue: IndexIssue) => issue.rootId !== rootId);
  }

  clearIssues(): void {
    this.issues = [];
    this.persist();
  }

  clearGlobalIssues(): void {
    this.issues = this.issues.filter((issue: IndexIssue) => issue.rootId.length > 0);
    this.persist();
  }

  persist(): boolean {
    const snapshot: PersistedSnapshot = new PersistedSnapshot();
    snapshot.roots = this.roots;
    snapshot.excludes = this.excludes;
    snapshot.records = this.index.exportRecords();
    const caches: DirCacheEntry[] = [];
    this.dirCaches.forEach((entry: DirCacheEntry) => {
      caches.push(entry);
    });
    snapshot.dirCaches = caches;
    snapshot.issues = this.issues;
    const status = this.persistence.save(snapshot);
    this.lastSaveOk = status.ok;
    this.lastSaveMessage = status.message;
    return status.ok;
  }

  /** 供错误提示使用：将路径转为可读的根目录名 */
  displayRootName(rootPath: string): string {
    return rootDisplayName(normalizeDirPath(rootPath));
  }

  /** 计算子路径（主要供调试/测试） */
  childPath(parent: string, child: string): string {
    return joinPath(parent, child);
  }
}
