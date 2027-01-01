import {
  DirCacheEntry,
  FileRecord,
  IndexIssue,
  IndexRoot,
  IssueCode,
  RootStatus
} from './Models';
import {
  hasRelativeSegment,
  isSafeEntryName,
  makeFileRecord,
  nameOfPath,
  normalizeDirPath,
  rootDisplayName
} from './FileClassifier';

/**
 * 索引快照结构与校验（纯逻辑，可单测）
 * ------------------------------------------------------------------
 * 快照文件位于应用沙箱，内容可能因为以下原因不可信：
 *   - 进程在写入中途被杀（JSON 截断，由 JSON.parse 捕获）；
 *   - 旧版本 / 手工修改 / 存储介质异常导致字段缺失或类型错误；
 *   - 同一路径重复出现、记录引用了已不存在的根目录等不一致数据。
 *
 * 处理策略分两级：
 *   1. 顶层结构非法（非对象、版本不符、核心数组缺失）：整份快照判为损坏，
 *      由上层隔离坏文件并从空索引启动；
 *   2. 单条条目非法或重复：逐条校验并过滤，保留其余可用数据；
 *      被剔除的条目数记入 dropped* 字段，供上层提示用户「缓存已自动修复」。
 *
 * 记录只信任最小原始字段（path / isDir / size / mtime / rootId），
 * 其余派生字段（dir / name / lowerName / lowerPath / ext / kind）一律由 makeFileRecord 重建，
 * 避免缓存中的脏派生字段破坏去重键、倒排或高亮。
 */

export const SNAPSHOT_VERSION: number = 1;

/** 某次解码的结果数据：已过滤、已规范化、可直接交给 SearchIndex.load / IndexService */
export class SnapshotData {
  version: number = SNAPSHOT_VERSION;
  savedAt: number = 0;
  roots: IndexRoot[] = [];
  excludes: string[] = [];
  records: FileRecord[] = [];
  dirCaches: DirCacheEntry[] = [];
  issues: IndexIssue[] = [];
  droppedRoots: number = 0;
  droppedExcludes: number = 0;
  droppedRecords: number = 0;
  droppedCaches: number = 0;
  droppedIssues: number = 0;

  /** 被剔除的无效或重复条目总数 */
  droppedTotal(): number {
    return this.droppedRoots + this.droppedExcludes + this.droppedRecords + this.droppedCaches + this.droppedIssues;
  }
}

export class SnapshotDecodeResult {
  /** true = 快照可用（可能已剔除部分条目）；false = 整份快照损坏，应隔离 */
  ok: boolean = false;
  message: string = '';
  data: SnapshotData | null = null;
  /** 由旧版本快照迁移而来时记录原版本号（>0）；0 表示无需迁移或不是迁移路径 */
  migratedFrom: number = 0;
}

// ------------------------------------------------------------------
// 版本迁移链（P2-3）
// ------------------------------------------------------------------

/** 单条迁移步骤：把 fromVersion 的原始快照转换为 fromVersion + 1 的原始快照（返回新对象，不要修改入参） */
export class SnapshotMigration {
  fromVersion: number = 0;
  apply: (raw: Object) => Object;

  constructor(fromVersion: number, apply: (raw: Object) => Object) {
    this.fromVersion = fromVersion;
    this.apply = apply;
  }
}

/**
 * 已注册的迁移步骤：当前 SNAPSHOT_VERSION = 1 为首个快照版本，暂无迁移步骤。
 * 未来把 SNAPSHOT_VERSION 升到 2 时，在此追加 `v1 -> v2` 迁移（补全新字段 / 转换旧字段后返回新对象），
 * 并在单测中覆盖迁移链与失败路径即可平滑升级，不再整份隔离旧缓存。
 */
export const SNAPSHOT_MIGRATIONS: SnapshotMigration[] = [];

export class SnapshotMigrationResult {
  ok: boolean = false;
  /** 迁移到目标版本后的原始快照对象（未迁移时为原对象） */
  raw: Object | null = null;
  /** 原始版本号 */
  fromVersion: number = 0;
  /** 是否实际执行了迁移 */
  migrated: boolean = false;
  message: string = '';
}

