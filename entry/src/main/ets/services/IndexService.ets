import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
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
  SaveStatus,
  SearchRequest,
  SearchResult,
  cloneIssue
} from '../core/Models';
import { SearchControl, SearchIndex } from '../core/SearchIndex';
import { ExcludeMatcher, DEFAULT_EXCLUDES, normalizeExcludeRule } from '../core/ExcludeRules';
import {
  dirOfPath,
  joinPath,
  makeFileRecord,
  nameOfPath,
  pathTag,
  rootDisplayName,
  stableHash
} from '../core/FileClassifier';
import { validateNewName } from '../core/RenameRules';
import { SaveScheduler } from '../core/SaveScheduler';
import { shouldAutoFull } from '../core/ScanPolicy';
import { GateKind, GateLease, OperationGate, gateBusyMessage } from '../core/OperationGate';
import {
  APPLY_BATCH_RECORDS,
  COMPACT_BATCH_RECORDS,
  MAX_SCAN_RECORDS,
  MAX_STORED_ISSUES,
  RENAME_JOURNAL_MAX_AGE_MS
} from '../core/Limits';
import {
  describeRenameFsError,
  errorCodeOf,
  isNotFoundError,
  isPermissionDeniedError,
  messageForRenameError,
  renameExistsMessage
} from '../core/FileErrors';
import { logError, logWarn } from '../common/Log';
import {
  ScanCancelDecision,
  ScanCancelToken,
  decideScanCancel,
  scanCancelDeferredMessage,
  scanCancelledMessage
} from '../core/ScanControl';
import { ChunkWriteResult, writeAllChunks } from '../core/ChunkWrite';
import {
  RenameJournalEntry,
  RenamePhase,
  RenameRecoveryAction,
  RenameRecoveryDecision,
  decodeRenameJournal,
  decideRenameRecovery,
  encodeRenameJournal,
  nextCopyChunk,
  removeRenameEntry,
  setRenamePhase,
  upsertRenameEntry
} from '../core/RenameJournal';
import { FileSystemScanner, ScanHooks, ScanOutput, ScanRequest } from './FileSystemScanner';
import { SystemFs } from './SystemFs';
import { PermissionOutcome, PermissionService } from './PermissionService';
import { IndexPersistence, LoadResult, PersistedSnapshot } from './Persistence';


/**
 * 重命名走「复制 + 删除原文件」回退路径时的回调。
 * 回调都在调用方的执行上下文中触发；isCancelled 返回 true 时会在下一个分块处中止复制。
 */
export class RenameCopyHooks {
  onCopyStart: ((totalBytes: number) => void) | null = null;
  onCopyProgress: ((copiedBytes: number, totalBytes: number) => void) | null = null;
  isCancelled: (() => boolean) | null = null;
}

export class InitResult {
  total: number = 0;
  /** 初始化未执行：当前有扫描或其他修改操作占用索引服务（busy 为 true，界面据此提示稍后重试） */
  busy: boolean = false;
  message: string = '';
  cacheCorrupted: boolean = false;
  cacheMessage: string = '';
  /** 快照中被剔除的无效或重复条目数（>0 表示缓存已自动修复并继续可用） */
  repairedEntries: number = 0;
  /** 本次启动按重命名日志自动回滚或完成的未决重命名数量 */
  recoveredRenames: number = 0;
  needsAuthCount: number = 0;
}

export class AddRootResult {
  ok: boolean = false;
  /** 未执行：当前正在扫描或执行其他修改操作（message 为统一 busy 提示） */
  busy: boolean = false;
  existed: boolean = false;
  persistent: boolean = false;
  message: string = '';
  root: IndexRoot | null = null;
}

export class RenameResult {
  ok: boolean = false;
  /** 未执行：当前正在扫描或执行其他修改操作（message 为统一 busy 提示） */
  busy: boolean = false;
  message: string = '';
  /** 重命名后的新记录（同时已写入内存索引与缓存） */
  renamed: FileRecord | null = null;
  /** 重命名成功但索引缓存写盘失败时为 false，界面据此给出提示 */
  saved: boolean = true;
  /** 是否走了「复制为新文件 + 删除原文件」的回退路径（此时新文件的修改时间为副本时间） */
  usedCopyFallback: boolean = false;
}

/** 无附加数据的修改类操作（移除索引位置、清理异常）的统一结果 */
export class MutationResult {
  ok: boolean = false;
  /** 未执行：当前正在扫描或执行其他修改操作（message 为统一 busy 提示） */
  busy: boolean = false;
  message: string = '';
}

/** 复制回退单次尝试的结果（内部使用） */
class CopyOutcome {
  ok: boolean = false;
  message: string = '';
  /** 非致命提示（例如重命名日志清理失败），界面会附在成功提示后 */
  warning: string = '';
  /** 副本写入磁盘后的真实大小（字节） */
  size: number = 0;
  /** 副本写入磁盘后的真实修改时间（毫秒，索引口径） */
  mtime: number = 0;
}

/** 恢复阶段对某个路径的探测结果 */
class PathProbe {
  exists: boolean = false;
  /** 无法确定（被拒绝访问等）：此时应延后处理而不是按「不存在」判断 */
  unknown: boolean = false;
  size: number = -1;
  mtimeMs: number = -1;
}

class RecoveryReport {
  completed: number = 0;
  rolledBack: number = 0;
  deferred: number = 0;
  expired: number = 0;
  failed: number = 0;
  notes: string[] = [];

  handled(): number {
    return this.completed + this.rolledBack + this.failed;
  }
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
  private gate: OperationGate = new OperationGate();
  private lastSaveOk: boolean = true;
  private lastSaveMessage: string = '';
  private scheduler: SaveScheduler = new SaveScheduler();
  private saveTimer: number = -1;
  private saveInFlight: Promise<void> | null = null;
  private onSaveSettled: (() => void) | null = null;
  private idleCompactTimer: number = -1;

  constructor(context: common.UIAbilityContext) {
    this.context = context;
    this.persistence = new IndexPersistence(context);
    this.excludes = DEFAULT_EXCLUDES.slice();
  }

  /** 清空所有由快照恢复的内存状态（损坏或加载异常时回到干净的空索引） */
  private resetLoadedState(): void {
    this.roots = [];
    this.excludes = DEFAULT_EXCLUDES.slice();
    this.issues = [];
    this.dirCaches = new Map();
    this.index.load([]);
  }

