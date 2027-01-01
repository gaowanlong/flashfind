import { FileRecord } from './Models';

/** 参与排序的结果项：记录 + 相关度 + 入队序号（同分时按序号保持稳定顺序） */
export class RankedItem {
  record: FileRecord;
  score: number;
  order: number;

  constructor(record: FileRecord, score: number, order: number) {
    this.record = record;
    this.score = score;
    this.order = order;
  }
}

/**
 * 有界 Top-K 收集器（堆顶为当前保留项中最差的一个）。
 * ------------------------------------------------------------------
 * 只保留排序最靠前的 limit 项，用 O(n log K) 次比较替代
 * 「收集全部命中 + 全量排序」的 O(n log n) 与等量临时对象分配。
 * compare(a, b) < 0 表示 a 应排在 b 前面；compare 返回 0 时按入队序号
 * 维持先入队者在前，与稳定排序的结果一致（便于与旧实现逐项对照）。
 */
export class TopKCollector {
  private readonly limit: number;
  private readonly compare: (a: RankedItem, b: RankedItem) => number;
  private heap: RankedItem[] = [];
  private seq: number = 0;
  private offered: number = 0;

  constructor(limit: number, compare: (a: RankedItem, b: RankedItem) => number) {
    this.limit = limit > 0 ? Math.floor(limit) : 0;
    this.compare = compare;
  }

  /** 提交一个命中项；超出 limit 时仅当优于当前最差项才进入保留集合 */
  offer(record: FileRecord, score: number): void {
    this.offered++;
    if (this.limit <= 0) {
      return;
    }
    const item: RankedItem = new RankedItem(record, score, this.seq);
    this.seq++;
    if (this.heap.length < this.limit) {
      this.heap.push(item);
      this.siftUp(this.heap.length - 1);
      return;
    }
    if (this.compareRanked(item, this.heap[0]) < 0) {
      this.heap[0] = item;
      this.siftDown(0);
    }
  }

  /** 已提交的命中总数（不受 limit 截断影响） */
  total(): number {
    return this.offered;
  }

  /** 当前保留的项数（<= limit） */
  size(): number {
    return this.heap.length;
  }

  /** 返回保留项，按排序规则从优到劣排列 */
  items(): RankedItem[] {
    const out: RankedItem[] = this.heap.slice();
    out.sort((a: RankedItem, b: RankedItem) => this.compareRanked(a, b));
    return out;
  }

  private compareRanked(a: RankedItem, b: RankedItem): number {
    const c: number = this.compare(a, b);
    if (c !== 0) {
      return c;
    }
    return a.order - b.order;
  }

  /** 堆性质：父节点不优于子节点（父节点更差或相等） */
  private siftUp(index: number): void {
    let i: number = index;
    while (i > 0) {
      const parent: number = (i - 1) >> 1;
      if (this.compareRanked(this.heap[i], this.heap[parent]) <= 0) {
        break;
      }
      const tmp: RankedItem = this.heap[i];
      this.heap[i] = this.heap[parent];
      this.heap[parent] = tmp;
      i = parent;
    }
  }

  private siftDown(index: number): void {
    let i: number = index;
    const n: number = this.heap.length;
    while (true) {
      let worst: number = i;
      const left: number = i * 2 + 1;
      const right: number = left + 1;
      if (left < n && this.compareRanked(this.heap[left], this.heap[worst]) > 0) {
        worst = left;
      }
      if (right < n && this.compareRanked(this.heap[right], this.heap[worst]) > 0) {
        worst = right;
      }
      if (worst === i) {
        break;
      }
      const tmp: RankedItem = this.heap[i];
      this.heap[i] = this.heap[worst];
      this.heap[worst] = tmp;
      i = worst;
    }
  }
}
