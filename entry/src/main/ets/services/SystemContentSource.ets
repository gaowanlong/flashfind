/**
 * 摘要待生成文件的内容读取（ContentSourcePort → fileIo + core/TextDecode）
 * ------------------------------------------------------------------
 * 纪律（设计方案 §8）：
 * - 只读：不写、不改、不跟随符号链接（调用方传入的路径来自主索引已授权根）；
 * - 限量：超过 maxBytes 的普通文件直接返回 TOO_LARGE，不读取正文；
 * - 二进制 / 编码非法：返回 BINARY / DECODE_FAILED，由服务记为 UNSUPPORTED / 解码失败；
 * - 结果不落盘、不进日志（正文只在内存中流转给提示词与校验器）。
 */
import { fileIo as fs } from '@kit.CoreFileKit';
import { decodeText, TextDecodeResult } from '../core/TextDecode';
import { ContentSourcePort, TextReadResult } from '../core/SummaryModelPort';

export class SystemContentSource implements ContentSourcePort {
  async readText(path: string, maxBytes: number): Promise<TextReadResult> {
    const out: TextReadResult = new TextReadResult();
    let st: fs.Stat;
    try {
      st = fs.statSync(path);
    } catch (err) {
      void err;
      out.error = 'READ_FAILED';
      return out;
    }
    if (!st.isFile()) {
      out.error = 'READ_FAILED';
      return out;
    }
    out.bytes = st.size;
    if (maxBytes > 0 && st.size > maxBytes) {
      out.error = 'TOO_LARGE';
      return out;
    }
    if (st.size <= 0) {
      out.ok = true;
      out.text = '';
      return out;
    }
    let raw: ArrayBuffer = new ArrayBuffer(st.size);
    try {
      const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
      try {
        const n: number = fs.readSync(file.fd, raw, { length: st.size });
        if (n < 0) {
          out.error = 'READ_FAILED';
          return out;
        }
        out.bytes = n;
        if (n < st.size) {
          raw = raw.slice(0, n);
        }
      } finally {
        fs.closeSync(file);
      }
    } catch (err) {
      void err;
      out.error = 'READ_FAILED';
      return out;
    }
    const decoded: TextDecodeResult = decodeText(new Uint8Array(raw), false);
    out.bytes = decoded.bytes;
    if (!decoded.ok) {
      out.error = decoded.reason.length > 0 ? decoded.reason : 'DECODE_FAILED';
      return out;
    }
    out.ok = true;
    out.text = decoded.text;
    return out;
  }
}