/**
 * 把原始快照对象迁移到 targetVersion（纯函数，不修改入参）：
 * - version 等于 target：原样返回（migrated=false）；
 * - version 缺失 / 非数值 / 0 / 负数 / 小数、或高于 target（新版本快照旧程序不读）→「索引缓存版本不兼容」；
 * - version 低于 target：从 fromVersion 起按版本号逐级查找步骤并依次执行，每步结果必须是对象且
 *   `version === 当前版本 + 1`；缺少步骤、步骤抛异常、步骤结果无效均返回失败原因
 *   （由调用方按快照损坏隔离并重建）。
 */
export function migrateSnapshot(raw: Object | null | undefined, targetVersion: number,
  steps: SnapshotMigration[] = SNAPSHOT_MIGRATIONS): SnapshotMigrationResult {
  const res: SnapshotMigrationResult = new SnapshotMigrationResult();
  if (raw === null || raw === undefined || !isObjectEntry(raw) || Array.isArray(raw)) {
    res.message = '索引缓存无法解析';
    return res;
  }
  const source: RawSnapshot = raw as RawSnapshot;
  const fromVersion: number = source.version;
  if (typeof fromVersion !== 'number' || !isFinite(fromVersion) || Math.floor(fromVersion) !== fromVersion ||
    fromVersion < 1) {
    // 缺失 / 0 / 负数 / 小数 / 非数值统一按版本不兼容处理（与历史行为保持一致）
    res.message = '索引缓存版本不兼容';
    return res;
  }
  res.fromVersion = fromVersion;
  if (!(targetVersion >= 1) || Math.floor(targetVersion) !== targetVersion) {
    res.message = '索引缓存目标版本无效';
    return res;
  }
  if (fromVersion > targetVersion) {
    res.message = '索引缓存版本不兼容';
    return res;
  }
  if (fromVersion === targetVersion) {
    res.ok = true;
    res.raw = raw;
    return res;
  }
  let current: RawSnapshot = source;
  let version: number = fromVersion;
  while (version < targetVersion) {
    let step: SnapshotMigration | null = null;
    for (let i = 0; i < steps.length; i++) {
      if (steps[i].fromVersion === version) {
        step = steps[i];
        break;
      }
    }
    if (step === null) {
      res.message = '缺少从 v' + version.toString() + ' 到 v' + (version + 1).toString() + ' 的索引缓存迁移步骤';
      return res;
    }
    let nextObj: Object;
    try {
      nextObj = step.apply(current as Object);
    } catch (error) {
      res.message = '索引缓存迁移失败（v' + version.toString() + ' → v' + (version + 1).toString() + '）';
      return res;
    }
    if (nextObj === null || nextObj === undefined || !isObjectEntry(nextObj) || Array.isArray(nextObj)) {
      res.message = '索引缓存迁移结果无效（v' + (version + 1).toString() + '）';
      return res;
    }
    const nextRaw: RawSnapshot = nextObj as RawSnapshot;
    if (typeof nextRaw.version !== 'number' || nextRaw.version !== version + 1) {
      res.message = '索引缓存迁移结果版本不是 v' + (version + 1).toString();
      return res;
    }
    current = nextRaw;
    version = nextRaw.version;
  }
  res.ok = true;
  res.raw = current as Object;
  res.migrated = true;
  res.message = '索引缓存已从 v' + fromVersion.toString() + ' 迁移到 v' + targetVersion.toString();
  return res;
}

// ------------------------------------------------------------------
// 反序列化后的原始形状：字段全部按“可能缺失或类型错误”假设，
// 因此校验代码对每个字段都做运行时类型检查后再使用。
// ------------------------------------------------------------------

class RawRoot {
  id: string = '';
  uri: string = '';
  path: string = '';
  name: string = '';
  addedAt: number = 0;
  lastScanAt: number = 0;
  lastFullScanAt: number = 0;
  scanDurationMs: number = 0;
  fileCount: number = 0;
  folderCount: number = 0;
  persistent: boolean = false;
  writable: boolean = false;
  status: string = '';
  error: string = '';
}

class RawRecord {
  path: string = '';
  isDir: boolean = false;
  size: number = 0;
  mtime: number = 0;
  rootId: string = '';
}

class RawDirCache {
  path: string = '';
  mtime: number = 0;
  names: string[] = [];
  dirNames: string[] = [];
  sigs: string[] = [];
}

