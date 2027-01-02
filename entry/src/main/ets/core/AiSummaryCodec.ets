/**
 * AI 摘要：二进制编码基础（设计方案 §5.3）
 * ------------------------------------------------------------------
 * - UTF-8 编解码（纯 JS，避免依赖系统 util）；
 * - varint / 定长整数读写（小端）；
 * - fnv1a32（桶定位与哈希）、crc32（桶完整性）；
 * - 桶文件格式：header(16B) + record[] + crc32(4B)。
 * 所有编解码均为纯函数，越界读立即抛错，不静默截断。
 */
import { AI_RECORD_MAX_BYTES, AI_SUMMARY_FORMAT_VERSION } from './AiSummaryLimits';

export const BUCKET_MAGIC: string = 'AIS1';
export const BUCKET_HEADER_BYTES: number = 16;
export const BUCKET_TRAILER_BYTES: number = 4;
export const KIND_META: number = 1;
export const KIND_DOCS: number = 2;
export const KIND_POSTINGS: number = 3;

// ---------- UTF-8 ----------

export function utf8Encode(text: string): Uint8Array {
  const out: number[] = [];
  const s: string = typeof text === 'string' ? text : String(text);
  for (let i = 0; i < s.length; i++) {
    let code: number = s.charCodeAt(i);
    if (code >= 0xd800 && code <= 0xdbff && i + 1 < s.length) {
      const low: number = s.charCodeAt(i + 1);
      if (low >= 0xdc00 && low <= 0xdfff) {
        code = 0x10000 + ((code - 0xd800) << 10) + (low - 0xdc00);
        i++;
      }
    }
    if (code < 0x80) {
      out.push(code);
    } else if (code < 0x800) {
      out.push(0xc0 | (code >> 6), 0x80 | (code & 0x3f));
    } else if (code < 0x10000) {
      out.push(0xe0 | (code >> 12), 0x80 | ((code >> 6) & 0x3f), 0x80 | (code & 0x3f));
    } else {
      out.push(0xf0 | (code >> 18), 0x80 | ((code >> 12) & 0x3f), 0x80 | ((code >> 6) & 0x3f),
        0x80 | (code & 0x3f));
    }
  }
  return Uint8Array.from(out);
}

export function utf8Decode(bytes: Uint8Array, start: number = 0, length: number = -1): string {
  const end: number = length < 0 ? bytes.length : Math.min(bytes.length, start + length);
  let out: string = '';
  let i: number = start;
  while (i < end) {
    const b0: number = bytes[i];
    let cp: number = 0;
    if (b0 < 0x80) {
      cp = b0;
      i++;
    } else if ((b0 & 0xe0) === 0xc0) {
      if (i + 1 >= end) {
        throw new Error('UTF8_TRUNCATED');
      }
      cp = ((b0 & 0x1f) << 6) | (bytes[i + 1] & 0x3f);
      i += 2;
    } else if ((b0 & 0xf0) === 0xe0) {
      if (i + 2 >= end) {
        throw new Error('UTF8_TRUNCATED');
      }
      cp = ((b0 & 0x0f) << 12) | ((bytes[i + 1] & 0x3f) << 6) | (bytes[i + 2] & 0x3f);
      i += 3;
    } else if ((b0 & 0xf8) === 0xf0) {
      if (i + 3 >= end) {
        throw new Error('UTF8_TRUNCATED');
      }
      cp = ((b0 & 0x07) << 18) | ((bytes[i + 1] & 0x3f) << 12) | ((bytes[i + 2] & 0x3f) << 6) |
        (bytes[i + 3] & 0x3f);
      i += 4;
    } else {
      throw new Error('UTF8_INVALID');
    }
    if (cp > 0xffff) {
      cp -= 0x10000;
      out += String.fromCharCode(0xd800 + (cp >> 10), 0xdc00 + (cp & 0x3ff));
    } else {
      out += String.fromCharCode(cp);
    }
  }
  return out;
}

// ---------- 哈希与校验 ----------

/** FNV-1a 32 位（对 UTF-8 字节；返回无符号整数） */
export function fnv1a32(text: string): number {
  const bytes: Uint8Array = utf8Encode(text);
  let hash: number = 0x811c9dc5;
  for (let i = 0; i < bytes.length; i++) {
    hash ^= bytes[i];
    hash = Math.imul(hash, 0x01000193);
  }
  return hash >>> 0;
}

let crcTable: Int32Array | null = null;

