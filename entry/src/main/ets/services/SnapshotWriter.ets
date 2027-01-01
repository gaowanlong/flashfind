import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { util } from '@kit.ArkTS';
import { ChunkWriteResult, writeAllChunks } from '../core/ChunkWrite';

/**
 * 快照写入任务（在 TaskPool 工作线程执行）
 * ------------------------------------------------------------------
 * 把序列化后的 JSON 文本编码为 UTF-8 字节，分块写入临时文件并校验写入字节数，
 * 再 fsync、校验临时文件大小，最后 rename 原子替换目标快照。
 * 返回空串表示成功；非空字符串为失败原因（跨线程只传递 string，避免序列化自定义类实例）。
 *
 * 注意：函数被 @Concurrent 装饰，不能捕获外部闭包变量，只能使用参数与 import 的模块；
 * 因此失败清理（关闭 fd、删除临时文件）在函数内联完成，不依赖外部闭包。
 */
@Concurrent
export function writeSnapshotTask(tempPath: string, filePath: string, text: string): string {
  let fd: number = -1;
  try {
    const encoder: util.TextEncoder = new util.TextEncoder();
    const bytes: Uint8Array = encoder.encodeInto(text);
    const total: number = bytes.length;
    const buffer: ArrayBuffer = bytes.buffer as ArrayBuffer;
    try {
      if (fs.accessSync(tempPath)) {
        fs.unlinkSync(tempPath);
      }
    } catch (accessError) {
      // 临时文件不存在
    }
    const file: fs.File = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
    fd = file.fd;
    const outcome: ChunkWriteResult = writeAllChunks(total, (offset: number, length: number): number => {
      return fs.writeSync(fd, buffer.slice(offset, offset + length));
    });
    if (!outcome.ok) {
      throw new Error(outcome.message);
    }
    fs.fsyncSync(fd);
    const stat: fs.Stat = fs.statSync(tempPath);
    if (stat.size !== total) {
      throw new Error('临时文件大小校验失败（期望 ' + total.toString() + ' 字节，实际 ' +
        stat.size.toString() + ' 字节）');
    }
    fs.closeSync(fd);
    fd = -1;
    fs.renameSync(tempPath, filePath);
    return '';
  } catch (error) {
    if (fd >= 0) {
      try {
        fs.closeSync(fd);
      } catch (closeError) {
        // 忽略关闭异常
      }
    }
    try {
      if (fs.accessSync(tempPath)) {
        fs.unlinkSync(tempPath);
      }
    } catch (removeError) {
      // 忽略清理异常
    }
    const err: BusinessError = error as BusinessError;
    return (err !== undefined && err !== null && err.message !== undefined && err.message.length > 0) ?
      err.message : '写入索引缓存失败';
  }
}
