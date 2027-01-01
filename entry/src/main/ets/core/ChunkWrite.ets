/**
 * 分块写完整缓冲区（纯逻辑，不依赖文件系统，可在 Node 单测）
 * ------------------------------------------------------------------
 * 背景：fileIo.writeSync 的返回值是「本次实际写入的字节数」，可能小于请求长度
 * （短写），原实现忽略返回值，短写时仍报告成功，快照会被静默截断。
 * 本模块把「反复写入直到全部写完」的循环与返回值校验抽成纯函数：
 *   - 每次最多写入 WRITE_CHUNK_BYTES（1 MiB），避免一次性构造超大 ArrayBuffer 切片；
 *   - 短写（0 < n < 请求长度）时推进偏移继续写剩余部分；
 *   - 返回 0/负数、返回非整数/非有限数、返回超过请求长度、writeChunk 抛异常，
 *     一律判定失败，并在结果里保留已写字节数与失败原因。
 */

export const WRITE_CHUNK_BYTES: number = 1024 * 1024;

export class ChunkWriteResult {
  ok: boolean = false;
  /** 已成功写入的字节数（失败时为失败前累计的字节数） */
  bytesWritten: number = 0;
  /** 成功完成的写入调用次数（含短写重试） */
  chunks: number = 0;
  message: string = '';
}

/**
 * 反复调用 writeChunk(offset, length) 直到 totalBytes 全部写完。
 * writeChunk 必须从文件当前偏移（或按 offset 对应的位置）写入，返回本次实际写入的字节数。
 */
export function writeAllChunks(totalBytes: number,
  writeChunk: (offset: number, length: number) => number): ChunkWriteResult {
  const result: ChunkWriteResult = new ChunkWriteResult();
  if (!Number.isFinite(totalBytes) || totalBytes < 0 || Math.floor(totalBytes) !== totalBytes) {
    result.message = '待写入字节数非法（' + String(totalBytes) + '）';
    return result;
  }
  if (totalBytes === 0) {
    result.ok = true;
    return result;
  }
  let offset: number = 0;
  while (offset < totalBytes) {
    const remaining: number = totalBytes - offset;
    const length: number = remaining < WRITE_CHUNK_BYTES ? remaining : WRITE_CHUNK_BYTES;
    let written: number = 0;
    try {
      written = writeChunk(offset, length);
    } catch (error) {
      const err: Error = error as Error;
      const reason: string = err !== undefined && err !== null && err.message !== undefined && err.message.length > 0 ?
        err.message : '未知异常';
      result.bytesWritten = offset;
      result.message = '写入异常：' + reason + '（已写入 ' + offset.toString() + ' / ' +
        totalBytes.toString() + ' 字节）';
      return result;
    }
    if (typeof written !== 'number' || !Number.isFinite(written) || Math.floor(written) !== written) {
      result.bytesWritten = offset;
      result.message = '写入返回值非法（请求 ' + length.toString() + ' 字节，返回 ' + String(written) +
        '；已写入 ' + offset.toString() + ' / ' + totalBytes.toString() + ' 字节）';
      return result;
    }
    if (written <= 0) {
      result.bytesWritten = offset;
      result.message = '写入中断（请求 ' + length.toString() + ' 字节，写入 ' + written.toString() +
        ' 字节；已写入 ' + offset.toString() + ' / ' + totalBytes.toString() + ' 字节）';
      return result;
    }
    if (written > length) {
      result.bytesWritten = offset;
      result.message = '写入长度越界（请求 ' + length.toString() + ' 字节，返回 ' + written.toString() +
        '；已写入 ' + offset.toString() + ' / ' + totalBytes.toString() + ' 字节）';
      return result;
    }
    offset += written;
    result.chunks++;
  }
  result.ok = true;
  result.bytesWritten = offset;
  return result;
}
