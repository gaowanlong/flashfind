import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { DirCacheEntry, FileRecord, IndexIssue, IndexRoot, IssueCode, ScanPhase, ScanProgress } from '../core/Models';
import { ExcludeMatcher } from '../core/ExcludeRules';
import { isSafeEntryName, joinPath, makeFileRecord } from '../core/FileClassifier';

const STAT_CHUNK: number = 32;
const MAX_DEPTH: number = 40;
const MAX_ISSUES: number = 40;
const YIELD_INTERVAL_MS: number = 12;
const PROGRESS_INTERVAL_MS: number = 70;
const SIG_SEP: string = '\u0001';

let issueSeq: number = 0;

export class ScanHooks {
  /** 扫描过程中节流上报进度，供 UI 展示「正在索引…」与当前目录 */
  onProgress: (progress: ScanProgress) => void = () => {
  };
}

export class ScanRequest {
  root: IndexRoot;
  rules: string[];
  /** 该根目录上一次扫描留下的目录快照；full=false 时用于跳过未变化目录 */
  dirCache: Map<string, DirCacheEntry>;
  /** true = 忽略缓存并重新枚举全部目录（首次索引 / 重建索引 / 排除规则变化后） */
  full: boolean;
  hooks: ScanHooks;

  constructor(root: IndexRoot, rules: string[], dirCache: Map<string, DirCacheEntry>, full: boolean, hooks: ScanHooks) {
    this.root = root;
    this.rules = rules;
    this.dirCache = dirCache;
    this.full = full;
    this.hooks = hooks;
  }
}

export class ScanOutput {
  rootId: string = '';
  full: boolean = true;
  fatal: boolean = false;
  fatalCode: IssueCode = IssueCode.IO_ERROR;
  fatalMessage: string = '';
  upserts: FileRecord[] = [];
  removedPaths: string[] = [];
  removedPrefixes: string[] = [];
  cache: Map<string, DirCacheEntry> = new Map();
  dirsVisited: number = 0;
  dirsSkipped: number = 0;
  recordsSeen: number = 0;
  issues: IndexIssue[] = [];
  durationMs: number = 0;
}

class ChildStat {
  name: string = '';
  ok: boolean = false;
  isDir: boolean = false;
  isSymbolicLink: boolean = false;
  size: number = 0;
  mtime: number = 0;
  code: number = 0;
  message: string = '';
}

class ScanState {
  root: IndexRoot;
  matcher: ExcludeMatcher;
  oldCache: Map<string, DirCacheEntry>;
  newCache: Map<string, DirCacheEntry> = new Map();
  full: boolean;
  hooks: ScanHooks;
  upserts: FileRecord[] = [];
  removedPaths: string[] = [];
  removedPrefixes: string[] = [];
  preservedPrefixes: string[] = [];
  issues: IndexIssue[] = [];
  suppressedIssues: number = 0;
  dirsVisited: number = 0;
  dirsSkipped: number = 0;
  filesSeen: number = 0;
  recordsSeen: number = 0;
  fatal: boolean = false;
  fatalCode: IssueCode = IssueCode.IO_ERROR;
  fatalMessage: string = '';
  startedAt: number = 0;
  lastYieldAt: number = 0;
  lastProgressAt: number = 0;
  currentPath: string = '';

  constructor(root: IndexRoot, matcher: ExcludeMatcher, oldCache: Map<string, DirCacheEntry>, full: boolean,
    hooks: ScanHooks) {
    this.root = root;
    this.matcher = matcher;
    this.oldCache = oldCache;
    this.full = full;
    this.hooks = hooks;
    this.startedAt = Date.now();
    this.lastYieldAt = this.startedAt;
    this.lastProgressAt = 0;
  }
}

function errorCode(error: Object): number {
  const err: BusinessError = error as BusinessError;
  return err.code === undefined ? -1 : err.code;
}

function errorMessage(error: Object): string {
  const err: BusinessError = error as BusinessError;
  return err.message === undefined ? '' : err.message;
}

function mapErrorCode(error: Object): IssueCode {
  const code: number = errorCode(error);
  // 201：权限校验失败；13900012：Permission denied；13900001：Operation not permitted
  if (code === 201 || code === 13900012 || code === 13900001) {
    return IssueCode.PERMISSION_DENIED;
  }
  if (code === 13900002) {
    return IssueCode.NOT_FOUND;
  }
  return IssueCode.IO_ERROR;
}

