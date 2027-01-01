import { dirOfPath, isSafeEntryName, nameOfPath, normalizeDirPath } from './FileClassifier';

/**
 * 重命名回退路径的日志 / 恢复决策 / 复制分块（纯逻辑，可单测）
 * ------------------------------------------------------------------
 * 当系统授权拒绝直接 rename（返回 13900012 等）时，文件重命名退化为：
 *   复制为新文件 → 校验大小与原文件未变 → 删除原文件。
 * 这条路径不是原子操作，进程在任意一步被杀都会留下中间状态，因此引入「重命名日志」：
 *
 *   1. 开始复制前写入 entry（phase = copying），记录原文件大小与修改时间；
 *   2. 复制并校验通过后、删除原文件前，把 phase 改为 deleting_old；
 *   3. 原文件删除成功后移除 entry（清理失败也无妨，下次启动按已完成幂等处理）。
 *
 * 启动时按日志逐条判定（decideRenameRecovery）：
 *   - phase = copying：
 *       新文件存在且原文件仍在 → 副本尚未提交，删除副本，原文件保持不动（REMOVE_NEW）；
 *       新文件存在、原文件已不在且副本大小与原文件一致 → 视为完成（COMPLETE）；
 *       其余情况（原文件已不在但副本大小异常等）→ 保留现状交由重新扫描核对（NONE）。
 *   - phase = deleting_old：
 *       原文件已不在、新文件存在 → 重命名已完成，迁移索引（COMPLETE）；
 *       原文件与新文件同时存在且副本大小与原文件一致 → 删除原文件没有成功，回滚删除副本（REMOVE_NEW）；
 *       两者同时存在但大小不一致 → 归属不明，两者都保留（NONE）。
 *
 * 所有删除都只在「能确认副本是本次操作创建」的前提下进行；无法确认时宁可保留文件，
 * 由后续扫描去对齐索引，绝不在恢复阶段误删用户数据。
 */

export const RENAME_JOURNAL_VERSION: number = 1;
export const MAX_RENAME_JOURNAL_ENTRIES: number = 32;
/** 流式复制的分块大小（字节） */
export const COPY_CHUNK_BYTES: number = 1024 * 1024;

export enum RenamePhase {
  COPYING = 'copying',
  DELETING_OLD = 'deleting_old'
}

export enum RenameRecoveryAction {
  NONE = 'none',
  REMOVE_NEW = 'remove_new',
  COMPLETE = 'complete'
}

export class RenameJournalEntry {
  oldPath: string = '';
  newPath: string = '';
  /** 开始复制前原文件的大小（字节），用于判断副本是否完整 */
  size: number = 0;
  /** 开始复制前原文件的修改时间（毫秒，索引口径） */
  mtime: number = 0;
  phase: string = RenamePhase.COPYING;
  startedAt: number = 0;

  clone(): RenameJournalEntry {
    const copy: RenameJournalEntry = new RenameJournalEntry();
    copy.oldPath = this.oldPath;
    copy.newPath = this.newPath;
    copy.size = this.size;
    copy.mtime = this.mtime;
    copy.phase = this.phase;
    copy.startedAt = this.startedAt;
    return copy;
  }
}

export class RenameRecoveryDecision {
  action: RenameRecoveryAction = RenameRecoveryAction.NONE;
  reason: string = '';

  constructor(action: RenameRecoveryAction = RenameRecoveryAction.NONE, reason: string = '') {
    this.action = action;
    this.reason = reason;
  }
}

class RawJournalEntry {
  oldPath: string = '';
  newPath: string = '';
  size: number = -1;
  mtime: number = 0;
  phase: string = '';
  startedAt: number = 0;
}

class RawJournal {
  version: number = -1;
  savedAt: number = 0;
  entries: RawJournalEntry[] = [];
}

class JournalFile {
  version: number = RENAME_JOURNAL_VERSION;
  savedAt: number = 0;
  entries: RawJournalEntry[] = [];
}

function isFiniteNumber(value: number): boolean {
  return typeof value === 'number' && Number.isFinite(value);
}

function isObjectEntry(value: Object | null | undefined): boolean {
  return value !== null && value !== undefined && typeof value === 'object';
}

/** 合法绝对路径：以 / 开头、不含 NUL 与反斜杠、规范化后无重复斜杠；根目录 "/" 不允许作为文件路径 */
function cleanFilePath(rawPath: string): string {
  if (typeof rawPath !== 'string' || rawPath.length < 2 || rawPath.charAt(0) !== '/') {
    return '';
  }
  if (rawPath.includes('\u0000') || rawPath.includes('\\')) {
    return '';
  }
  const clean: string = normalizeDirPath(rawPath);
  if (clean.length < 2 || clean.includes('//')) {
    return '';
  }
  return clean;
}

