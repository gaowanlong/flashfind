/**
 * AI 摘要：WAL（预写日志）编解码与崩溃尾部判定（设计方案 §5.5）
 * ------------------------------------------------------------------
 * 记录格式：[payloadLen u16 LE][payloadCrc32 u32 LE][payload]
 * payload  ：seq varint、kind u8、按 kind 的字段。
 * 解码：顺序读取，遇到半条 / CRC 不符 / 解析失败即视为尾部截断，返回已确认前缀与 truncatedTail=true。
 * 重放幂等由存储层语义保证（UPSERT 覆盖、DELETE 幂等、RENAME 校验旧路径），本模块只负责编解码。
 */
import { ByteReader, ByteWriter, crc32 } from './AiSummaryCodec';
import {
  DocRecord,
  MetaRecord,
  readDocRecordBody,
  readMetaRecordBody,
  writeDocRecordBody,
  writeMetaRecordBody
} from './AiSummaryBuckets';
import { AI_WAL_RECORD_MAX_BYTES } from './AiSummaryLimits';

export const WAL_UPSERT_DOC: number = 1;
export const WAL_DELETE_DOC: number = 2;
export const WAL_RENAME: number = 3;
export const WAL_MARK_STALE: number = 4;
export const WAL_MARK_FAILED: number = 5;

export class WalOp {
  seq: number = 0;
  kind: number = 0;
  /** UPSERT_DOC 时有效 */
  metaRec: MetaRecord | null = null;
  docRec: DocRecord | null = null;
  /** DELETE_DOC / MARK_STALE / MARK_FAILED 的目标路径；RENAME 时为旧路径 */
  path: string = '';
  /** RENAME 的新路径 */
  newPath: string = '';
  docId: number = 0;
  promptVersion: number = 0;
  policyVersion: number = 0;
  extractorVersion: number = 0;
  modelKey: string = '';
  errorCode: number = 0;
  attempts: number = 0;
  updatedAt: number = 0;
}

export function walKindName(kind: number): string {
  switch (kind) {
    case WAL_UPSERT_DOC:
      return 'UPSERT_DOC';
    case WAL_DELETE_DOC:
      return 'DELETE_DOC';
    case WAL_RENAME:
      return 'RENAME';
    case WAL_MARK_STALE:
      return 'MARK_STALE';
    case WAL_MARK_FAILED:
      return 'MARK_FAILED';
    default:
      return 'UNKNOWN';
  }
}

/** 编码单条 WAL 记录（含 6 字节外层头）；载荷超过上限抛 WAL_RECORD_TOO_LARGE */
export function encodeWalRecord(op: WalOp): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  w.varint(op.seq);
  w.u8(op.kind);
  if (op.kind === WAL_UPSERT_DOC) {
    if (op.metaRec === null || op.docRec === null) {
      throw new Error('WAL_UPSERT_INCOMPLETE');
    }
    const meta: MetaRecord = op.metaRec;
    const docRec: DocRecord = op.docRec;
    const mw: ByteWriter = new ByteWriter();
    writeMetaRecordBody(mw, meta);
    w.bytesWithLength(mw.toUint8Array());
    const dw: ByteWriter = new ByteWriter();
    writeDocRecordBody(dw, docRec.docId, docRec.summary, docRec.evidence);
    w.bytesWithLength(dw.toUint8Array());
  } else if (op.kind === WAL_DELETE_DOC) {
    w.str(op.path);
  } else if (op.kind === WAL_RENAME) {
    w.varint(op.docId);
    w.str(op.path);
    w.str(op.newPath);
  } else if (op.kind === WAL_MARK_STALE) {
    w.str(op.path);
    w.u8(op.promptVersion);
    w.u8(op.policyVersion);
    w.u8(op.extractorVersion);
    w.str(op.modelKey);
  } else if (op.kind === WAL_MARK_FAILED) {
    w.str(op.path);
    w.u8(op.errorCode);
    w.u8(op.attempts);
    w.varint(op.updatedAt);
  } else {
    throw new Error('WAL_KIND_INVALID');
  }
  const payload: Uint8Array = w.toUint8Array();
  if (payload.length + 6 > AI_WAL_RECORD_MAX_BYTES) {
    throw new Error('WAL_RECORD_TOO_LARGE');
  }
  const out: ByteWriter = new ByteWriter();
  out.u16(payload.length);
  out.u32(crc32(payload));
  out.raw(payload);
  return out.toUint8Array();
}

