import { ScanPhase, ScanProgress } from './Models';
import { formatNumber } from './Formatters';

/**
 * 扫描取消令牌状态：未请求 → 已请求（等待检查点消费）→ 已生效（扫描循环已中止）
 * 令牌为一次性：每次扫描任务新建一个，取消后不可恢复为 ACTIVE。
 */
export enum ScanCancelState {
  ACTIVE = 'active',
  REQUESTED = 'requested',
  HONORED = 'honored'
}

/**
 * 扫描取消令牌（P1-6）
 * 由调用方（页面）创建并持有；扫描循环在检查点调用 abortAtCheckpoint()。
 * 语义保证：
 * - requestCancel 幂等：只有首次调用返回 true 并记录请求时间，重复请求不改变已生效状态；
 * - abortAtCheckpoint 在未请求时返回 false；请求后首次调用生效并记录时间；生效后持续返回 true；
 * - 请求取消不会自动生效，必须经过检查点，确保中止发生在安全边界（目录之间 / 条目分块之间）。
 */
export class ScanCancelToken {
  private current: ScanCancelState = ScanCancelState.ACTIVE;
  private requestedAtMs: number = 0;
  private honoredAtMs: number = 0;
  private requests: number = 0;
  private checkpoints: number = 0;

  /** 请求取消：首次调用返回 true 并记录时间；重复调用返回 false，不改变已生效状态 */
  requestCancel(nowMs: number = 0): boolean {
    this.requests++;
    if (this.current !== ScanCancelState.ACTIVE) {
      return false;
    }
    this.current = ScanCancelState.REQUESTED;
    this.requestedAtMs = nowMs;
    return true;
  }

  /** 是否已请求取消（含已生效） */
  isRequested(): boolean {
    return this.current !== ScanCancelState.ACTIVE;
  }

  /** 取消是否已在检查点生效（扫描已中止） */
  isHonored(): boolean {
    return this.current === ScanCancelState.HONORED;
  }

  /**
   * 检查点：未请求返回 false；已请求时标记生效并返回 true；生效后继续返回 true（短路后续检查）。
   * 每次调用都会累加检查点计数，供诊断与测试观察。
   */
  abortAtCheckpoint(nowMs: number = 0): boolean {
    this.checkpoints++;
    if (this.current === ScanCancelState.ACTIVE) {
      return false;
    }
    if (this.current === ScanCancelState.REQUESTED) {
      this.current = ScanCancelState.HONORED;
      this.honoredAtMs = nowMs;
    }
    return true;
  }

  state(): ScanCancelState {
    return this.current;
  }

  /** 首次请求取消的时间戳；未请求时为 0 */
  requestedAt(): number {
    return this.requestedAtMs;
  }

  /** 取消在检查点生效的时间戳；未生效时为 0 */
  honoredAt(): number {
    return this.honoredAtMs;
  }

  /** 收到的取消请求次数（含重复请求） */
  requestCount(): number {
    return this.requests;
  }

  /** 经过的检查点次数（含未请求时的空检查） */
  checkpointCount(): number {
    return this.checkpoints;
  }
}

export enum ScanCancelDecision {
  CONTINUE = 'continue',
  ABORT = 'abort'
}

/**
 * 按扫描阶段裁决取消请求：
 * - ENUMERATING：调用检查点，已请求取消则返回 ABORT（丢弃本次结果，旧索引保持不变）；
 * - APPLYING / SAVING：返回 CONTINUE（已开始写入索引，需写完当前根目录以保证一致性，
 *   由调用方在写入完成后标记 cancelDeferred 并停止后续根目录）；
 * - IDLE / DONE / CANCELLED：返回 CONTINUE。
 */
export function decideScanCancel(token: ScanCancelToken | null, phase: ScanPhase,
  nowMs: number = 0): ScanCancelDecision {
  if (token === null) {
    return ScanCancelDecision.CONTINUE;
  }
  if (phase === ScanPhase.ENUMERATING) {
    return token.abortAtCheckpoint(nowMs) ? ScanCancelDecision.ABORT : ScanCancelDecision.CONTINUE;
  }
  return ScanCancelDecision.CONTINUE;
}