function issueFor(code: IssueCode): string {
  if (code === IssueCode.PERMISSION_DENIED) {
    return '没有访问权限，已跳过该目录';
  }
  if (code === IssueCode.NOT_FOUND) {
    return '目录不存在或已被移动';
  }
  return '读取失败，已跳过该目录';
}

function fatalMessageFor(root: IndexRoot, code: IssueCode): string {
  if (code === IssueCode.PERMISSION_DENIED) {
    return '无法访问「' + root.name + '」：没有读取权限，请重新授权';
  }
  if (code === IssueCode.NOT_FOUND) {
    return '索引位置「' + root.name + '」不存在或已被移动';
  }
  return '无法读取「' + root.name + '」，请检查目录是否可访问';
}

function nextIssueId(): string {
  issueSeq++;
  return 'iss_' + Date.now().toString(36) + '_' + issueSeq.toString();
}

function addIssue(state: ScanState, code: IssueCode, path: string, message: string, detail: string): void {
  if (state.issues.length >= MAX_ISSUES) {
    state.suppressedIssues++;
    return;
  }
  state.issues.push(new IndexIssue(nextIssueId(), Date.now(), code, path, message, state.root.id, detail));
}

function emitProgress(state: ScanState, force: boolean): void {
  const now: number = Date.now();
  if (!force && now - state.lastProgressAt < PROGRESS_INTERVAL_MS) {
    return;
  }
  state.lastProgressAt = now;
  const progress: ScanProgress = new ScanProgress();
  progress.rootId = state.root.id;
  progress.rootName = state.root.name;
  progress.phase = ScanPhase.ENUMERATING;
  progress.dirsVisited = state.dirsVisited;
  progress.dirsSkipped = state.dirsSkipped;
  progress.filesSeen = state.filesSeen;
  progress.currentPath = state.currentPath;
  progress.elapsedMs = now - state.startedAt;
  progress.issueCount = state.issues.length;
  state.hooks.onProgress(progress);
}

async function yieldToUi(state: ScanState): Promise<void> {
  const now: number = Date.now();
  if (now - state.lastYieldAt < YIELD_INTERVAL_MS) {
    return;
  }
  await new Promise<void>((resolve: () => void) => {
    setTimeout(() => {
      resolve();
    }, 0);
  });
  state.lastYieldAt = Date.now();
}

async function statChild(parentPath: string, name: string): Promise<ChildStat> {
  const result: ChildStat = new ChildStat();
  result.name = name;
  const fullPath: string = joinPath(parentPath, name);
  try {
    const st: fs.Stat = await fs.lstat(fullPath);
    result.ok = true;
    result.isDir = st.isDirectory();
    result.isSymbolicLink = st.isSymbolicLink();
    result.size = st.size;
    result.mtime = st.mtime * 1000;
  } catch (error) {
    result.ok = false;
    result.code = errorCode(error);
    result.message = errorMessage(error);
  }
  return result;
}

function copyPreservedCache(state: ScanState, output: ScanOutput): void {
  for (let i = 0; i < state.preservedPrefixes.length; i++) {
    const prefix: string = state.preservedPrefixes[i];
    state.oldCache.forEach((entry: DirCacheEntry, key: string) => {
      if (!output.cache.has(key) && (key === prefix || key.startsWith(prefix + '/'))) {
        output.cache.set(key, entry);
      }
    });
  }
}

/**
 * 目录扫描器
 * ------------------------------------------------------------------
 * 全量模式：忽略缓存，逐目录 listFile + lstat，返回完整的记录集合。
 * 增量模式：按目录 mtime 判断直接子项是否变化：
 *   - mtime 与缓存一致：不 listFile、不 lstat 文件，仅递归校验子目录（子目录内部可能变化）；
 *   - mtime 变化：重新 listFile，按「name|mtime|size」签名只 upsert 变化的直接子项，
 *     对被删除的直接子项输出 removedPaths / removedPrefixes（目录走整棵子树删除）。
 * 任何目录读取失败都只记录 Issue 并保留旧缓存子树，不会导致整次扫描失败或误删数据；
 * 只有根目录本身不可访问才标记 fatal，由 IndexService 保留旧索引并提示用户。
 */
