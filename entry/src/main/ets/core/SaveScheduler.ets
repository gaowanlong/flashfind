/**
 * 索引保存调度状态机（纯逻辑，不做 IO、不创建定时器，可在 Node 单测）
 * ------------------------------------------------------------------
 * 目标：把频繁的「状态变更 → 立刻整份重写快照」改为「合并去抖 + 在途互斥 + 立即冲洗」：
 *   - 短时间内的多次修改合并为一次保存（去抖 SAVE_DEBOUNCE_MS）；
 *   - 连续修改时最多等待 SAVE_MAX_WAIT_MS 必落盘一次（避免持续输入时永远不写）；
 *   - 同一时刻只允许一次保存在途（busy），保存期间产生的新修改在完成后按剩余延迟继续；
 *   - request(now, true) / take(now, true) 支持关键操作（重命名、扫描完成、退出前）
 *     跳过去抖立即保存。
 *
 * 调用方（IndexService）按返回值安排/清除定时器：
 *   delay = scheduler.request(now)        // >=0 安排定时器；-1 表示保存在途，等 complete()
 *   if (scheduler.take(now)) { ...保存...; next = scheduler.complete(now2); }
 */

/** 修改后延迟落盘时间（毫秒） */
export const SAVE_DEBOUNCE_MS: number = 400;
/** 持续修改时最长等待落盘时间（毫秒） */
export const SAVE_MAX_WAIT_MS: number = 3000;

export class SaveScheduler {
  private dirty: boolean = false;
  private dueAt: number = -1;
  private busy: boolean = false;
  private dirtySince: number = 0;

  /** 是否有尚未写盘的修改（含正在写入期间再次产生的修改） */
  isDirty(): boolean {
    return this.dirty;
  }

  /** 是否有保存在途 */
  isBusy(): boolean {
    return this.busy;
  }

  /**
   * 标记状态已修改并计算应落盘的时间点。
   * @param now 当前时间（毫秒）
   * @param immediate 是否跳过去抖立即保存
   * @returns 距离应触发保存的毫秒数（>=0，调用方据此安排定时器）；
   *          -1 表示当前有保存在途，调用方无需安排定时器，待 complete() 返回后续延迟
   */
  request(now: number, immediate: boolean = false): number {
    if (!this.dirty) {
      this.dirty = true;
      this.dirtySince = now;
    }
    if (immediate) {
      this.dueAt = now;
    } else {
      const debounceDue: number = now + SAVE_DEBOUNCE_MS;
      const maxDue: number = this.dirtySince + SAVE_MAX_WAIT_MS;
      this.dueAt = debounceDue < maxDue ? debounceDue : maxDue;
    }
    if (this.busy) {
      return -1;
    }
    return Math.max(0, this.dueAt - now);
  }

  /**
   * 是否已到可保存时刻。
   * @param force true 用于 flush：忽略去抖时间，只要 dirty 且无保存在途即可取走
   */
  canTake(now: number, force: boolean = false): boolean {
    if (!this.dirty || this.busy) {
      return false;
    }
    return force || now >= this.dueAt;
  }

  /** 取走待保存状态并进入在途（busy）；返回 false 表示当前不应保存 */
  take(now: number, force: boolean = false): boolean {
    if (!this.canTake(now, force)) {
      return false;
    }
    this.busy = true;
    this.dirty = false;
    this.dueAt = -1;
    return true;
  }

  /**
   * 结束在途保存。
   * @returns 若保存期间又产生了修改，返回距离下次保存的毫秒数（>=0）；否则 -1
   */
  complete(now: number): number {
    this.busy = false;
    if (!this.dirty) {
      this.dueAt = -1;
      return -1;
    }
    return Math.max(0, this.dueAt - now);
  }

  /** 距离下次可保存的毫秒数；无待保存或保存在途时返回 -1 */
  nextDelay(now: number): number {
    if (!this.dirty || this.busy) {
      return -1;
    }
    return Math.max(0, this.dueAt - now);
  }
}
