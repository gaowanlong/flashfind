/**
 * 界面时钟刷新策略（纯逻辑，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * 背景：结果行时间（`formatListTime`）只依赖「今天 / 昨天 / 同年」的日期归属，
 * 侧栏与设置抽屉的相对时间（`formatRelativeTime`）以分钟 / 小时 / 天为粒度跳变。
 * 原先每 30 秒无条件更新一个 @State nowMs 并广播到 ResultList（最多 300 行），
 * 每 30 秒重算全部可见行。本模块提供两个纯函数把刷新拆成两档：
 * 1. `startOfLocalDay(nowMs)`：日期锚点——作为结果行的时间基准，只在本地零点变化一次；
 * 2. `nextClockDelayMs(nowMs, timestamps)`：根据真正显示相对时间的时间戳集合，算出
 *    下一次文案可能变化的延迟（边界精确到分钟级，并始终不晚于次日零点与 60 秒兜底上限）。
 */

/** 两次时钟刷新之间的最长间隔（兜底：新出现的时间戳、系统时钟跳变、休眠唤醒后的校正） */
export const MAX_CLOCK_DELAY_MS: number = 60000;
/** 边界刚过或定时器提前触发时的最小间隔，避免 0 延迟忙循环 */
export const MIN_CLOCK_DELAY_MS: number = 250;

const REL_MINUTE_MS: number = 60 * 1000;
const REL_HOUR_MS: number = 60 * 60 * 1000;
const REL_DAY_MS: number = 24 * 60 * 60 * 1000;
const REL_MONTH_MS: number = 30 * REL_DAY_MS;

/** 是否为可用时间戳（有限正数） */
function isUsableTime(ms: number): boolean {
  return typeof ms === 'number' && isFinite(ms) && ms > 0;
}

/**
 * 本地日期起点（当天 00:00:00.000）。`formatListTime(ms, now)` 只依赖 now 的日期部分，
 * 因此把日期起点作为结果行的时间基准与传入真实 now 得到完全一致的文案，
 * 但该值一天只变一次，结果列表不会随分钟级时钟刷新而重绘。
 * 非法输入返回 0。
 */
export function startOfLocalDay(nowMs: number): number {
  if (!isUsableTime(nowMs)) {
    return 0;
  }
  const d: Date = new Date(nowMs);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate()).getTime();
}

/** 下一个本地零点（次日 00:00:00.000）；非法输入返回 0 */
export function nextLocalMidnightMs(nowMs: number): number {
  if (!isUsableTime(nowMs)) {
    return 0;
  }
  const d: Date = new Date(nowMs);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1).getTime();
}

/**
 * 单个时间戳 ts 的相对时间文案在 nowMs 之后最早可能发生变化的时刻：
 * - ts 非法（<=0 / NaN）：`formatRelativeTime` 固定返回「尚未扫描」，返回 0 表示永不变化；
 * - 未来时间戳或「刚刚」区间：变化于 ts + 1 分钟（进入「1 分钟前」）；
 * - 分钟桶（< 1 小时）：下一个整分钟边界；
 * - 小时桶（< 24 小时）：下一个整小时边界；
 * - 天桶（< 30 天）：下一个整天边界；
 * - 超过 30 天：文案回退为 `formatListTime(ts, now)`，只随 now 的日期变化 → 下一个本地零点。
 * 返回值保证严格大于 nowMs（nowMs 非法时返回 0）。
 */
export function relativeChangeAtMs(ts: number, nowMs: number): number {
  if (!isUsableTime(ts) || !isUsableTime(nowMs)) {
    return 0;
  }
  const diff: number = nowMs - ts;
  if (diff < REL_MINUTE_MS) {
    return ts + REL_MINUTE_MS;
  }
  if (diff < REL_HOUR_MS) {
    return ts + (Math.floor(diff / REL_MINUTE_MS) + 1) * REL_MINUTE_MS;
  }
  if (diff < REL_DAY_MS) {
    return ts + (Math.floor(diff / REL_HOUR_MS) + 1) * REL_HOUR_MS;
  }
  if (diff < REL_MONTH_MS) {
    return ts + (Math.floor(diff / REL_DAY_MS) + 1) * REL_DAY_MS;
  }
  return nextLocalMidnightMs(nowMs);
}

/**
 * 下一次时钟刷新应等待的毫秒数：
 * - 取所有时间戳相对文案变化时刻与次日零点中的最早者（次日零点保证跨天后结果行日期标签刷新）；
 * - 等待值加 1 ms 以避免定时器提前触发时仍停在边界之前，再夹在 [MIN_CLOCK_DELAY_MS, MAX_CLOCK_DELAY_MS]；
 * - nowMs 非法时直接返回 MAX_CLOCK_DELAY_MS；
 * - 不修改 timestamps。
 */
export function nextClockDelayMs(nowMs: number, timestamps: number[]): number {
  if (!isUsableTime(nowMs)) {
    return MAX_CLOCK_DELAY_MS;
  }
  let earliest: number = nextLocalMidnightMs(nowMs);
  for (let i = 0; i < timestamps.length; i++) {
    const at: number = relativeChangeAtMs(timestamps[i], nowMs);
    if (at > 0 && (earliest <= 0 || at < earliest)) {
      earliest = at;
    }
  }
  if (earliest <= 0) {
    return MAX_CLOCK_DELAY_MS;
  }
  let delay: number = earliest - nowMs + 1;
  if (!(delay > MIN_CLOCK_DELAY_MS)) {
    delay = MIN_CLOCK_DELAY_MS;
  }
  if (delay > MAX_CLOCK_DELAY_MS) {
    delay = MAX_CLOCK_DELAY_MS;
  }
  return Math.floor(delay);
}