function ensureCrcTable(): Int32Array {
  if (crcTable === null) {
    const t: Int32Array = new Int32Array(256);
    for (let n = 0; n < 256; n++) {
      let c: number = n;
      for (let k = 0; k < 8; k++) {
        c = (c & 1) !== 0 ? (0xedb88320 ^ (c >>> 1)) : (c >>> 1);
      }
      t[n] = c;
    }
    crcTable = t;
  }
  return crcTable as Int32Array;
}

/** CRC-32（IEEE），返回无符号整数 */
export function crc32(bytes: Uint8Array, start: number = 0, end: number = -1): number {
  const table: Int32Array = ensureCrcTable();
  const stop: number = end < 0 ? bytes.length : Math.min(bytes.length, end);
  let c: number = 0xffffffff;
  for (let i = start; i < stop; i++) {
    c = table[(c ^ bytes[i]) & 0xff] ^ (c >>> 8);
  }
  return (c ^ 0xffffffff) >>> 0;
}

// ---------- 字节写入 / 读取 ----------

export class ByteWriter {
  private buf: number[] = [];

  length(): number {
    return this.buf.length;
  }

  u8(value: number): void {
    this.buf.push(value & 0xff);
  }

  u16(value: number): void {
    this.buf.push(value & 0xff, (value >>> 8) & 0xff);
  }

  u32(value: number): void {
    const v: number = value >>> 0;
    this.buf.push(v & 0xff, (v >>> 8) & 0xff, (v >>> 16) & 0xff, (v >>> 24) & 0xff);
  }

  /** 无符号 LEB128 varint（支持 0 ~ 2^53-1；负数 / 非有限值抛错） */
  varint(value: number): void {
    if (!Number.isFinite(value) || value < 0) {
      throw new Error('VARINT_INVALID');
    }
    let v: number = Math.floor(value);
    while (v >= 0x80) {
      this.buf.push((v % 128) | 0x80);
      v = Math.floor(v / 128);
    }
    this.buf.push(v);
  }

  raw(data: Uint8Array): void {
    for (let i = 0; i < data.length; i++) {
      this.buf.push(data[i]);
    }
  }

  bytesWithLength(data: Uint8Array): void {
    this.varint(data.length);
    this.raw(data);
  }

  str(text: string): void {
    const bytes: Uint8Array = utf8Encode(text);
    this.varint(bytes.length);
    this.raw(bytes);
  }

  toUint8Array(): Uint8Array {
    return Uint8Array.from(this.buf);
  }
}

export class ByteReader {
  private data: Uint8Array;
  private pos: number;

  constructor(data: Uint8Array, start: number = 0) {
    this.data = data;
    this.pos = start;
  }

  position(): number {
    return this.pos;
  }

  remaining(): number {
    return this.data.length - this.pos;
  }

  eof(): boolean {
    return this.pos >= this.data.length;
  }

  private need(n: number): void {
    if (n < 0 || this.pos + n > this.data.length) {
      throw new Error('EOF');
    }
  }

  u8(): number {
    this.need(1);
    const v: number = this.data[this.pos];
    this.pos += 1;
    return v;
  }

  u16(): number {
    this.need(2);
    const v: number = this.data[this.pos] | (this.data[this.pos + 1] << 8);
    this.pos += 2;
    return v;
  }

  u32(): number {
    this.need(4);
    const v: number = (this.data[this.pos] | (this.data[this.pos + 1] << 8) |
      (this.data[this.pos + 2] << 16) | (this.data[this.pos + 3] << 24)) >>> 0;
    this.pos += 4;
    return v;
  }

  varint(): number {
    let result: number = 0;
    let multiplier: number = 1;
    let count: number = 0;
    while (true) {
      const b: number = this.u8();
      result += (b & 0x7f) * multiplier;
      count++;
      if ((b & 0x80) === 0) {
        return result;
      }
      if (count >= 8) {
        throw new Error('VARINT_TOO_LONG');
      }
      multiplier *= 128;
    }
  }

  raw(n: number): Uint8Array {
    this.need(n);
    const slice: Uint8Array = this.data.slice(this.pos, this.pos + n);
    this.pos += n;
    return slice;
  }

  bytesWithLength(): Uint8Array {
    const n: number = this.varint();
    if (n > this.remaining()) {
      throw new Error('LENGTH_OVERFLOW');
    }
    return this.raw(n);
  }

  str(): string {
    const bytes: Uint8Array = this.bytesWithLength();
    return utf8Decode(bytes, 0, bytes.length);
  }
}

/** 便捷 varint 编码（单测 / 调试） */
export function encodeVarint(value: number): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  w.varint(value);
  return w.toUint8Array();
}

export class VarintRead {
  value: number = 0;
  next: number = 0;
}