class RawIssue {
  id: string = '';
  time: number = 0;
  code: string = '';
  path: string = '';
  message: string = '';
  rootId: string = '';
  detail: string = '';
}

class RawSnapshot {
  version: number = -1;
  savedAt: number = 0;
  roots: RawRoot[] = [];
  excludes: string[] = [];
  records: RawRecord[] = [];
  dirCaches: RawDirCache[] = [];
  issues: RawIssue[] = [];
}

const KNOWN_ISSUE_CODES: string[] = [
  IssueCode.PERMISSION_DENIED,
  IssueCode.NOT_FOUND,
  IssueCode.IO_ERROR,
  IssueCode.PERSIST_FAILED,
  IssueCode.CACHE_CORRUPTED,
  IssueCode.CACHE_REPAIRED,
  IssueCode.RENAME_RECOVERED,
  IssueCode.SCAN_LIMIT
];

function isFiniteNumber(value: number): boolean {
  return typeof value === 'number' && Number.isFinite(value);
}

function nonNegativeNumber(value: number): number {
  return isFiniteNumber(value) && value >= 0 ? value : 0;
}

function isObjectEntry(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object';
}

function isStringArray(value: string[]): boolean {
  if (!Array.isArray(value)) {
    return false;
  }
  for (let i = 0; i < value.length; i++) {
    if (typeof value[i] !== 'string') {
      return false;
    }
  }
  return true;
}

function parseRootStatus(value: string): RootStatus {
  if (value === RootStatus.READY) {
    return RootStatus.READY;
  }
  if (value === RootStatus.NEEDS_AUTH) {
    return RootStatus.NEEDS_AUTH;
  }
  if (value === RootStatus.UNAVAILABLE) {
    return RootStatus.UNAVAILABLE;
  }
  return RootStatus.EMPTY;
}

/** 合法绝对路径：以 / 开头、不含 NUL、规范化后不含重复斜杠；根目录 "/" 允许 */
function cleanAbsolutePath(rawPath: string): string {
  if (typeof rawPath !== 'string' || rawPath.length === 0 || rawPath.charAt(0) !== '/') {
    return '';
  }
  if (rawPath.includes('\u0000')) {
    return '';
  }
  const clean: string = normalizeDirPath(rawPath);
  if (clean.includes('//')) {
    return '';
  }
  // 拒绝 `.` / `..` 段：快照是唯一的外部输入面，被改写后不得把遍历段带入路径 / URI 拼接
  if (hasRelativeSegment(clean)) {
    return '';
  }
  return clean;
}

function decodeRoots(rawRoots: RawRoot[], data: SnapshotData): Set<string> {
  const rootIds: Set<string> = new Set();
  const rootPaths: Set<string> = new Set();
  for (let i = 0; i < rawRoots.length; i++) {
    const item: RawRoot = rawRoots[i];
    if (!isObjectEntry(item)) {
      data.droppedRoots++;
      continue;
    }
    const id: string = item.id;
    const uri: string = item.uri;
    const path: string = cleanAbsolutePath(item.path);
    if (typeof id !== 'string' || id.length === 0 || typeof uri !== 'string' || uri.length === 0 ||
      path.length === 0 || rootIds.has(id) || rootPaths.has(path)) {
      data.droppedRoots++;
      continue;
    }
    const root: IndexRoot = new IndexRoot();
    root.id = id;
    root.uri = uri;
    root.path = path;
    root.name = typeof item.name === 'string' && item.name.length > 0 ? item.name : rootDisplayName(path);
    root.addedAt = nonNegativeNumber(item.addedAt);
    root.lastScanAt = nonNegativeNumber(item.lastScanAt);
    root.lastFullScanAt = nonNegativeNumber(item.lastFullScanAt);
    root.scanDurationMs = nonNegativeNumber(item.scanDurationMs);
    root.fileCount = nonNegativeNumber(item.fileCount);
    root.folderCount = nonNegativeNumber(item.folderCount);
    root.persistent = item.persistent === true;
    root.writable = item.writable === true;
    root.status = parseRootStatus(typeof item.status === 'string' ? item.status : '');
    root.error = typeof item.error === 'string' ? item.error : '';
    rootIds.add(id);
    rootPaths.add(path);
    data.roots.push(root);
  }
  return rootIds;
}

