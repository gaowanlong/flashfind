/**
 * 扫描收录预算：为单次扫描的条目数量设置上限，
 * 防止误选整盘/主目录导致索引无界膨胀、内存与快照体积失控。
 * 达到上限后 tryAccept 返回 false 且 capped 置为 true；之后的调用同样返回 false。
 */
export class ScanBudget {
  readonly limit: number;
  accepted: number = 0;
  capped: boolean = false;

  constructor(limit: number) {
    const normalized: number = Math.floor(limit);
    this.limit = normalized > 0 ? normalized : 0;
  }

  /** 尝试接收 count 个条目：总接收数不超过 limit 时成功并累加，否则标记 capped 并返回 false */
  tryAccept(count: number = 1): boolean {
    if (count <= 0) {
      return !this.capped;
    }
    if (this.capped) {
      return false;
    }
    if (this.accepted + count > this.limit) {
      this.capped = true;
      return false;
    }
    this.accepted += count;
    return true;
  }

  remaining(): number {
    if (this.capped) {
      return 0;
    }
    const left: number = this.limit - this.accepted;
    return left > 0 ? left : 0;
  }

  reachedLimit(): boolean {
    return this.capped || this.accepted >= this.limit;
  }
}