export function decodeVarint(bytes: Uint8Array, offset: number = 0): VarintRead {
  const r: ByteReader = new ByteReader(bytes, offset);
  const out: VarintRead = new VarintRead();
  out.value = r.varint();
  out.next = r.position();
  return out;
}

// ---------- 桶文件格式 ----------

export class BucketRecord {
  kindFlags: number = 0;
  body: Uint8Array = new Uint8Array(0);
}

export class DecodedBucket {
  ok: boolean = true;
  error: string = '';
  kind: number = 0;
  bucket: number = 0;
  generation: number = 0;
  records: BucketRecord[] = [];
}

/** 编码一个桶文件：header(16) + record[] + crc32(4) */
export function encodeBucket(kind: number, bucket: number, generation: number,
  records: BucketRecord[]): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  w.u8(0x41); // 'A'
  w.u8(0x49); // 'I'
  w.u8(0x53); // 'S'
  w.u8(0x31); // '1'
  w.u16(AI_SUMMARY_FORMAT_VERSION);
  w.u8(kind);
  w.u8(bucket & 0xff);
  w.u32(records.length);
  w.u32(generation >>> 0);
  for (let i = 0; i < records.length; i++) {
    const body: Uint8Array = records[i].body;
    if (body.length > AI_RECORD_MAX_BYTES) {
      throw new Error('RECORD_TOO_LARGE');
    }
    w.u16(body.length);
    w.u8(records[i].kindFlags & 0xff);
    w.u8(0);
    w.raw(body);
  }
  const crc: number = crc32(w.toUint8Array());
  w.u32(crc);
  return w.toUint8Array();
}

/**
 * 解码并校验桶文件：魔数、格式版本、长度、record 边界、尾部 CRC。
 * 任何不合格都返回 ok=false（error 为稳定错误码），不抛异常、不越界读。
 */
export function decodeBucket(bytes: Uint8Array): DecodedBucket {
  const out: DecodedBucket = new DecodedBucket();
  if (bytes === null || bytes === undefined || bytes.length < BUCKET_HEADER_BYTES + BUCKET_TRAILER_BYTES) {
    out.ok = false;
    out.error = 'TOO_SHORT';
    return out;
  }
  if (bytes[0] !== 0x41 || bytes[1] !== 0x49 || bytes[2] !== 0x53 || bytes[3] !== 0x31) {
    out.ok = false;
    out.error = 'MAGIC';
    return out;
  }
  const bodyEnd: number = bytes.length - BUCKET_TRAILER_BYTES;
  const r: ByteReader = new ByteReader(bytes, 4);
  try {
    const version: number = r.u16();
    if (version !== AI_SUMMARY_FORMAT_VERSION) {
      out.ok = false;
      out.error = 'FORMAT';
      return out;
    }
    const kind: number = r.u8();
    const bucket: number = r.u8();
    const recordCount: number = r.u32();
    const generation: number = r.u32();
    if (kind !== KIND_META && kind !== KIND_DOCS && kind !== KIND_POSTINGS) {
      out.ok = false;
      out.error = 'MALFORMED';
      return out;
    }
    // 每条记录至少 4 字节头；用剩余空间做上界检查，防止恶意 recordCount 造成大循环
    if (recordCount > (bodyEnd - BUCKET_HEADER_BYTES) / 4) {
      out.ok = false;
      out.error = 'MALFORMED';
      return out;
    }
    const records: BucketRecord[] = [];
    for (let i = 0; i < recordCount; i++) {
      if (r.position() + 4 > bodyEnd) {
        out.ok = false;
        out.error = 'MALFORMED';
        return out;
      }
      const bodyLen: number = r.u16();
      const kindFlags: number = r.u8();
      r.u8();
      if (bodyLen > AI_RECORD_MAX_BYTES || r.position() + bodyLen > bodyEnd) {
        out.ok = false;
        out.error = bodyLen > AI_RECORD_MAX_BYTES ? 'RECORD_TOO_LARGE' : 'MALFORMED';
        return out;
      }
      const rec: BucketRecord = new BucketRecord();
      rec.kindFlags = kindFlags;
      rec.body = r.raw(bodyLen);
      records.push(rec);
    }
    if (r.position() !== bodyEnd) {
      out.ok = false;
      out.error = 'MALFORMED';
      return out;
    }
    const storedCrc: number = r.u32();
    const actualCrc: number = crc32(bytes, 0, bodyEnd);
    if (storedCrc !== actualCrc) {
      out.ok = false;
      out.error = 'CRC';
      return out;
    }
    out.kind = kind;
    out.bucket = bucket;
    out.generation = generation;
    out.records = records;
  } catch (err) {
    out.ok = false;
    out.error = 'MALFORMED';
  }
  return out;
}