function decodeRecords(rawRecords: RawRecord[], rootIds: Set<string>, data: SnapshotData): void {
  const indexByPath: Map<string, number> = new Map();
  for (let i = 0; i < rawRecords.length; i++) {
    const item: RawRecord = rawRecords[i];
    if (!isObjectEntry(item)) {
      data.droppedRecords++;
      continue;
    }
    const rawPath: string = item.path;
    const path: string = typeof rawPath === 'string' && rawPath.includes('\\') ? '' : cleanAbsolutePath(rawPath);
    if (path.length < 2 || !isSafeEntryName(nameOfPath(path))) {
      data.droppedRecords++;
      continue;
    }
    const isDir: boolean = item.isDir;
    const size: number = item.size;
    const mtime: number = item.mtime;
    const rootId: string = item.rootId;
    if (typeof isDir !== 'boolean' || !isFiniteNumber(mtime) || !isFiniteNumber(size) || size < 0) {
      data.droppedRecords++;
      continue;
    }
    if (typeof rootId !== 'string' || rootId.length === 0 || !rootIds.has(rootId)) {
      data.droppedRecords++;
      continue;
    }
    const record: FileRecord = makeFileRecord(path, isDir, size, mtime, rootId);
    const existing: number | undefined = indexByPath.get(path);
    if (existing !== undefined) {
      // 同一路径重复出现时保留最后一条，与运行时 addRecord 的覆盖语义一致
      data.records[existing] = record;
      data.droppedRecords++;
      continue;
    }
    indexByPath.set(path, data.records.length);
    data.records.push(record);
  }
}

function isUnderRoot(path: string, rootPaths: Set<string>): boolean {
  let found: boolean = false;
  rootPaths.forEach((rootPath: string) => {
    if (path === rootPath || rootPath === '/' || path.startsWith(rootPath + '/')) {
      found = true;
    }
  });
  return found;
}

function decodeDirCaches(rawCaches: RawDirCache[], rootPaths: Set<string>, data: SnapshotData): void {
  const indexByPath: Map<string, number> = new Map();
  for (let i = 0; i < rawCaches.length; i++) {
    const item: RawDirCache = rawCaches[i];
    if (!isObjectEntry(item)) {
      data.droppedCaches++;
      continue;
    }
    const path: string = cleanAbsolutePath(item.path);
    if (path.length === 0 || !isUnderRoot(path, rootPaths)) {
      data.droppedCaches++;
      continue;
    }
    if (!isFiniteNumber(item.mtime)) {
      data.droppedCaches++;
      continue;
    }
    if (!isStringArray(item.names) || !isStringArray(item.dirNames) || !isStringArray(item.sigs)) {
      data.droppedCaches++;
      continue;
    }
    if (item.names.length !== item.sigs.length) {
      data.droppedCaches++;
      continue;
    }
    const nameSet: Set<string> = new Set();
    let valid: boolean = true;
    for (let n = 0; n < item.names.length; n++) {
      if (!isSafeEntryName(item.names[n])) {
        valid = false;
        break;
      }
      nameSet.add(item.names[n]);
    }
    if (valid) {
      for (let d = 0; d < item.dirNames.length; d++) {
        if (!nameSet.has(item.dirNames[d])) {
          valid = false;
          break;
        }
      }
    }
    if (!valid) {
      data.droppedCaches++;
      continue;
    }
    const entry: DirCacheEntry = new DirCacheEntry();
    entry.path = path;
    entry.mtime = item.mtime;
    entry.names = item.names.slice();
    entry.dirNames = item.dirNames.slice();
    entry.sigs = item.sigs.slice();
    const existing: number | undefined = indexByPath.get(path);
    if (existing !== undefined) {
      data.dirCaches[existing] = entry;
      data.droppedCaches++;
      continue;
    }
    indexByPath.set(path, data.dirCaches.length);
    data.dirCaches.push(entry);
  }
}

function decodeExcludes(rawExcludes: string[], data: SnapshotData): void {
  for (let i = 0; i < rawExcludes.length; i++) {
    const rule: string = rawExcludes[i];
    if (typeof rule !== 'string') {
      data.droppedExcludes++;
      continue;
    }
    const trimmed: string = rule.trim();
    if (trimmed.length === 0 || trimmed === '/') {
      data.droppedExcludes++;
      continue;
    }
    data.excludes.push(rule);
  }
}

