/**
 * 倒排 posting 列表运算（纯函数）。
 * posting 均为严格升序的记录 id 数组（id 只增不复用），结果保持升序。
 */

/** 两个升序数组求交（双指针），不修改入参 */
export function intersectTwo(a: number[], b: number[]): number[] {
  const out: number[] = [];
  let i: number = 0;
  let j: number = 0;
  while (i < a.length && j < b.length) {
    const va: number = a[i];
    const vb: number = b[j];
    if (va === vb) {
      out.push(va);
      i++;
      j++;
    } else if (va < vb) {
      i++;
    } else {
      j++;
    }
  }
  return out;
}

/**
 * 多个升序 posting 列表求交：按长度从短到长依次求交，任一为空立即返回空。
 * 单列表直接返回原数组（不复制、不修改）；不修改入参。
 */
export function intersectAll(lists: number[][]): number[] {
  if (lists.length === 0) {
    return [];
  }
  if (lists.length === 1) {
    return lists[0];
  }
  const sorted: number[][] = lists.slice().sort((x: number[], y: number[]) => x.length - y.length);
  let current: number[] = sorted[0];
  for (let i = 1; i < sorted.length; i++) {
    if (current.length === 0) {
      return current;
    }
    current = intersectTwo(current, sorted[i]);
  }
  return current;
}