export class FileSystemScanner {
  static async scan(request: ScanRequest): Promise<ScanOutput> {
    const startedAt: number = Date.now();
    const matcher: ExcludeMatcher = new ExcludeMatcher(request.rules);
    const state: ScanState = new ScanState(request.root, matcher, request.dirCache, request.full, request.hooks);
    const output: ScanOutput = new ScanOutput();
    output.rootId = request.root.id;
    output.full = request.full;

    await FileSystemScanner.scanDirectory(request.root.path, request.root.name, -1, 0, state);

    if (state.suppressedIssues > 0) {
      state.issues.push(new IndexIssue(nextIssueId(), Date.now(), IssueCode.SCAN_LIMIT, request.root.path,
        '另有 ' + state.suppressedIssues.toString() + ' 个目录或条目因异常被跳过', request.root.id, ''));
    }

    output.fatal = state.fatal;
    output.fatalCode = state.fatalCode;
    output.fatalMessage = state.fatalMessage;
    output.upserts = state.upserts;
    output.removedPaths = state.removedPaths;
    output.removedPrefixes = state.removedPrefixes;
    output.cache = state.newCache;
    if (!state.full) {
      copyPreservedCache(state, output);
    }
    output.dirsVisited = state.dirsVisited;
    output.dirsSkipped = state.dirsSkipped;
    output.recordsSeen = state.recordsSeen;
    output.issues = state.issues;
    output.durationMs = Math.max(0, Date.now() - startedAt);
    return output;
  }

