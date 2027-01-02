/**
 * SHA-256（纯 TS，无 Kit 依赖，Node 可测）
 * ------------------------------------------------------------------
 * 用途：
 * - 模型下载 / 本地导入的整包与包内文件完整性校验（设计方案 §2.6.2 / §2.6.4）；
 * - 大文件（约 1 GB）不整读进内存：调用方按块 update，最后一次 digestHex；
 * - 与注册表登记的 sha256 小写十六进制比对。
 */
import { utf8Encode } from './AiSummaryCodec';

const K256: number[] = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2
];

function rotr(x: number, n: number): number {
  return ((x >>> n) | (x << (32 - n))) >>> 0;
}

function hexByte(b: number): string {
  const s: string = (b & 0xff).toString(16);
  return s.length === 1 ? '0' + s : s;
}

/** 32 字节摘要转 64 位小写十六进制 */
export function sha256ToHex(digest: Uint8Array): string {
  let out: string = '';
  for (let i = 0; i < digest.length; i++) {
    out += hexByte(digest[i]);
  }
  return out;
}

/** 增量 SHA-256：大文件按块 update，避免整文件驻留内存 */
export class Sha256Stream {
  private h: number[];
  private buffer: Uint8Array;
  private bufferLen: number = 0;
  private totalLen: number = 0;

  constructor() {
    this.h = [
      0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a,
      0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19
    ];
    this.buffer = new Uint8Array(64);
  }

  update(data: Uint8Array): void {
    let i: number = 0;
    const n: number = data.length;
    this.totalLen += n;
    if (this.bufferLen > 0) {
      const take: number = Math.min(64 - this.bufferLen, n);
      for (let k = 0; k < take; k++) {
        this.buffer[this.bufferLen + k] = data[k];
      }
      this.bufferLen += take;
      i += take;
      if (this.bufferLen === 64) {
        this.processBlock(this.buffer, 0);
        this.bufferLen = 0;
      }
    }
    while (i + 64 <= n) {
      this.processBlock(data, i);
      i += 64;
    }
    while (i < n) {
      this.buffer[this.bufferLen] = data[i];
      this.bufferLen += 1;
      i += 1;
    }
  }

  /** 结束并返回 64 位小写十六进制（调用后本实例不可再用） */
  digestHex(): string {
    const totalBytes: number = this.totalLen;
    // 填充：0x80 + 0x00... + 64 位大端位长
    const padLen: number = ((this.bufferLen < 56) ? 56 : 120) - this.bufferLen;
    const pad: Uint8Array = new Uint8Array(padLen + 8);
    pad[0] = 0x80;
    const bitHigh: number = Math.floor(totalBytes / 536870912); // totalBytes * 8 / 2^32
    const bitLow: number = (totalBytes * 8) >>> 0;
    pad[padLen] = (bitHigh >>> 24) & 0xff;
    pad[padLen + 1] = (bitHigh >>> 16) & 0xff;
    pad[padLen + 2] = (bitHigh >>> 8) & 0xff;
    pad[padLen + 3] = bitHigh & 0xff;
    pad[padLen + 4] = (bitLow >>> 24) & 0xff;
    pad[padLen + 5] = (bitLow >>> 16) & 0xff;
    pad[padLen + 6] = (bitLow >>> 8) & 0xff;
    pad[padLen + 7] = bitLow & 0xff;
    // 直接送入块处理，不再累加 totalLen
    let pos: number = 0;
    if (this.bufferLen > 0) {
      const need: number = 64 - this.bufferLen;
      for (let k = 0; k < need; k++) {
        this.buffer[this.bufferLen + k] = pad[k];
      }
      this.processBlock(this.buffer, 0);
      this.bufferLen = 0;
      pos = need;
    }
    while (pos + 64 <= pad.length) {
      this.processBlock(pad, pos);
      pos += 64;
    }
    const out: Uint8Array = new Uint8Array(32);
    for (let i = 0; i < 8; i++) {
      const v: number = this.h[i];
      out[i * 4] = (v >>> 24) & 0xff;
      out[i * 4 + 1] = (v >>> 16) & 0xff;
      out[i * 4 + 2] = (v >>> 8) & 0xff;
      out[i * 4 + 3] = v & 0xff;
    }
    return sha256ToHex(out);
  }

  private processBlock(block: Uint8Array, off: number): void {
    const w: number[] = [];
    for (let i = 0; i < 16; i++) {
      w.push(((block[off + i * 4] << 24) | (block[off + i * 4 + 1] << 16) |
        (block[off + i * 4 + 2] << 8) | block[off + i * 4 + 3]) >>> 0);
    }
    for (let i = 16; i < 64; i++) {
      const s0: number = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ (w[i - 15] >>> 3);
      const s1: number = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ (w[i - 2] >>> 10);
      w.push((w[i - 16] + s0 + w[i - 7] + s1) >>> 0);
    }
    let a: number = this.h[0];
    let b: number = this.h[1];
    let c: number = this.h[2];
    let d: number = this.h[3];
    let e: number = this.h[4];
    let f: number = this.h[5];
    let g: number = this.h[6];
    let hh: number = this.h[7];
    for (let i = 0; i < 64; i++) {
      const S1: number = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      const ch: number = (e & f) ^ ((~e) & g);
      const temp1: number = (hh + S1 + ch + K256[i] + w[i]) >>> 0;
      const S0: number = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      const maj: number = (a & b) ^ (a & c) ^ (b & c);
      const temp2: number = (S0 + maj) >>> 0;
      hh = g;
      g = f;
      f = e;
      e = (d + temp1) >>> 0;
      d = c;
      c = b;
      b = a;
      a = (temp1 + temp2) >>> 0;
    }
    this.h[0] = (this.h[0] + a) >>> 0;
    this.h[1] = (this.h[1] + b) >>> 0;
    this.h[2] = (this.h[2] + c) >>> 0;
    this.h[3] = (this.h[3] + d) >>> 0;
    this.h[4] = (this.h[4] + e) >>> 0;
    this.h[5] = (this.h[5] + f) >>> 0;
    this.h[6] = (this.h[6] + g) >>> 0;
    this.h[7] = (this.h[7] + hh) >>> 0;
  }
}

/** 一次性计算字节数组的 SHA-256（64 位小写十六进制） */
export function sha256Hex(data: Uint8Array): string {
  const stream: Sha256Stream = new Sha256Stream();
  stream.update(data);
  return stream.digestHex();
}

/** 一次性计算 UTF-8 文本的 SHA-256（64 位小写十六进制） */
export function sha256TextHex(text: string): string {
  return sha256Hex(utf8Encode(text));
}

/** 校验 64 位小写十六进制 SHA-256 字符串格式 */
export function isSha256Hex(s: string): boolean {
  if (s.length !== 64) {
    return false;
  }
  for (let i = 0; i < 64; i++) {
    const c: number = s.charCodeAt(i);
    const isDigit: boolean = c >= 48 && c <= 57;
    const isLower: boolean = c >= 97 && c <= 102;
    if (!isDigit && !isLower) {
      return false;
    }
  }
  return true;
}
