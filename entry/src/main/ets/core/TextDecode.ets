/**
 * 文本解码与二进制嗅探（纯逻辑，Node 可测）
 * ------------------------------------------------------------------
 * AI 摘要输入抽取前的最后一道过滤（设计方案 §3.1 / §8）：
 * - 支持 UTF-8（含 BOM）、UTF-16LE / UTF-16BE（含 BOM）；
 * - 无 BOM 时对前 4 KB 做二进制嗅探（NUL 字节 / 高比例控制字符 → BINARY）；
 * - UTF-8 严格校验：任何非法序列 → DECODE_FAILED（不产生半截乱码摘要）；
 * - 输出结构带 bytes（原始字节数）与 encoding，供日志与统计使用（不落正文）。
 */
import { utf8Decode } from './AiSummaryCodec';

export const TEXT_DECODE_ERR_BINARY: string = 'BINARY';
export const TEXT_DECODE_ERR_FAILED: string = 'DECODE_FAILED';

export class TextDecodeResult {
  ok: boolean = false;
  text: string = '';
  encoding: string = '';
  bytes: number = 0;
  truncated: boolean = false;
  reason: string = '';
}

const SNIFF_BYTES: number = 4096;
const CTRL_RATIO_LIMIT: number = 0.1;

function isContinuation(b: number): boolean {
  return (b & 0xc0) === 0x80;
}

/** 严格校验 UTF-8 字节序列（start..end），返回是否全部合法 */
export function isValidUtf8(bytes: Uint8Array, start: number, end: number): boolean {
  let i: number = start;
  while (i < end) {
    const b: number = bytes[i];
    if (b < 0x80) {
      i += 1;
    } else if (b >= 0xc2 && b <= 0xdf) {
      if (i + 1 >= end || !isContinuation(bytes[i + 1])) {
        return false;
      }
      i += 2;
    } else if (b === 0xe0) {
      if (i + 2 >= end) {
        return false;
      }
      const b1: number = bytes[i + 1];
      const b2: number = bytes[i + 2];
      if (b1 < 0xa0 || b1 > 0xbf || !isContinuation(b2)) {
        return false;
      }
      i += 3;
    } else if (b >= 0xe1 && b <= 0xec) {
      if (i + 2 >= end || !isContinuation(bytes[i + 1]) || !isContinuation(bytes[i + 2])) {
        return false;
      }
      i += 3;
    } else if (b === 0xed) {
      if (i + 2 >= end) {
        return false;
      }
      const b1: number = bytes[i + 1];
      if (b1 < 0x80 || b1 > 0x9f || !isContinuation(bytes[i + 2])) {
        return false; // 代理区（U+D800..U+DFFF）非法
      }
      i += 3;
    } else if (b >= 0xee && b <= 0xef) {
      if (i + 2 >= end || !isContinuation(bytes[i + 1]) || !isContinuation(bytes[i + 2])) {
        return false;
      }
      i += 3;
    } else if (b === 0xf0) {
      if (i + 3 >= end) {
        return false;
      }
      const b1: number = bytes[i + 1];
      if (b1 < 0x90 || b1 > 0xbf || !isContinuation(bytes[i + 2]) || !isContinuation(bytes[i + 3])) {
        return false;
      }
      i += 4;
    } else if (b >= 0xf1 && b <= 0xf3) {
      if (i + 3 >= end || !isContinuation(bytes[i + 1]) || !isContinuation(bytes[i + 2]) ||
        !isContinuation(bytes[i + 3])) {
        return false;
      }
      i += 4;
    } else if (b === 0xf4) {
      if (i + 3 >= end) {
        return false;
      }
      const b1: number = bytes[i + 1];
      if (b1 < 0x80 || b1 > 0x8f || !isContinuation(bytes[i + 2]) || !isContinuation(bytes[i + 3])) {
        return false;
      }
      i += 4;
    } else {
      return false;
    }
  }
  return true;
}

/** 无 BOM 首段嗅探：NUL 字节或高比例控制字符 → 判定为二进制 */
function looksBinary(bytes: Uint8Array): boolean {
  const n: number = Math.min(bytes.length, SNIFF_BYTES);
  let ctrl: number = 0;
  for (let i = 0; i < n; i++) {
    const b: number = bytes[i];
    if (b === 0) {
      return true;
    }
    const isTextCtrl: boolean = b === 0x09 || b === 0x0a || b === 0x0d || b === 0x0c;
    if ((b < 0x20 && !isTextCtrl) || b === 0x7f) {
      ctrl += 1;
    }
  }
  return n > 0 && ctrl / n > CTRL_RATIO_LIMIT;
}