  private static async scanDirectory(path: string, name: string, preMtime: number, depth: number,
    state: ScanState): Promise<void> {
    if (depth > MAX_DEPTH) {
      addIssue(state, IssueCode.SCAN_LIMIT, path, '目录层级过深，已跳过该分支', '');
      return;
    }
    state.currentPath = path;

    let dirMtime: number = preMtime;
    if (dirMtime < 0) {
      try {
        const dirStat: fs.Stat = await fs.lstat(path);
        if (!dirStat.isDirectory()) {
          const code: IssueCode = IssueCode.IO_ERROR;
          if (depth === 0) {
            state.fatal = true;
            state.fatalCode = code;
            state.fatalMessage = '「' + state.root.name + '」不再是有效目录';
          }
          addIssue(state, code, path, '不是有效目录，已跳过', '');
          return;
        }
        dirMtime = dirStat.mtime * 1000;
      } catch (error) {
        const code: IssueCode = mapErrorCode(error);
        if (depth === 0) {
          state.fatal = true;
          state.fatalCode = code;
          state.fatalMessage = fatalMessageFor(state.root, code);
        }
        addIssue(state, code, path, depth === 0 ? fatalMessageFor(state.root, code) : issueFor(code),
          errorMessage(error));
        if (!state.full) {
          state.preservedPrefixes.push(path);
        }
        return;
      }
    }

    const cached: DirCacheEntry | undefined = state.oldCache.get(path);
    const unchanged: boolean = !state.full && cached !== undefined && cached.mtime === dirMtime;
    if (unchanged && cached !== undefined) {
      state.dirsSkipped++;
      state.newCache.set(path, cached);
      emitProgress(state, false);
      // 目录直接子项未变，但子目录内部可能变化：逐个校验子目录 mtime
      for (let i = 0; i < cached.dirNames.length; i++) {
        const childName: string = cached.dirNames[i];
        const childPath: string = joinPath(path, childName);
        if (state.matcher.isDirExcluded(childPath, childName)) {
          continue;
        }
        await FileSystemScanner.scanDirectory(childPath, childName, -1, depth + 1, state);
        if (state.fatal) {
          return;
        }
      }
      return;
    }

    // 需要重新枚举直接子项
    state.dirsVisited++;
    let rawNames: string[];
    try {
      rawNames = await fs.listFile(path);
    } catch (error) {
      const code: IssueCode = mapErrorCode(error);
      if (depth === 0) {
        state.fatal = true;
        state.fatalCode = code;
        state.fatalMessage = fatalMessageFor(state.root, code);
      }
      addIssue(state, code, path, depth === 0 ? fatalMessageFor(state.root, code) : issueFor(code),
        errorMessage(error));
      if (!state.full) {
        state.preservedPrefixes.push(path);
      }
      return;
    }

    const names: string[] = rawNames.slice().sort();
    const oldEntry: DirCacheEntry | undefined = state.full ? undefined : cached;
    const oldDirSet: Set<string> = new Set();
    const oldSigByName: Map<string, string> = new Map();
    if (oldEntry !== undefined) {
      for (let i = 0; i < oldEntry.dirNames.length; i++) {
        oldDirSet.add(oldEntry.dirNames[i]);
      }
      for (let i = 0; i < oldEntry.names.length && i < oldEntry.sigs.length; i++) {
        oldSigByName.set(oldEntry.names[i], oldEntry.sigs[i]);
      }
    }

    const currentNames: string[] = [];
    const currentDirs: string[] = [];
    const currentSigs: string[] = [];
    const currentNameSet: Set<string> = new Set();
    const failedDirNames: Set<string> = new Set();
    const childDirMtimes: Map<string, number> = new Map();

    for (let offset = 0; offset < names.length; offset += STAT_CHUNK) {
      const chunk: string[] = [];
      for (let i = offset; i < names.length && i < offset + STAT_CHUNK; i++) {
        if (isSafeEntryName(names[i])) {
          chunk.push(names[i]);
        }
      }
      const stats: ChildStat[] = await Promise.all(chunk.map((childName: string) =>
        statChild(path, childName)));
      for (let i = 0; i < stats.length; i++) {
        const st: ChildStat = stats[i];
        const childPath: string = joinPath(path, st.name);
        if (!st.ok) {
          // 统计失败：若旧缓存里有该子项，保留旧记录与旧子树，避免一次 I/O 抖动造成误删
          if (oldEntry !== undefined && oldSigByName.has(st.name)) {
            const oldSig: string = oldSigByName.get(st.name) as string;
            currentNames.push(st.name);
            currentNameSet.add(st.name);
            currentSigs.push(oldSig);
            if (oldDirSet.has(st.name)) {
              currentDirs.push(st.name);
              failedDirNames.add(st.name);
              state.preservedPrefixes.push(childPath);
            }
          } else {
            addIssue(state, mapErrorCodeFromCode(st.code), childPath, issueFor(mapErrorCodeFromCode(st.code)),
              st.message);
          }
          continue;
        }
        if (st.isSymbolicLink) {
          // 不跟随符号链接，避免循环目录与越界访问
          continue;
        }
        if (st.isDir && state.matcher.isDirExcluded(childPath, st.name)) {
          continue;
        }
        currentNames.push(st.name);
        currentNameSet.add(st.name);
        if (st.isDir) {
          currentDirs.push(st.name);
          childDirMtimes.set(st.name, st.mtime);
        }
        const sizeValue: number = st.isDir ? 0 : st.size;
        const sig: string = st.name + SIG_SEP + st.mtime.toString() + SIG_SEP + sizeValue.toString();
        currentSigs.push(sig);

        if (oldSigByName.has(st.name) && oldSigByName.get(st.name) === sig) {
          continue; // 签名未变：沿用索引中的旧记录
        }
        state.recordsSeen++;
        if (!st.isDir) {
          state.filesSeen++;
        }
        state.upserts.push(makeFileRecord(childPath, st.isDir, sizeValue, st.mtime, state.root.id));
      }
      emitProgress(state, false);
      await yieldToUi(state);
      if (state.fatal) {
        return;
      }
    }

    // 计算被删除的直接子项（增量模式）
    if (oldEntry !== undefined) {
      for (let i = 0; i < oldEntry.names.length; i++) {
        const oldName: string = oldEntry.names[i];
        if (currentNameSet.has(oldName)) {
          continue;
        }
        const removedPath: string = joinPath(path, oldName);
        if (oldDirSet.has(oldName)) {
          state.removedPrefixes.push(removedPath);
        } else {
          state.removedPaths.push(removedPath);
        }
      }
    }

    const entry: DirCacheEntry = new DirCacheEntry();
    entry.path = path;
    entry.mtime = dirMtime;
    entry.names = currentNames;
    entry.dirNames = currentDirs;
    entry.sigs = currentSigs;
    state.newCache.set(path, entry);

    // 递归子目录（排除项已在上面过滤）
    for (let i = 0; i < currentDirs.length; i++) {
      const dirName: string = currentDirs[i];
      if (failedDirNames.has(dirName)) {
        continue; // 旧缓存子树已加入 preservedPrefixes
      }
      const childPath: string = joinPath(path, dirName);
      const childMtime: number | undefined = childDirMtimes.get(dirName);
      const knownMtime: number = childMtime === undefined ? -1 : childMtime;
      await FileSystemScanner.scanDirectory(childPath, dirName, knownMtime, depth + 1, state);
      if (state.fatal) {
        return;
      }
    }
    emitProgress(state, false);
  }
}

function mapErrorCodeFromCode(code: number): IssueCode {
  if (code === 201 || code === 13900012 || code === 13900001) {
    return IssueCode.PERMISSION_DENIED;
  }
  if (code === 13900002) {
    return IssueCode.NOT_FOUND;
  }
  return IssueCode.IO_ERROR;
}