function isKnownPhase(phase: string): boolean {
  return phase === RenamePhase.COPYING || phase === RenamePhase.DELETING_OLD;
}

function sanitizeEntry(raw: RawJournalEntry): RenameJournalEntry | null {
  if (!isObjectEntry(raw)) {
    return null;
  }
  const oldPath: string = cleanFilePath(raw.oldPath);
  const newPath: string = cleanFilePath(raw.newPath);
  if (oldPath.length === 0 || newPath.length === 0 || oldPath === newPath) {
    return null;
  }
  if (!isSafeEntryName(nameOfPath(oldPath)) || !isSafeEntryName(nameOfPath(newPath))) {
    return null;
  }
  // 只支持同目录改名：源与目标必须在同一父目录下
  if (dirOfPath(oldPath) !== dirOfPath(newPath)) {
    return null;
  }
  if (typeof raw.size !== 'number' || !isFiniteNumber(raw.size) || raw.size < 0) {
    return null;
  }
  if (typeof raw.mtime !== 'number' || !isFiniteNumber(raw.mtime) || raw.mtime < 0) {
    return null;
  }
  if (typeof raw.startedAt !== 'number' || !isFiniteNumber(raw.startedAt) || raw.startedAt < 0) {
    return null;
  }
  if (typeof raw.phase !== 'string' || !isKnownPhase(raw.phase)) {
    return null;
  }
  const entry: RenameJournalEntry = new RenameJournalEntry();
  entry.oldPath = oldPath;
  entry.newPath = newPath;
  entry.size = raw.size;
  entry.mtime = raw.mtime;
  entry.phase = raw.phase;
  entry.startedAt = raw.startedAt;
  return entry;
}

/**
 * 解析日志文本。任何非法条目、重复 oldPath、两条记录争用同一 newPath 的后者一律丢弃；
 * 整体无法解析或版本不符时返回空列表（日志只用于崩溃恢复，损坏时宁可放弃，不影响启动）。
 */
export function decodeRenameJournal(text: string): RenameJournalEntry[] {
  if (typeof text !== 'string' || text.length === 0) {
    return [];
  }
  let parsed: RawJournal | null = null;
  try {
    parsed = JSON.parse(text) as RawJournal;
  } catch (error) {
    return [];
  }
  if (!isObjectEntry(parsed)) {
    return [];
  }
  if (parsed.version !== RENAME_JOURNAL_VERSION) {
    return [];
  }
  const rawEntries: RawJournalEntry[] = parsed.entries;
  if (!Array.isArray(rawEntries)) {
    return [];
  }
  // 同一 oldPath 重复出现时保留最后一条；再按出现顺序检查 newPath 不冲突
  const lastByOld: Map<string, RenameJournalEntry> = new Map();
  const order: string[] = [];
  for (let i = 0; i < rawEntries.length; i++) {
    const entry: RenameJournalEntry | null = sanitizeEntry(rawEntries[i]);
    if (entry === null) {
      continue;
    }
    if (!lastByOld.has(entry.oldPath)) {
      order.push(entry.oldPath);
    }
    lastByOld.set(entry.oldPath, entry);
  }
  const result: RenameJournalEntry[] = [];
  const usedNew: Set<string> = new Set();
  for (let i = 0; i < order.length && result.length < MAX_RENAME_JOURNAL_ENTRIES; i++) {
    const entry: RenameJournalEntry | undefined = lastByOld.get(order[i]);
    if (entry === undefined || usedNew.has(entry.newPath)) {
      // 已有另一条记录声明同一新路径：无法判断副本归属，丢弃后来者
      continue;
    }
    usedNew.add(entry.newPath);
    result.push(entry);
  }
  return result;
}

/** 序列化日志；条目超过上限时只保留最近加入的部分 */
export function encodeRenameJournal(entries: RenameJournalEntry[], savedAt: number): string {
  const file: JournalFile = new JournalFile();
  file.version = RENAME_JOURNAL_VERSION;
  file.savedAt = isFiniteNumber(savedAt) && savedAt >= 0 ? savedAt : 0;
  const start: number = entries.length > MAX_RENAME_JOURNAL_ENTRIES ?
    entries.length - MAX_RENAME_JOURNAL_ENTRIES : 0;
  for (let i = start; i < entries.length; i++) {
    const e: RenameJournalEntry = entries[i];
    const raw: RawJournalEntry = new RawJournalEntry();
    raw.oldPath = e.oldPath;
    raw.newPath = e.newPath;
    raw.size = e.size;
    raw.mtime = e.mtime;
    raw.phase = e.phase;
    raw.startedAt = e.startedAt;
    file.entries.push(raw);
  }
  return JSON.stringify(file);
}