function decodeUtf16(bytes: Uint8Array, start: number, littleEndian: boolean): string {
  const units: number[] = [];
  for (let i = start; i + 1 < bytes.length; i += 2) {
    const u: number = littleEndian ? (bytes[i] | (bytes[i + 1] << 8)) : ((bytes[i] << 8) | bytes[i + 1]);
    units.push(u);
  }
  // 分块拼接，避免单次超长参数列表
  let out: string = '';
  const CHUNK: number = 4096;
  for (let i = 0; i < units.length; i += CHUNK) {
    const end: number = Math.min(units.length, i + CHUNK);
    let part: string = '';
    for (let k = i; k < end; k++) {
      part += String.fromCharCode(units[k]);
    }
    out += part;
  }
  return out;
}

function utf16LooksText(bytes: Uint8Array, start: number, littleEndian: boolean): boolean {
  const n: number = Math.min(bytes.length - start, SNIFF_BYTES);
  if (n < 2) {
    return true;
  }
  let bad: number = 0;
  let units: number = 0;
  for (let i = start; i + 1 < start + n; i += 2) {
    const u: number = littleEndian ? (bytes[i] | (bytes[i + 1] << 8)) : ((bytes[i] << 8) | bytes[i + 1]);
    units += 1;
    const ok: boolean = u === 0x09 || u === 0x0a || u === 0x0d || (u >= 0x20 && u !== 0x7f);
    if (!ok) {
      bad += 1;
    }
  }
  return units > 0 && bad / units <= CTRL_RATIO_LIMIT;
}

/**
 * 解码一段文件字节为文本。
 * @param bytes 已读取的字节（调用方负责限量，例如 AI_MAX_FILE_BYTES）
 * @param truncated 是否因上限被截断（结果中透传）
 */
export function decodeText(bytes: Uint8Array, truncated: boolean = false): TextDecodeResult {
  const out: TextDecodeResult = new TextDecodeResult();
  out.bytes = bytes.length;
  out.truncated = truncated;
  if (bytes.length === 0) {
    out.ok = true;
    out.encoding = 'utf-8';
    out.text = '';
    return out;
  }
  // BOM 识别
  if (bytes.length >= 3 && bytes[0] === 0xef && bytes[1] === 0xbb && bytes[2] === 0xbf) {
    const body: Uint8Array = bytes.subarray(3);
    if (!isValidUtf8(body, 0, body.length)) {
      out.reason = TEXT_DECODE_ERR_FAILED;
      return out;
    }
    out.ok = true;
    out.encoding = 'utf-8';
    out.text = utf8Decode(bytes, 3, bytes.length - 3);
    return out;
  }
  if (bytes.length >= 2 && bytes[0] === 0xff && bytes[1] === 0xfe) {
    if (!utf16LooksText(bytes, 2, true)) {
      out.reason = TEXT_DECODE_ERR_BINARY;
      return out;
    }
    out.ok = true;
    out.encoding = 'utf-16le';
    out.text = decodeUtf16(bytes, 2, true);
    return out;
  }
  if (bytes.length >= 2 && bytes[0] === 0xfe && bytes[1] === 0xff) {
    if (!utf16LooksText(bytes, 2, false)) {
      out.reason = TEXT_DECODE_ERR_BINARY;
      return out;
    }
    out.ok = true;
    out.encoding = 'utf-16be';
    out.text = decodeUtf16(bytes, 2, false);
    return out;
  }
  // 无 BOM：先做二进制嗅探，再严格 UTF-8 校验
  if (looksBinary(bytes)) {
    out.reason = TEXT_DECODE_ERR_BINARY;
    return out;
  }
  if (!isValidUtf8(bytes, 0, bytes.length)) {
    out.reason = TEXT_DECODE_ERR_FAILED;
    return out;
  }
  out.ok = true;
  out.encoding = 'utf-8';
  out.text = utf8Decode(bytes, 0, bytes.length);
  return out;
}