function decodeIssues(rawIssues: RawIssue[], rootIds: Set<string>, data: SnapshotData): void {
  for (let i = 0; i < rawIssues.length; i++) {
    const item: RawIssue = rawIssues[i];
    if (!isObjectEntry(item)) {
      data.droppedIssues++;
      continue;
    }
    const id: string = item.id;
    const code: string = item.code;
    const path: string = item.path;
    const message: string = item.message;
    const rootId: string = item.rootId;
    if (typeof id !== 'string' || id.length === 0 || typeof message !== 'string' || message.length === 0 ||
      typeof path !== 'string' || typeof rootId !== 'string' || typeof code !== 'string' ||
      KNOWN_ISSUE_CODES.indexOf(code) < 0) {
      data.droppedIssues++;
      continue;
    }
    if (rootId.length > 0 && !rootIds.has(rootId)) {
      data.droppedIssues++;
      continue;
    }
    const time: number = isFiniteNumber(item.time) ? item.time : 0;
    const detail: string = typeof item.detail === 'string' ? item.detail : '';
    data.issues.push(new IndexIssue(id, time, code as IssueCode, path, message, rootId, detail));
  }
}

/** 校验并清洗已反序列化的快照对象（顶层非法返回 ok=false，单条非法逐条剔除） */
export function sanitizeSnapshot(raw: RawSnapshot | null | undefined): SnapshotDecodeResult {
  const result: SnapshotDecodeResult = new SnapshotDecodeResult();
  if (raw === null || raw === undefined || !isObjectEntry(raw) || Array.isArray(raw)) {
    result.ok = false;
    result.message = '索引缓存无法解析';
    return result;
  }
  const snapshot: RawSnapshot = raw as RawSnapshot;
  // 版本迁移链：旧版本按注册步骤逐级升级；无步骤可用 / 版本超前 / 版本非法均按损坏隔离
  const migrated: SnapshotMigrationResult = migrateSnapshot(snapshot as Object, SNAPSHOT_VERSION);
  if (!migrated.ok) {
    result.ok = false;
    result.message = migrated.message.length > 0 ? migrated.message : '索引缓存版本不兼容';
    return result;
  }
  result.migratedFrom = migrated.migrated ? migrated.fromVersion : 0;
  const working: RawSnapshot = migrated.raw as RawSnapshot;
  if (!Array.isArray(working.roots) || !Array.isArray(working.excludes) || !Array.isArray(working.records) ||
    !Array.isArray(working.dirCaches)) {
    result.ok = false;
    result.message = '索引缓存结构不完整';
    return result;
  }
  const data: SnapshotData = new SnapshotData();
  if (isFiniteNumber(working.savedAt) && working.savedAt > 0) {
    data.savedAt = working.savedAt;
  }
  const rootIds: Set<string> = decodeRoots(working.roots, data);
  const rootPaths: Set<string> = new Set();
  for (let i = 0; i < data.roots.length; i++) {
    rootPaths.add(data.roots[i].path);
  }
  decodeExcludes(working.excludes, data);
  decodeRecords(working.records, rootIds, data);
  decodeDirCaches(working.dirCaches, rootPaths, data);
  // issues 缺失或不是数组时按空列表处理（兼容未写入异常列表的旧快照）
  if (Array.isArray(working.issues)) {
    decodeIssues(working.issues, rootIds, data);
  }
  result.ok = true;
  result.data = data;
  return result;
}

/** 解码快照文本：JSON 解析失败或顶层非法均返回 ok=false（调用方应隔离坏文件） */
export function decodeSnapshotText(text: string): SnapshotDecodeResult {
  let parsed: RawSnapshot | null = null;
  try {
    parsed = JSON.parse(text) as RawSnapshot;
  } catch (error) {
    const err: Error = error as Error;
    const detail: string = err.message !== undefined ? err.message : '';
    const result: SnapshotDecodeResult = new SnapshotDecodeResult();
    result.ok = false;
    result.message = '索引缓存无法解析' + (detail.length > 0 ? '：' + detail : '');
    return result;
  }
  return sanitizeSnapshot(parsed);
}