/** 新增或替换同 oldPath 的记录（不改入参），并裁剪到上限 */
export function upsertRenameEntry(entries: RenameJournalEntry[], entry: RenameJournalEntry): RenameJournalEntry[] {
  const out: RenameJournalEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].oldPath !== entry.oldPath) {
      out.push(entries[i].clone());
    }
  }
  out.push(entry.clone());
  while (out.length > MAX_RENAME_JOURNAL_ENTRIES) {
    out.shift();
  }
  return out;
}

/** 移除指定 oldPath 的记录（不改入参） */
export function removeRenameEntry(entries: RenameJournalEntry[], oldPath: string): RenameJournalEntry[] {
  const out: RenameJournalEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].oldPath !== oldPath) {
      out.push(entries[i].clone());
    }
  }
  return out;
}

/** 修改指定 oldPath 记录的阶段（不改入参）；找不到时返回原样副本 */
export function setRenamePhase(entries: RenameJournalEntry[], oldPath: string, phase: string): RenameJournalEntry[] {
  const out: RenameJournalEntry[] = [];
  for (let i = 0; i < entries.length; i++) {
    const copy: RenameJournalEntry = entries[i].clone();
    if (copy.oldPath === oldPath) {
      copy.phase = phase;
    }
    out.push(copy);
  }
  return out;
}

export function findRenameEntry(entries: RenameJournalEntry[], oldPath: string): RenameJournalEntry | null {
  for (let i = 0; i < entries.length; i++) {
    if (entries[i].oldPath === oldPath) {
      return entries[i];
    }
  }
  return null;
}

/**
 * 崩溃恢复判定。
 * @param entry 日志条目
 * @param oldExists 原路径当前是否存在
 * @param newExists 新路径当前是否存在
 * @param newSize 新路径当前大小；未知时传负数
 */
export function decideRenameRecovery(entry: RenameJournalEntry, oldExists: boolean, newExists: boolean,
  newSize: number): RenameRecoveryDecision {
  const sizeKnown: boolean = isFiniteNumber(newSize) && newSize >= 0;
  if (entry.phase === RenamePhase.COPYING) {
    if (!newExists) {
      return new RenameRecoveryDecision(RenameRecoveryAction.NONE, '新文件尚未生成，原文件保持不动');
    }
    if (oldExists) {
      return new RenameRecoveryDecision(RenameRecoveryAction.REMOVE_NEW, '复制尚未提交，原文件仍在：删除未完成的副本');
    }
    if (sizeKnown && newSize === entry.size) {
      return new RenameRecoveryDecision(RenameRecoveryAction.COMPLETE, '原文件已不存在且副本大小与原文件一致：按完成处理');
    }
    return new RenameRecoveryDecision(RenameRecoveryAction.NONE, '原文件已不存在但副本状态不明：保留副本交由重新扫描核对');
  }
  // RenamePhase.DELETING_OLD
  if (!newExists) {
    return new RenameRecoveryDecision(RenameRecoveryAction.NONE, '新文件不存在：无需处理');
  }
  if (!oldExists) {
    return new RenameRecoveryDecision(RenameRecoveryAction.COMPLETE, '原文件已删除、新文件存在：重命名已完成，迁移索引');
  }
  if (sizeKnown && newSize === entry.size) {
    return new RenameRecoveryDecision(RenameRecoveryAction.REMOVE_NEW, '删除原文件未成功，原文件仍在：回滚并删除副本');
  }
  return new RenameRecoveryDecision(RenameRecoveryAction.NONE, '原文件与副本同时存在且大小不一致：保留两者交由重新扫描核对');
}

/** 流式复制本轮应搬运的字节数；已到末尾返回 0 */
export function nextCopyChunk(offset: number, total: number, chunkBytes: number = COPY_CHUNK_BYTES): number {
  if (!isFiniteNumber(offset) || !isFiniteNumber(total) || !isFiniteNumber(chunkBytes)) {
    return 0;
  }
  if (chunkBytes <= 0 || offset < 0 || total <= 0 || offset >= total) {
    return 0;
  }
  const remain: number = total - offset;
  return remain < chunkBytes ? remain : chunkBytes;
}

/** 复制进度百分比（0–100 整数）；总大小为 0 时视为已完成 */
export function copyPercent(copied: number, total: number): number {
  if (!isFiniteNumber(copied) || !isFiniteNumber(total)) {
    return 0;
  }
  if (total <= 0) {
    return 100;
  }
  if (copied <= 0) {
    return 0;
  }
  if (copied >= total) {
    return 100;
  }
  const pct: number = Math.floor((copied * 100) / total);
  return pct < 0 ? 0 : (pct > 100 ? 100 : pct);
}