function decodePayload(payload: Uint8Array): WalOp {
  const r: ByteReader = new ByteReader(payload);
  const op: WalOp = new WalOp();
  op.seq = r.varint();
  op.kind = r.u8();
  if (op.kind === WAL_UPSERT_DOC) {
    const metaBytes: Uint8Array = r.bytesWithLength();
    const mr: ByteReader = new ByteReader(metaBytes);
    op.metaRec = readMetaRecordBody(mr);
    if (!mr.eof()) {
      throw new Error('WAL_META_TRAILING');
    }
    const docBytes: Uint8Array = r.bytesWithLength();
    const dr: ByteReader = new ByteReader(docBytes);
    op.docRec = readDocRecordBody(dr);
    if (!dr.eof()) {
      throw new Error('WAL_DOC_TRAILING');
    }
  } else if (op.kind === WAL_DELETE_DOC) {
    op.path = r.str();
  } else if (op.kind === WAL_RENAME) {
    op.docId = r.varint();
    op.path = r.str();
    op.newPath = r.str();
  } else if (op.kind === WAL_MARK_STALE) {
    op.path = r.str();
    op.promptVersion = r.u8();
    op.policyVersion = r.u8();
    op.extractorVersion = r.u8();
    op.modelKey = r.str();
  } else if (op.kind === WAL_MARK_FAILED) {
    op.path = r.str();
    op.errorCode = r.u8();
    op.attempts = r.u8();
    op.updatedAt = r.varint();
  } else {
    throw new Error('WAL_KIND_INVALID');
  }
  if (!r.eof()) {
    throw new Error('WAL_TRAILING');
  }
  return op;
}

export class WalDecodeResult {
  ops: WalOp[] = [];
  /** 有效前缀字节数（= 下一条追加位置） */
  validBytes: number = 0;
  /** 尾部存在半条 / 损坏记录（已丢弃） */
  truncatedTail: boolean = false;
  error: string = '';
}

/** 解码整个 WAL 文件：只返回可确认的前缀；尾部异常不抛错，由调用方截断 */
export function decodeWal(bytes: Uint8Array): WalDecodeResult {
  const out: WalDecodeResult = new WalDecodeResult();
  if (bytes === null || bytes === undefined || bytes.length === 0) {
    return out;
  }
  let pos: number = 0;
  while (pos < bytes.length) {
    if (pos + 6 > bytes.length) {
      out.truncatedTail = true;
      break;
    }
    const len: number = bytes[pos] | (bytes[pos + 1] << 8);
    const crcStored: number = (bytes[pos + 2] | (bytes[pos + 3] << 8) | (bytes[pos + 4] << 16) |
      (bytes[pos + 5] << 24)) >>> 0;
    if (len === 0 || pos + 6 + len > bytes.length) {
      out.truncatedTail = true;
      break;
    }
    const payload: Uint8Array = bytes.slice(pos + 6, pos + 6 + len);
    if (crc32(payload) !== crcStored) {
      out.truncatedTail = true;
      out.error = 'CRC';
      break;
    }
    try {
      const op: WalOp = decodePayload(payload);
      out.ops.push(op);
    } catch (err) {
      out.truncatedTail = true;
      out.error = 'MALFORMED';
      break;
    }
    pos += 6 + len;
    out.validBytes = pos;
  }
  return out;
}

/** 便捷：编码多条 WAL 记录（测试构造 WAL 文件） */
export function encodeWal(ops: WalOp[]): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  for (let i = 0; i < ops.length; i++) {
    w.raw(encodeWalRecord(ops[i]));
  }
  return w.toUint8Array();
}

/** 供单测构造 UPSERT op 的便捷函数 */
export function makeUpsertOp(seq: number, meta: MetaRecord, docRec: DocRecord): WalOp {
  const op: WalOp = new WalOp();
  op.seq = seq;
  op.kind = WAL_UPSERT_DOC;
  op.metaRec = meta;
  op.docRec = docRec;
  return op;
}

/** 供单测构造 MARK_STALE op 的便捷函数 */
export function makeMarkStaleOp(seq: number, path: string, modelKey: string, promptVersion: number,
  policyVersion: number, extractorVersion: number): WalOp {
  const op: WalOp = new WalOp();
  op.seq = seq;
  op.kind = WAL_MARK_STALE;
  op.path = path;
  op.modelKey = modelKey;
  op.promptVersion = promptVersion;
  op.policyVersion = policyVersion;
  op.extractorVersion = extractorVersion;
  return op;
}

/** 供单测构造 RENAME op 的便捷函数 */
export function makeRenameOp(seq: number, docId: number, oldPath: string, newPath: string): WalOp {
  const op: WalOp = new WalOp();
  op.seq = seq;
  op.kind = WAL_RENAME;
  op.docId = docId;
  op.path = oldPath;
  op.newPath = newPath;
  return op;
}

/** 供单测构造 DELETE op 的便捷函数 */
export function makeDeleteOp(seq: number, path: string): WalOp {
  const op: WalOp = new WalOp();
  op.seq = seq;
  op.kind = WAL_DELETE_DOC;
  op.path = path;
  return op;
}

/** 供单测构造 MARK_FAILED op 的便捷函数 */
export function makeMarkFailedOp(seq: number, path: string, errorCode: number, attempts: number,
  updatedAt: number): WalOp {
  const op: WalOp = new WalOp();
  op.seq = seq;
  op.kind = WAL_MARK_FAILED;
  op.path = path;
  op.errorCode = errorCode;
  op.attempts = attempts;
  op.updatedAt = updatedAt;
  return op;
}

/** 记录体大小（调试 / 断言用） */
export function walRecordSize(op: WalOp): number {
  return encodeWalRecord(op).length;
}