  /** 把已通过结构校验的快照应用到内存；任何异常由调用方按缓存损坏处理 */
  private applySnapshot(snap: PersistedSnapshot): void {
    this.roots = snap.roots;
    this.excludes = this.cleanRules(snap.excludes);
    this.issues = snap.issues;
    this.dirCaches = new Map();
    for (let i = 0; i < snap.dirCaches.length; i++) {
      const entry: DirCacheEntry = snap.dirCaches[i];
      this.dirCaches.set(entry.path, entry);
    }
    this.index.load(snap.records);
  }

  /**
   * 初始化索引服务：整个流程持有互斥租约（含授权激活与重命名日志恢复的 await），
   * 期间其它扫描 / 修改类操作一律返回 busy；若当前已有操作占用则本次不执行并返回 busy。
   */
  async init(): Promise<InitResult> {
    const init: InitResult = new InitResult();
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      init.busy = true;
      init.message = gateBusyMessage(this.gate.activeKind());
      init.total = this.index.size();
      return init;
    }
    try {
      await this.runInit(init);
    } finally {
      this.gate.release(lease.token);
    }
    return init;
  }

  /** init 的实际流程；调用方必须已持有索引服务的互斥租约 */
  private async runInit(init: InitResult): Promise<void> {
    // 只有本次启动确实改变了持久化状态（修复缓存 / 授权激活结果变化 / 新增异常）才写盘，
    // 避免启动时无条件整份重写快照（磁盘异常时也不会因为无改动而误报「索引未能写入缓存」）
    let changed: boolean = false;
    const load: LoadResult = this.persistence.load();
    this.resetLoadedState();
    if (load.ok && load.snapshot !== null) {
      try {
        this.applySnapshot(load.snapshot);
      } catch (error) {
        // 结构校验通过后仍出现未预期异常（理论上不应发生）：按缓存损坏隔离坏文件，从空索引启动
        const err: Error = error as Error;
        logError('init', 'applySnapshot failed: ' + (err.message !== undefined && err.message.length > 0 ?
          err.message : 'unknown') + ' snapshot=' + pathTag(this.persistence.getPath()));
        this.resetLoadedState();
        this.persistence.quarantine();
        init.cacheCorrupted = true;
        init.cacheMessage = '索引缓存损坏，已备份原文件并重新建立空索引';
        changed = true;
        this.pushIssue(new IndexIssue('cache_' + Date.now().toString(36), Date.now(), IssueCode.CACHE_CORRUPTED,
          this.persistence.getPath(), init.cacheMessage, '',
          err.message !== undefined && err.message.length > 0 ? err.message : '快照应用阶段异常'));
      }
      if (!init.cacheCorrupted && load.droppedEntries > 0) {
        init.repairedEntries = load.droppedEntries;
        changed = true;
        this.pushIssue(new IndexIssue('repair_' + Date.now().toString(36), Date.now(), IssueCode.CACHE_REPAIRED,
          this.persistence.getPath(),
          '索引缓存中发现 ' + load.droppedEntries.toString() + ' 条无效或重复条目，已自动忽略并继续使用其余索引',
          '', '本次启动后的保存会写回修复后的快照'));
      }
      if (!init.cacheCorrupted && load.migratedFrom > 0) {
        // 旧版本快照已按迁移链升级：写回新格式，避免每次启动重复迁移
        changed = true;
        this.pushIssue(new IndexIssue('migrate_' + Date.now().toString(36), Date.now(), IssueCode.CACHE_REPAIRED,
          this.persistence.getPath(),
          '索引缓存已从旧版本（v' + load.migratedFrom.toString() + '）自动迁移到当前格式', '', ''));
      }
    } else if (load.corrupted) {
      init.cacheCorrupted = true;
      init.cacheMessage = load.message;
      changed = true;
      this.pushIssue(new IndexIssue('cache_' + Date.now().toString(36), Date.now(), IssueCode.CACHE_CORRUPTED,
        this.persistence.getPath(), '索引缓存损坏，已备份原文件并重新建立空索引', '', load.message));
    }
    // 隐私残留清理：损坏隔离文件含全部文件名与路径，仅保留最新 1 份（失败不影响启动）
    await this.persistence.cleanupQuarantine(1);

    // 应用/设备重启后，已持久化的授权必须显式激活；失败则保留缓存可搜索，但标记「需要重新授权」
    const sigBefore: string = this.rootsSignature();
    const issuesBefore: number = this.issues.length;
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
    // 上次重命名若在「复制 → 删除原文件」回退途中被中断，按日志自动回滚（保留原文件）或完成迁移
    const recovery: RecoveryReport = this.recoverPendingRenames();
    if (recovery.handled() > 0) {
      init.recoveredRenames = recovery.completed + recovery.rolledBack;
      const parts: string[] = [];
      if (recovery.completed > 0) {
        parts.push('完成 ' + recovery.completed.toString() + ' 项');
      }
      if (recovery.rolledBack > 0) {
        parts.push('回滚 ' + recovery.rolledBack.toString() + ' 项');
      }
      if (recovery.failed > 0) {
        parts.push('待重试 ' + recovery.failed.toString() + ' 项');
      }
      this.pushIssue(new IndexIssue('rename_' + Date.now().toString(36), Date.now(), IssueCode.RENAME_RECOVERED,
        '', '上次重命名被意外中断，已自动恢复（' + parts.join('，') + '）', '',
        recovery.notes.length > 0 ? recovery.notes.join('；') : '原文件与索引已自动对齐'));
    }
    init.total = this.index.size();
    if (this.rootsSignature() !== sigBefore || this.issues.length !== issuesBefore) {
      changed = true;
    }
    // 仅在状态确已变化时安排一次去抖落盘（不阻塞当前启动流程）
    if (changed) {
      this.requestPersist();
    }
  }

  /** 根目录持久化相关字段签名：用于判断 init 的授权激活阶段是否改变了需要落盘的状态 */
  private rootsSignature(): string {
    const parts: string[] = [];
    for (let i = 0; i < this.roots.length; i++) {
      const root: IndexRoot = this.roots[i];
      parts.push(root.id + '|' + root.status + '|' + root.error + '|' + (root.writable ? '1' : '0') + '|' +
        root.persistent.toString());
    }
    return parts.join(';');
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

  /** 最新的异常在前；返回逐条克隆的副本，调用方修改返回值不影响内部状态（P2-4） */
  getIssues(): IndexIssue[] {
    const out: IndexIssue[] = [];
    for (let i = this.issues.length - 1; i >= 0; i--) {
      out.push(cloneIssue(this.issues[i]));
    }
    return out;
  }

  getStats(): IndexStats {
    return this.index.stats();
  }

  /** 是否正在扫描（含跨多个根目录的批量扫描，根目录之间保持为 true） */
  isScanning(): boolean {
    return this.gate.isScanning();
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

  /**
   * 协作式检索：大索引下分片处理并在片间让出事件循环，避免长时间占用 UI 线程。
   * shouldCancel 返回 true 时尽快中止并返回 null（调用方丢弃结果，例如已有更新的输入）。
   */
  async searchAsync(request: SearchRequest, shouldCancel: () => boolean): Promise<SearchResult | null> {
    const control: SearchControl = new SearchControl();
    control.shouldCancel = shouldCancel;
    control.yieldFn = () => this.yieldToUi();
    control.chunkSize = 20000;
    const result: SearchResult | null = await this.index.searchCooperative(request, control);
    if (this.index.needsCompact()) {
      // 检索期间被推迟的墓碑清理：检索结束后转入空闲分批重建，不阻塞当前检索返回
      this.scheduleIdleCompaction(120);
    }
    return result;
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
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: AddRootResult = new AddRootResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return await this.addRootLocked(uriText);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** addRoot 的实际流程；调用方必须已持有修改类租约 */
  private async addRootLocked(uriText: string): Promise<AddRootResult> {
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
    this.requestPersist();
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
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: AddRootResult = new AddRootResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return await this.reauthorizeRootLocked(rootId, uriText);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** reauthorizeRoot 的实际流程；调用方必须已持有修改类租约 */
  private async reauthorizeRootLocked(rootId: string, uriText: string): Promise<AddRootResult> {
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
    this.requestPersist();
    result.ok = true;
    result.persistent = outcome.ok;
    result.root = this.cloneRoot(root);
    result.message = outcome.ok ? '' : '已重新授权，但仅本次会话有效';
    return result;
  }

  /** 移除索引位置；扫描 / 其它修改进行中时返回 busy 结果，避免与扫描结果写回竞争 */
  async removeRoot(rootId: string): Promise<MutationResult> {
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: MutationResult = new MutationResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return await this.removeRootLocked(rootId);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** removeRoot 的实际流程；调用方必须已持有修改类租约 */
  private async removeRootLocked(rootId: string): Promise<MutationResult> {
    const result: MutationResult = new MutationResult();
    let index: number = -1;
    for (let i = 0; i < this.roots.length; i++) {
      if (this.roots[i].id === rootId) {
        index = i;
        break;
      }
    }
    if (index < 0) {
      result.message = '索引位置不存在';
      return result;
    }
    const root: IndexRoot = this.roots[index];
    this.index.removeRoot(root.id);
    this.removeCacheUnder(root.path);
    this.roots.splice(index, 1);
    this.clearIssuesForRoot(root.id);
    if (root.persistent) {
      await PermissionService.revokeRead(root.uri);
    }
    this.requestPersist();
    result.ok = true;
    result.message = '已移除索引位置及其本地缓存';
    return result;
  }

  // ------------------------------------------------------------------
  // 重命名（真实改名 + 索引与缓存同步更新）
  // ------------------------------------------------------------------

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
  private applyRenameToIndex(rec: FileRecord, newPath: string,
    actualSize: number = -1, actualMtime: number = -1): FileRecord {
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
      // 复制回退会生成新文件（新的 inode / mtime），索引必须采用副本的真实元数据，避免与磁盘不一致
      const size: number = actualSize >= 0 ? actualSize : rec.size;
      const mtime: number = actualMtime >= 0 ? actualMtime : rec.mtime;
      renamed = makeFileRecord(newPath, false, size, mtime, rec.rootId);
      this.index.removePath(oldPath);
      this.index.addRecord(renamed);
    }
    // 父目录 mtime 与子项列表已变化：移除其快照，下次 F5 增量扫描会重新列举该目录
    this.dirCaches.delete(rec.dir);
    return renamed;
  }

  // ------------------------------------------------------------------
  // 重命名回退日志（崩溃恢复）
  // ------------------------------------------------------------------

  private renameJournalPath(): string {
    return this.context.filesDir + '/flashfind-rename-journal.json';
  }

  private readRenameJournal(): RenameJournalEntry[] {
    try {
      const path: string = this.renameJournalPath();
      if (!fs.accessSync(path)) {
        return [];
      }
      return decodeRenameJournal(fs.readTextSync(path));
    } catch (error) {
      return [];
    }
  }

  /** 原子写入日志（临时文件 + fsync + rename）；内容为空时保留空日志文件 */
  private writeRenameJournal(entries: RenameJournalEntry[]): boolean {
    const path: string = this.renameJournalPath();
    const tmp: string = path + '.tmp';
    const text: string = encodeRenameJournal(entries, Date.now());
    let fd: number = -1;
    try {
      this.removeFileQuietly(tmp);
      const encoder: util.TextEncoder = new util.TextEncoder();
      const bytes: Uint8Array = encoder.encodeInto(text);
      const total: number = bytes.length;
      const buffer: ArrayBuffer = bytes.buffer as ArrayBuffer;
      const file: fs.File = fs.openSync(tmp, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fd = file.fd;
      const outcome: ChunkWriteResult = writeAllChunks(total, (offset: number, length: number): number => {
        return fs.writeSync(fd, buffer.slice(offset, offset + length));
      });
      if (!outcome.ok) {
        throw new Error(outcome.message);
      }
      fs.fsyncSync(fd);
      fs.closeSync(fd);
      fd = -1;
      fs.renameSync(tmp, path);
      return true;
    } catch (error) {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (closeError) {
          // 忽略关闭异常
        }
      }
      this.removeFileQuietly(tmp);
      return false;
    }
  }

  /** 删除文件并确认其确实不存在；true 表示路径上已无该文件 */
  private removeFileQuietly(path: string): boolean {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (error) {
      // 不存在或删除失败：交由下面的复查给出结论
    }
    try {
      return !fs.accessSync(path);
    } catch (error) {
      return isNotFoundError(error as Object);
    }
  }

  /** 探测路径状态：存在性、大小与修改时间；无法确定（如拒绝访问）时标记 unknown 以便延后处理 */
  private probePath(path: string): PathProbe {
    const probe: PathProbe = new PathProbe();
    try {
      if (!fs.accessSync(path)) {
        return probe;
      }
      const st: fs.Stat = fs.statSync(path);
      probe.exists = true;
      probe.size = st.size;
      probe.mtimeMs = Math.round(st.mtime * 1000);
      return probe;
    } catch (error) {
      if (isNotFoundError(error as Object)) {
        return probe;
      }
      probe.unknown = true;
      return probe;
    }
  }

  private clearRenameJournalEntry(oldPath: string): boolean {
    return this.writeRenameJournal(removeRenameEntry(this.readRenameJournal(), oldPath));
  }

  private updateRenameJournalPhase(oldPath: string, phase: string): boolean {
    return this.writeRenameJournal(setRenamePhase(this.readRenameJournal(), oldPath, phase));
  }

  private rootIdForPath(path: string): string {
    for (let i = 0; i < this.roots.length; i++) {
      const root: IndexRoot = this.roots[i];
      const matched: boolean = root.path === '/' ? path.length > 1 : path.startsWith(root.path + '/');
      if (matched) {
        return root.id;
      }
    }
    return '';
  }

  /** 把「磁盘上新文件已存在、原文件已不在」的重命名补记到内存索引（幂等） */
  private applyRecoveredRename(entry: RenameJournalEntry, size: number, mtimeMs: number): void {
    const actualSize: number = size >= 0 ? size : entry.size;
    const actualMtime: number = mtimeMs >= 0 ? mtimeMs : entry.mtime;
    try {
      const rec: FileRecord | null = this.index.getRecord(entry.oldPath);
      if (rec !== null && !rec.isDir) {
        this.applyRenameToIndex(rec, entry.newPath, actualSize, actualMtime);
        return;
      }
      if (this.index.getRecord(entry.newPath) !== null) {
        return;
      }
      const rootId: string = this.rootIdForPath(entry.newPath);
      if (rootId.length === 0) {
        // 新路径不在任何已添加的索引位置内：不做登记，交给后续扫描
        return;
      }
      this.index.addRecord(makeFileRecord(entry.newPath, false, actualSize, actualMtime, rootId));
      this.dirCaches.delete(dirOfPath(entry.newPath));
    } catch (error) {
      // 索引迁移失败不影响磁盘上的文件：下次刷新该目录即可重建
    }
  }

  /**
   * 启动时按重命名日志恢复上次被中断的回退式重命名：
   *   - REMOVE_NEW：删除未提交的副本，原文件保持不动（索引无需变化）；
   *   - COMPLETE：原文件已删、副本已在，把索引迁移到新路径并采用副本的真实元数据；
   *   - 无法判定 / 目录暂不可访问：不改动任何文件，必要时保留日志下次再试。
   */
  private recoverPendingRenames(): RecoveryReport {
    const report: RecoveryReport = new RecoveryReport();
    const pending: RenameJournalEntry[] = this.readRenameJournal();
    if (pending.length === 0) {
      return report;
    }
    const remaining: RenameJournalEntry[] = [];
    let journalDirty: boolean = false;
    for (let i = 0; i < pending.length; i++) {
      const entry: RenameJournalEntry = pending[i];
      const dirProbe: PathProbe = this.probePath(dirOfPath(entry.oldPath));
      if (!dirProbe.exists || dirProbe.unknown) {
        // 所在目录当前不可访问（未授权 / 卷未挂载 / 已删除）：先延后，超过保留期再放弃
        if (Date.now() - entry.startedAt > RENAME_JOURNAL_MAX_AGE_MS) {
          report.expired++;
          journalDirty = true;
        } else {
          remaining.push(entry);
          report.deferred++;
        }
        continue;
      }
      const oldProbe: PathProbe = this.probePath(entry.oldPath);
      const newProbe: PathProbe = this.probePath(entry.newPath);
      if (oldProbe.unknown || newProbe.unknown) {
        remaining.push(entry);
        report.deferred++;
        continue;
      }
      const decision: RenameRecoveryDecision = decideRenameRecovery(entry, oldProbe.exists, newProbe.exists,
        newProbe.exists ? newProbe.size : -1);
      if (decision.action === RenameRecoveryAction.REMOVE_NEW) {
        if (this.removeFileQuietly(entry.newPath)) {
          report.rolledBack++;
          journalDirty = true;
          report.notes.push(decision.reason + '：' + entry.newPath);
        } else {
          // 删除失败：保留日志，下次启动再试
          remaining.push(entry);
          report.failed++;
          report.notes.push('未能清理未完成的副本（下次启动将重试）：' + entry.newPath);
        }
        continue;
      }
      if (decision.action === RenameRecoveryAction.COMPLETE) {
        this.applyRecoveredRename(entry, newProbe.size, newProbe.mtimeMs);
        report.completed++;
        journalDirty = true;
        report.notes.push(decision.reason + '：' + entry.newPath);
        continue;
      }
      // NONE：保留磁盘现状，由后续扫描对齐索引；日志条目不再需要
      journalDirty = true;
      if (decision.reason.length > 0) {
        report.notes.push(decision.reason + '：' + entry.newPath);
      }
    }
    if (journalDirty) {
      this.writeRenameJournal(remaining);
    }
    return report;
  }

  private yieldToUi(): Promise<void> {
    return new Promise<void>((resolve: () => void) => {
      setTimeout(() => {
        resolve();
      }, 0);
    });
  }

  /** 安排一次空闲的协作式索引重建（墓碑清理 / 倒排重建）；无需要或已安排时直接返回 */
  private scheduleIdleCompaction(delayMs: number): void {
    if (this.idleCompactTimer >= 0 || !this.index.needsCompact()) {
      return;
    }
    this.idleCompactTimer = setTimeout(() => {
      this.idleCompactTimer = -1;
      this.runIdleCompaction();
    }, delayMs);
  }

  private async runIdleCompaction(): Promise<void> {
    if (this.gate.isBusy()) {
      this.scheduleIdleCompaction(200);
      return;
    }
    let rebuilt: boolean = false;
    try {
      rebuilt = await this.index.compactCooperative(() => this.yieldToUi(), COMPACT_BATCH_RECORDS);
    } catch (error) {
      // 结构重建失败不影响已有索引可用性（旧结构仍然完整），下次再试
      return;
    }
    if (!rebuilt && this.index.needsCompact() && !this.gate.isBusy()) {
      // 重建期间索引被修改（本次放弃替换），稍后重试
      this.scheduleIdleCompaction(80);
    }
  }

  /** 回滚一次失败的复制：删除副本；清理失败时保留日志并明确告知用户手动删除的路径 */
  private rollbackCopy(oldPath: string, newPath: string, reason: string, cancelled: boolean = false): CopyOutcome {
    const out: CopyOutcome = new CopyOutcome();
    const headline: string = cancelled ? '已取消重命名，原文件未改动' :
      '重命名失败：' + reason + '，已取消操作，原文件未改动';
    if (this.removeFileQuietly(newPath)) {
      this.clearRenameJournalEntry(oldPath);
      out.message = headline;
    } else {
      // 副本残留且无法删除：保留日志，下次启动继续尝试清理
      out.message = headline + '；但未能自动清理新建的副本，请手动删除：' + newPath;
    }
    return out;
  }

  /**
   * 直接 rename 被系统授权拒绝时的文件回退：流式复制为新名称 → 校验大小与原文件未变 →
   * fsync → 删除原文件。全程由重命名日志保护：任何一步失败或进程中断，下次启动都能
   * 判定是回滚（删除副本、保留原文件）还是完成（原文件已删、迁移索引）。
   * 复制过程通过 hooks 报告进度并响应取消；取消/失败都会清理未提交的副本。
   */
  private async renameFileByCopy(oldPath: string, newPath: string,
    hooks: RenameCopyHooks | null): Promise<CopyOutcome> {
    const out: CopyOutcome = new CopyOutcome();
    let oldStat: fs.Stat;
    try {
      oldStat = fs.statSync(oldPath);
    } catch (error) {
      out.message = describeRenameFsError(error as Object, '重命名失败：无法读取原文件信息');
      return out;
    }
    const total: number = oldStat.size;
    const oldMtime: number = oldStat.mtime;

    // 1. 写日志：此后任意时刻中断都能被启动恢复识别
    const entry: RenameJournalEntry = new RenameJournalEntry();
    entry.oldPath = oldPath;
    entry.newPath = newPath;
    entry.size = total;
    entry.mtime = Math.round(oldMtime * 1000);
    entry.phase = RenamePhase.COPYING;
    entry.startedAt = Date.now();
    if (!this.writeRenameJournal(upsertRenameEntry(this.readRenameJournal(), entry))) {
      out.message = '重命名失败：无法写入重命名日志，已取消操作，原文件未改动';
      return out;
    }

    // 2. 流式复制（1 MiB 分块，支持进度与取消，让出 UI 线程）
    let srcFd: number = -1;
    let dstFd: number = -1;
    let copied: number = 0;
    let failure: string = '';
    let cancelled: boolean = false;
    try {
      srcFd = fs.openSync(oldPath, fs.OpenMode.READ_ONLY).fd;
      dstFd = fs.openSync(newPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC).fd;
      if (hooks !== null && hooks.onCopyStart !== null) {
        hooks.onCopyStart(total);
      }
      while (copied < total) {
        if (hooks !== null && hooks.isCancelled !== null && hooks.isCancelled()) {
          cancelled = true;
          break;
        }
        const want: number = nextCopyChunk(copied, total);
        const buffer: ArrayBuffer = new ArrayBuffer(want);
        const readBytes: number = fs.readSync(srcFd, buffer);
        if (readBytes <= 0) {
          failure = '读取原文件时提前结束（文件可能已被其他程序修改）';
          break;
        }
        const chunk: ArrayBuffer = readBytes === want ? buffer : buffer.slice(0, readBytes);
        let written: number = 0;
        while (written < readBytes) {
          const n: number = fs.writeSync(dstFd, written === 0 ? chunk : chunk.slice(written));
          if (n <= 0) {
            failure = '写入新文件失败（存储空间不足或目标不可写）';
            break;
          }
          written += n;
        }
        if (failure.length > 0) {
          break;
        }
        copied += readBytes;
        // 每个 1 MiB 分块都回报一次进度：大文件从第一块起就有可见反馈
        if (hooks !== null && hooks.onCopyProgress !== null) {
          hooks.onCopyProgress(copied, total);
        }
        await this.yieldToUi();
      }
      if (failure.length === 0 && !cancelled) {
        // 副本必须真正落盘后才能删除原文件
        fs.fsyncSync(dstFd);
      }
    } catch (error) {
      failure = describeRenameFsError(error as Object, '复制文件失败');
    } finally {
      if (srcFd >= 0) {
        try {
          fs.closeSync(srcFd);
        } catch (closeError) {
          // 忽略关闭异常
        }
      }
      if (dstFd >= 0) {
        try {
          fs.closeSync(dstFd);
        } catch (closeError) {
          // 忽略关闭异常
        }
      }
    }
    if (cancelled) {
      return this.rollbackCopy(oldPath, newPath, '', true);
    }
    if (failure.length > 0) {
      return this.rollbackCopy(oldPath, newPath, failure);
    }

    // 3. 校验：副本大小与原文件一致，且复制期间原文件未被修改
    let newStat: fs.Stat | null = null;
    let oldAfter: fs.Stat | null = null;
    try {
      newStat = fs.statSync(newPath);
      oldAfter = fs.statSync(oldPath);
    } catch (error) {
      newStat = null;
    }
    if (newStat === null || oldAfter === null) {
      return this.rollbackCopy(oldPath, newPath, '无法核对复制结果');
    }
    if (newStat.size !== total) {
      return this.rollbackCopy(oldPath, newPath,
        '复制后的文件大小与原文件不一致（期望 ' + total.toString() + ' 字节，实际 ' + newStat.size.toString() + ' 字节）');
    }
    if (oldAfter.size !== total || oldAfter.mtime !== oldMtime) {
      return this.rollbackCopy(oldPath, newPath, '复制期间原文件被其他程序修改');
    }

    // 4. 进入提交阶段：先记录「即将删除原文件」，此后中断按已完成处理
    if (!this.updateRenameJournalPhase(oldPath, RenamePhase.DELETING_OLD)) {
      return this.rollbackCopy(oldPath, newPath, '无法更新重命名日志');
    }
    try {
      fs.unlinkSync(oldPath);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      const detail: string = err !== undefined && err !== null && err.message !== undefined && err.message.length > 0 ?
        '（' + err.message + '）' : '';
      return this.rollbackCopy(oldPath, newPath, '无法删除原文件' + detail);
    }

    // 5. 完成：清理日志（失败也无妨，下次启动按「已完成」幂等核对）
    out.ok = true;
    out.size = newStat.size;
    out.mtime = Math.round(newStat.mtime * 1000);
    if (!this.clearRenameJournalEntry(oldPath)) {
      out.warning = '重命名日志清理失败，下次启动会自动核对索引';
    }
    return out;
  }

  /**
   * 重命名索引中的文件 / 文件夹。
   * 仅允许在用户已授权（并具备写入能力）的索引位置内操作；不会移动文件位置。
   * 优先使用系统 rename（原子操作）；部分设备上文件夹授权只允许读写文件内容、不允许改目录项时，
   * 文件会回退为「同目录复制 + 校验 + 删除原文件」（见 renameFileByCopy），文件夹则提示到文件管理器中处理。
   */
  async renameRecord(oldPath: string, newName: string, hooks: RenameCopyHooks | null = null): Promise<RenameResult> {
    // 互斥租约覆盖整个重命名过程（含复制回退的 await 与落盘），期间扫描 / 其它修改一律 busy
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: RenameResult = new RenameResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return await this.renameRecordLocked(oldPath, newName, hooks);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** renameRecord 的实际流程；调用方必须已持有修改类租约 */
  private async renameRecordLocked(oldPath: string, newName: string, hooks: RenameCopyHooks | null): Promise<RenameResult> {
    const result: RenameResult = new RenameResult();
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
        result.message = renameExistsMessage(newName);
        return result;
      }
    }
    let copyOutcome: CopyOutcome | null = null;
    try {
      fs.renameSync(oldPath, newPath);
    } catch (error) {
      if (isPermissionDeniedError(error as Object)) {
        logWarn('rename', 'denied rootId=' + rec.rootId + ' code=' + errorCodeOf(error as Object).toString() +
          ' old=' + pathTag(oldPath) + ' new=' + pathTag(newPath) + ' isDir=' + (rec.isDir ? '1' : '0'));
        if (rec.isDir) {
          result.message = '当前系统授权不支持在闪搜内重命名文件夹，请打开所在位置后在文件管理器中重命名（其中的文件可在此直接重命名）';
          return result;
        }
        if (caseOnlyRename) {
          result.message = '当前系统授权不支持仅修改名称大小写，请改为其他名称或在文件管理器中操作';
          return result;
        }
        copyOutcome = await this.renameFileByCopy(oldPath, newPath, hooks);
        if (!copyOutcome.ok) {
          logWarn('rename', 'copy-fallback failed: ' + copyOutcome.message + ' new=' + pathTag(newPath));
          result.message = copyOutcome.message;
          return result;
        }
        result.usedCopyFallback = true;
      } else {
        logWarn('rename', 'failed rootId=' + rec.rootId + ' code=' + errorCodeOf(error as Object).toString() +
          ' old=' + pathTag(oldPath) + ' new=' + pathTag(newPath));
        result.message = messageForRenameError(error as Object, newName);
        return result;
      }
    }
    try {
      const moved: FileRecord = copyOutcome !== null ?
        this.applyRenameToIndex(rec, newPath, copyOutcome.size, copyOutcome.mtime) :
        this.applyRenameToIndex(rec, newPath);
      result.saved = await this.persistNow();
      result.ok = true;
      result.renamed = moved;
      if (copyOutcome !== null && copyOutcome.warning.length > 0) {
        result.message = '已重命名为「' + newName + '」，' + copyOutcome.warning;
      }
      return result;
    } catch (error) {
      // 极端情况：文件已改名但索引更新异常，提示用户重建索引以恢复一致
      const err: BusinessError = error as BusinessError;
      logError('rename', 'apply-index failed rootId=' + rec.rootId + ' new=' + pathTag(newPath) + ' message=' +
        (err.message !== undefined ? err.message : 'unknown'));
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

  /**
   * 开启一次跨多个根目录的批量扫描：整体持有批量租约，根目录之间不释放，
   * 期间修改类操作与另一次扫描一律返回 busy。返回批次令牌；0 表示当前有操作进行中。
   * 调用方必须在结束时调用 endScanBatch(token) 释放（建议放在 finally 中）。
   */
  beginScanBatch(): number {
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.SCAN_BATCH, Date.now());
    return lease === null ? 0 : lease.token;
  }

  /** 结束批量扫描并释放批次租约；token 不是当前生效的批次令牌时返回 false 且不改变占用状态 */
  endScanBatch(token: number): boolean {
    if (!this.gate.isBatch(token)) {
      return false;
    }
    return this.gate.release(token);
  }

  /**
   * 扫描单个根目录。
   * batchToken > 0 且为当前生效的批量租约令牌时沿用该批次租约（批量扫描内部调用）；
   * 否则（未传令牌或令牌已失效）自行获取单根扫描租约，若索引服务已被占用则返回 busy 报告。
   * cancel 为用户取消令牌（可为 null）：
   * - 进入时已请求取消：不扫描，返回 cancelled=true；
   * - 枚举阶段收到取消：立即中止并丢弃结果，索引、目录快照、根目录状态与异常列表均保持更新前的内容，
   *   不写盘（report.cancelled=true，errorMessage 为停止提示）；
   * - 写入阶段收到取消：当前根目录的结果完整写入并落盘以保证索引一致，随后返回
   *   cancelled=true 且 cancelDeferred=true（调用方不再继续后续根目录）。
   */
  async scanRoot(rootId: string, full: boolean, hooks: ScanHooks, batchToken: number = 0,
    cancel: ScanCancelToken | null = null): Promise<ScanReport> {
    const report: ScanReport = new ScanReport();
    report.rootId = rootId;
    const root: IndexRoot | null = this.findRoot(rootId);
    if (root === null) {
      report.fatal = true;
      report.errorMessage = '索引位置不存在';
      return report;
    }
    report.rootName = root.name;
    if (cancel !== null && cancel.isRequested()) {
      report.cancelled = true;
      report.errorMessage = scanCancelledMessage(root.name);
      hooks.onProgress(this.makeProgress(root, ScanPhase.CANCELLED, 0, 0, 0, root.path, Date.now()));
      return report;
    }
    let lease: GateLease | null = null;
    if (!this.gate.permitsScan(batchToken)) {
      lease = this.gate.tryAcquire(GateKind.ROOT_SCAN, Date.now());
      if (lease === null) {
        report.fatal = true;
        report.busy = true;
        report.errorMessage = gateBusyMessage(this.gate.activeKind());
        return report;
      }
    }
    const startedAt: number = Date.now();
    // 原地修改兜底：增量请求距上次完整校验超过阈值时自动升级为完整校验（时钟回拨不触发）
    const autoFull: boolean = !full && shouldAutoFull(root, startedAt);
    report.autoFull = autoFull;
    const wantFull: boolean = full || autoFull;

    const oldCache: Map<string, DirCacheEntry> = wantFull ? new Map() : this.collectCacheUnder(root.path);
    // 请求增量但没有任何目录快照时，自动升级为全量，保证结果完整
    const effectiveFull: boolean = wantFull || oldCache.size === 0 || root.lastFullScanAt === 0;
    report.full = effectiveFull;

    try {
      hooks.onProgress(this.makeProgress(root, ScanPhase.ENUMERATING, 0, 0, 0, root.path, startedAt));
      const output: ScanOutput = await FileSystemScanner.scan(
        new ScanRequest(root, this.excludes.slice(), oldCache, effectiveFull, hooks, new SystemFs(),
          MAX_SCAN_RECORDS, cancel));
      report.dirsVisited = output.dirsVisited;
      report.dirsSkipped = output.dirsSkipped;
      report.recordsSeen = output.recordsSeen;
      report.durationMs = output.durationMs;

      if (output.cancelled) {
        return this.finishCancelledScan(report, root, hooks, startedAt);
      }
      // 枚举刚结束、写入尚未开始时才到达的取消请求同样生效：丢弃本次结果，索引保持原状
      if (decideScanCancel(cancel, ScanPhase.ENUMERATING, Date.now()) === ScanCancelDecision.ABORT) {
        return this.finishCancelledScan(report, root, hooks, startedAt);
      }

      if (output.fatal) {
        report.fatal = true;
        report.errorMessage = output.fatalMessage;
        report.issueCount = output.issues.length;
        root.status = output.fatalCode === IssueCode.PERMISSION_DENIED ? RootStatus.NEEDS_AUTH : RootStatus.UNAVAILABLE;
        root.error = output.fatalMessage;
        this.replaceIssuesForRoot(root.id, output.issues);
        report.saveOk = await this.persistNow();
        hooks.onProgress(this.makeProgress(root, ScanPhase.DONE, output.dirsVisited, output.dirsSkipped,
          output.recordsSeen, root.path, startedAt));
        return report;
      }

      // 扫描结果分批写入索引：每批之间让出事件循环并上报应用进度，
      // 批量期间不触发同步 compact（墓碑清理与倒排重建交给扫描结束后的空闲协作式重建）
      const totalUpserts: number = output.upserts.length;
      const applyProgress = (applied: number): void => {
        const p: ScanProgress = this.makeProgress(root, ScanPhase.APPLYING, output.dirsVisited,
          output.dirsSkipped, output.recordsSeen, root.path, startedAt);
        p.applied = applied;
        p.applyTotal = totalUpserts;
        hooks.onProgress(p);
      };
      applyProgress(0);
      let cancelDeferred: boolean = false;
      this.index.beginBulk();
      try {
        if (effectiveFull) {
          this.index.removeRoot(root.id);
        } else {
          this.index.applyRemovals(output.removedPaths, output.removedPrefixes);
        }
        for (let from = 0; from < totalUpserts; from += APPLY_BATCH_RECORDS) {
          // 写入阶段收到取消请求：不再中途丢弃（半写会破坏索引一致性），
          // 但标记 cancelDeferred，写完当前根目录后由调用方停止后续根目录
          if (cancel !== null && cancel.isRequested()) {
            cancelDeferred = true;
          }
          const to: number = Math.min(totalUpserts, from + APPLY_BATCH_RECORDS);
          this.index.addRecordsBatch(output.upserts, root.id, from, to);
          applyProgress(to);
          await this.yieldToUi();
        }
      } finally {
        this.index.endBulk(true);
      }
      if (cancel !== null && cancel.isRequested()) {
        cancelDeferred = true;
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
      const ok: boolean = await this.persistNow();
      report.saveOk = ok;
      if (cancel !== null && cancel.isRequested()) {
        cancelDeferred = true;
      }
      if (cancelDeferred) {
        report.cancelled = true;
        report.cancelDeferred = true;
        report.errorMessage = scanCancelDeferredMessage(root.name);
        hooks.onProgress(this.makeProgress(root, ScanPhase.CANCELLED, output.dirsVisited, output.dirsSkipped,
          output.recordsSeen, root.path, startedAt));
      } else {
        hooks.onProgress(this.makeProgress(root, ScanPhase.DONE, output.dirsVisited, output.dirsSkipped,
          output.recordsSeen, root.path, startedAt));
      }
      // 空闲时再分批清理墓碑并重建倒排，避免扫描收尾瞬间阻塞界面
      this.scheduleIdleCompaction(0);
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
      report.saveOk = await this.persistNow();
      return report;
    } finally {
      if (lease !== null) {
        this.gate.release(lease.token);
      }
    }
  }

  /**
   * 枚举阶段取消的收尾：不改动索引、目录快照、根目录状态与异常列表，也不写盘，
   * 仅填充报告并上报 CANCELLED 进度（旧索引继续可用）。
   */
  private finishCancelledScan(report: ScanReport, root: IndexRoot, hooks: ScanHooks, startedAt: number): ScanReport {
    report.cancelled = true;
    report.errorMessage = scanCancelledMessage(root.name);
    hooks.onProgress(this.makeProgress(root, ScanPhase.CANCELLED, report.dirsVisited, report.dirsSkipped,
      report.recordsSeen, root.path, startedAt));
    return report;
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
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: ExcludeChangeResult = new ExcludeChangeResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return this.addExcludeLocked(rawRule);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** addExclude 的实际流程；调用方必须已持有修改类租约 */
  private addExcludeLocked(rawRule: string): ExcludeChangeResult {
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
    this.requestPersist();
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
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: ExcludeChangeResult = new ExcludeChangeResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      return this.removeExcludeLocked(rawRule);
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** removeExclude 的实际流程；调用方必须已持有修改类租约 */
  private removeExcludeLocked(rawRule: string): ExcludeChangeResult {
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
    this.requestPersist();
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

  /** 清空全部异常记录；扫描 / 其它修改进行中时返回 busy 结果 */
  clearIssues(): MutationResult {
    const lease: GateLease | null = this.gate.tryAcquire(GateKind.MUTATE, Date.now());
    if (lease === null) {
      const busy: MutationResult = new MutationResult();
      busy.busy = true;
      busy.message = gateBusyMessage(this.gate.activeKind());
      return busy;
    }
    try {
      this.issues = [];
      this.requestPersist();
      const result: MutationResult = new MutationResult();
      result.ok = true;
      result.message = '已清除异常记录';
      return result;
    } finally {
      this.gate.release(lease.token);
    }
  }

  /** 注册保存状态变化回调（每次保存结束回填 lastSaveOk/lastSaveMessage 后触发，用于刷新横幅） */
  setOnSaveSettled(callback: () => void): void {
    this.onSaveSettled = callback;
  }

  /**
   * 标记状态已修改并安排保存：
   * 默认去抖合并（SAVE_DEBOUNCE_MS，连续修改最多等待 SAVE_MAX_WAIT_MS），
   * immediate=true 时跳过去抖立即保存。实际写盘在 TaskPool 工作线程完成，不阻塞 UI 线程。
   */
  requestPersist(immediate: boolean = false): void {
    const delay: number = this.scheduler.request(Date.now(), immediate);
    if (delay >= 0) {
      this.armSaveTimer(delay);
    }
  }

  private armSaveTimer(delay: number): void {
    this.clearSaveTimer();
    this.saveTimer = setTimeout(() => {
      this.saveTimer = -1;
      this.kickScheduledSave();
    }, delay);
  }

  private clearSaveTimer(): void {
    if (this.saveTimer !== -1) {
      clearTimeout(this.saveTimer);
      this.saveTimer = -1;
    }
  }

  private kickScheduledSave(): void {
    if (this.saveInFlight !== null) {
      // 写入完成后 finishSave 会按 scheduler.complete() 的返回值重新安排
      return;
    }
    const now: number = Date.now();
    if (!this.scheduler.take(now)) {
      const next: number = this.scheduler.nextDelay(now);
      if (next >= 0) {
        this.armSaveTimer(next);
      }
      return;
    }
    this.startSave();
  }

  /** 构建快照并在后台线程写盘；返回的 Promise 在保存状态回填后完成 */
  private startSave(): Promise<void> {
    const snapshot: PersistedSnapshot = this.buildSnapshot();
    const task: Promise<void> = this.persistence.saveAsync(snapshot)
      .then((status: SaveStatus) => {
        this.finishSave(status);
      })
      .catch((error: BusinessError) => {
        const status: SaveStatus = new SaveStatus();
        status.ok = false;
        status.message = (error !== undefined && error !== null && error.message !== undefined &&
          error.message.length > 0) ? error.message : '写入索引缓存失败';
        this.finishSave(status);
      });
    this.saveInFlight = task;
    return task;
  }

  private finishSave(status: SaveStatus): void {
    this.saveInFlight = null;
    this.lastSaveOk = status.ok;
    this.lastSaveMessage = status.message;
    if (!status.ok) {
      logError('persist', 'save failed: ' + (status.message.length > 0 ? status.message : 'unknown'));
    }
    const next: number = this.scheduler.complete(Date.now());
    if (next >= 0) {
      this.armSaveTimer(next);
    }
    if (this.onSaveSettled !== null) {
      this.onSaveSettled();
    }
  }

  /**
   * 状态已变更：标记 dirty 并立即写入磁盘，等待完成后返回是否成功。
   * 重命名 / 扫描收尾等“改完就要落盘”的路径必须走这里——只调 flushSave 的话，
   * 若此前没有未落盘的修改，dirty 为 false，flushSave 会直接跳过而不写盘。
   */
  async persistNow(): Promise<boolean> {
    this.requestPersist(true);
    return await this.flushSave();
  }

  /**
   * 立即把未落盘的修改写入磁盘并等待完成（页面退出前使用；也会等待在途保存）。
   * 若没有待落盘的修改（dirty=false）则直接返回上次保存结果，不产生写盘。
   * 若已有保存在途会先等待其结束；等待期间产生的新修改也会一并写入，返回最终保存是否成功。
   */
  async flushSave(): Promise<boolean> {
    this.clearSaveTimer();
    while (true) {
      if (this.saveInFlight !== null) {
        await this.saveInFlight;
        this.clearSaveTimer();
        continue;
      }
      if (!this.scheduler.isDirty()) {
        break;
      }
      if (!this.scheduler.take(Date.now(), true)) {
        break;
      }
      await this.startSave();
      this.clearSaveTimer();
    }
    return this.lastSaveOk;
  }

  /**
   * 构建待持久化的快照（P2-4）：
   * - roots / issues 深拷贝，避免后台写盘或调用方修改影响内部状态；
   * - records 只读引用（records 规模可达数十万，逐条克隆成本过高；仅用于同步序列化，不得修改）；
   * - dirCaches 浅拷贝数组（条目本身只读）。
   */
  private buildSnapshot(): PersistedSnapshot {
    const snapshot: PersistedSnapshot = new PersistedSnapshot();
    snapshot.roots = this.getRoots();
    snapshot.excludes = this.excludes.slice();
    snapshot.records = this.index.exportRecords();
    const caches: DirCacheEntry[] = [];
    this.dirCaches.forEach((entry: DirCacheEntry) => {
      caches.push(entry);
    });
    snapshot.dirCaches = caches;
    const issuesCopy: IndexIssue[] = [];
    for (let i = 0; i < this.issues.length; i++) {
      issuesCopy.push(cloneIssue(this.issues[i]));
    }
    snapshot.issues = issuesCopy;
    return snapshot;
  }
}