/** 取消在写入前生效时的提示：索引、缓存与根目录状态均保持更新前的内容 */
export function scanCancelledMessage(rootName: string): string {
  return '已停止更新「' + rootName + '」，索引保持为更新前的内容';
}

/** 取消请求在写入阶段才到达时的提示：当前根目录已完整写入，不再继续后续位置 */
export function scanCancelDeferredMessage(rootName: string): string {
  return '已停止更新：「' + rootName + '」已完成写入';
}

/** 批量扫描被取消后的整体汇总（供页面 toast 使用） */
export class ScanStopSummary {
  /** 取消前已完整写入的位置数（含 deferredRoot 指向的那一个） */
  completed: number = 0;
  /** 在枚举阶段被中止、索引保持更新前内容的位置名（没有则为空串） */
  cancelledRoot: string = '';
  /** 写入阶段才收到取消、已完整写入的位置名（没有则为空串） */
  deferredRoot: string = '';
  /** 取消后未开始处理的其它位置数 */
  skipped: number = 0;
}

/**
 * 生成停止更新的汇总提示：
 * - 未发生取消（无中止 / 无跳过 / 无延后写入）时返回空串，调用方按正常完成提示；
 * - 否则以「已停止更新：」开头，依次说明已完成数量、被中止位置、未开始位置。
 */
export function describeScanStop(summary: ScanStopSummary): string {
  const deferred: boolean = summary.deferredRoot.length > 0;
  const aborted: boolean = summary.cancelledRoot.length > 0;
  const skipped: number = summary.skipped > 0 ? summary.skipped : 0;
  if (!deferred && !aborted && skipped === 0) {
    return '';
  }
  const parts: string[] = [];
  if (deferred) {
    parts.push('「' + summary.deferredRoot + '」已完成写入');
  } else if (summary.completed > 0) {
    parts.push('已完成 ' + summary.completed.toString() + ' 个位置');
  }
  if (aborted) {
    parts.push('「' + summary.cancelledRoot + '」保持更新前的内容');
  }
  if (skipped > 0) {
    parts.push(skipped.toString() + ' 个位置未开始');
  }
  return '已停止更新：' + parts.join('，');
}

/** 软性规模提示阈值：单次扫描已发现条目达到该值时提示条目较多、可随时停止 */
export const LARGE_SCAN_WARN_RECORDS: number = 50000;

/** 是否达到规模提示阈值（非法或非正阈值回退为默认阈值） */
export function isLargeScan(recordsSeen: number, warnAt: number = LARGE_SCAN_WARN_RECORDS): boolean {
  const threshold: number = warnAt > 0 ? warnAt : LARGE_SCAN_WARN_RECORDS;
  return recordsSeen >= threshold;
}

/**
 * 摘要栏扫描状态文案（P1-1 从页面抽出，纯函数，便于单测）：
 * - 已请求停止：「正在停止更新索引…」
 * - 尚无进度：「正在更新索引…」
 * - 写入阶段（APPLYING 且总数已知）：「正在更新索引「X」… 写入 a / b 项」
 * - 枚举阶段：「正在索引「X」… 已发现 n 项」，达到规模阈值追加「（条目较多，可随时停止）」
 */
export function describeScanStatus(cancelRequested: boolean, progress: ScanProgress | null): string {
  if (cancelRequested) {
    return '正在停止更新索引…';
  }
  if (progress === null) {
    return '正在更新索引…';
  }
  if (progress.phase === ScanPhase.APPLYING && progress.applyTotal > 0) {
    return '正在更新索引「' + progress.rootName + '」… 写入 ' + formatNumber(progress.applied) + ' / ' +
      formatNumber(progress.applyTotal) + ' 项';
  }
  if (progress.rootName.length === 0) {
    return '正在更新索引…';
  }
  const base: string = '正在索引「' + progress.rootName + '」… 已发现 ' + formatNumber(progress.filesSeen) + ' 项';
  if (isLargeScan(progress.filesSeen)) {
    return base + '（条目较多，可随时停止）';
  }
  return base;
}
