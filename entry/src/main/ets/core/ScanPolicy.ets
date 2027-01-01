/**
 * 扫描策略（纯逻辑，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * 原地修改兜底：增量扫描只重新列举目录 mtime 发生变化的目录；外部应用原地保存文件
 * （内容与文件 mtime 变化、父目录 mtime 不变）时，仅靠增量无法刷新该文件的 mtime / size。
 * 本模块提供两条兜底判定的纯函数：
 * 1. `shouldAutoFull`：距上次完整校验超过 AUTO_FULL_INTERVAL_MS 时，增量请求自动升级为完整校验；
 * 2. `dirNeedsFullListing`：最近 RECENT_DIR_WINDOW_MS 内修改过的直接子文件所在目录，
 *    即使目录 mtime 未变也强制重新列举（定向刷新活跃目录，避免整盘全量）。
 * 另提供 `latestFullScanAt` / `describeFullScanAge`，供设置页显眼展示「上次完整校验」。
 */
import { DirCacheEntry, IndexRoot } from './Models';
import { AUTO_FULL_INTERVAL_MS, RECENT_DIR_WINDOW_MS } from './Limits';
import { formatRelativeTime } from './Formatters';

/** 目录缓存签名 `name\u0001mtimeMs\u0001size` 的分隔符（与 FileSystemScanner 的 SIG_SEP 一致） */
const SIG_SEP: string = '\u0001';

/**
 * 增量请求是否因「距上次完整校验过久」应升级为完整校验。
 * - lastFullScanAt 缺失（0 / 非法）时不触发：调用方已有「无完整校验记录即全量」的规则；
 * - 时钟回拨（nowMs < lastFullScanAt）不触发，避免每次刷新都退化为全量；
 * - intervalMs <= 0 或 nowMs 非法时不触发。
 */
export function shouldAutoFull(root: IndexRoot | null, nowMs: number, intervalMs: number = AUTO_FULL_INTERVAL_MS): boolean {
  if (root === null || !(intervalMs > 0) || !isFinite(nowMs) || !(nowMs > 0)) {
    return false;
  }
  const lastFull: number = root.lastFullScanAt;
  if (!isFinite(lastFull) || !(lastFull > 0)) {
    return false;
  }
  const elapsed: number = nowMs - lastFull;
  if (!(elapsed > 0)) {
    return false;
  }
  return elapsed >= intervalMs;
}

/** 解析目录缓存签名中的修改时间（毫秒）；畸形签名返回 0。mtime 取倒数第二个分隔段，名称含分隔符也不影响 */
export function sigMtimeMs(sig: string): number {
  if (sig.length === 0) {
    return 0;
  }
  const sizeSep: number = sig.lastIndexOf(SIG_SEP);
  if (sizeSep <= 0) {
    return 0;
  }
  const mtimeSep: number = sig.lastIndexOf(SIG_SEP, sizeSep - 1);
  if (mtimeSep < 0 || mtimeSep + 1 >= sizeSep) {
    return 0;
  }
  const raw: string = sig.slice(mtimeSep + 1, sizeSep);
  const value: number = Number(raw);
  return isFinite(value) && value > 0 ? value : 0;
}

/** 解析目录缓存签名中的子项名称（第一个分隔符之前）；畸形签名返回空串 */
export function sigName(sig: string): string {
  const idx: number = sig.indexOf(SIG_SEP);
  return idx > 0 ? sig.slice(0, idx) : '';
}

/**
 * 目录的旧缓存是否需要强制重新列举（即使目录 mtime 未变）。
 * 判定：存在「直接子文件」的签名 mtime 落在 [nowMs - windowMs, nowMs] 内，或晚于 nowMs（时钟偏差，保守视为近期）。
 * - dirNames 中的子目录不计（子目录由各自的目录缓存判定，避免父目录被大量目录 mtime 误触发）；
 * - entry 为 null、windowMs <= 0、nowMs 非法、sigs 为空时返回 false。
 */
export function dirNeedsFullListing(entry: DirCacheEntry | null, nowMs: number, windowMs: number = RECENT_DIR_WINDOW_MS): boolean {
  if (entry === null || !(windowMs > 0) || !isFinite(nowMs) || !(nowMs > 0)) {
    return false;
  }
  const sigs: string[] = entry.sigs;
  if (sigs.length === 0) {
    return false;
  }
  const dirSet: Set<string> = new Set();
  for (let i = 0; i < entry.dirNames.length; i++) {
    dirSet.add(entry.dirNames[i]);
  }
  const earliest: number = nowMs - windowMs;
  for (let i = 0; i < sigs.length; i++) {
    const sig: string = sigs[i];
    const mtime: number = sigMtimeMs(sig);
    if (mtime <= 0) {
      continue;
    }
    if (dirSet.size > 0 && dirSet.has(sigName(sig))) {
      continue;
    }
    if (mtime > nowMs) {
      return true;
    }
    if (mtime >= earliest) {
      return true;
    }
  }
  return false;
}

/** 所有索引位置中最近一次完整校验的时间；无记录返回 0 */
export function latestFullScanAt(roots: IndexRoot[]): number {
  let latest: number = 0;
  for (let i = 0; i < roots.length; i++) {
    const t: number = roots[i].lastFullScanAt;
    if (isFinite(t) && t > latest) {
      latest = t;
    }
  }
  return latest;
}

/** 设置页展示的「上次完整校验」文案：无位置或均未完整校验 → 「尚未完整校验」，否则「上次完整校验：X 前」 */
export function describeFullScanAge(roots: IndexRoot[], nowMs: number): string {
  const latest: number = latestFullScanAt(roots);
  if (latest <= 0) {
    return '尚未完整校验';
  }
  return '上次完整校验：' + formatRelativeTime(latest, nowMs);
}
