/**
 * AI 摘要：桶内记录编解码（设计方案 §5.3 / §5.4）
 * ------------------------------------------------------------------
 * - 桶定位：meta / docs 桶 = fnv1a32(path) % bucketCount；postings 桶 = fnv1a32(token) % bucketCount；
 * - meta 记录：条目元信息 + 路径；docs 记录：摘要正文 + 证据；postings 记录：token + 升序 posting 列表；
 * - posting 条目带 metaBucket（1 字节），用于查询 TopK 后定位 meta/docs 桶。
 */
import { BackendId } from './AiBackendModels';
import { AiSummaryDoc, AiSummaryGenerator, AiSummaryStatus, EvidenceItem, SummaryContent } from './AiSummaryModels';
import {
  fnv1a32,
  utf8Encode,
  ByteReader,
  ByteWriter
} from './AiSummaryCodec';
import { AI_BUCKET_COUNT, AI_EVIDENCE_MAX_COUNT, AI_RECORD_MAX_BYTES } from './AiSummaryLimits';
import { FieldTf } from './AiSummaryScorer';

export const FLAG_STALE: number = 1;
export const FLAG_EXTRACTIVE: number = 2;
export const FLAG_TRUNCATED: number = 4;
export const FLAG_HAS_EVIDENCE: number = 8;
export const FLAG_BACKEND_CPU: number = 16;

export function bucketOfPath(path: string, bucketCount: number = AI_BUCKET_COUNT): number {
  return fnv1a32(path) % bucketCount;
}

export function bucketOfToken(token: string, bucketCount: number = AI_BUCKET_COUNT): number {
  return fnv1a32(token) % bucketCount;
}

/** meta 桶内记录（同时用于 WAL UPSERT 载荷） */
export class MetaRecord {
  docId: number = 0;
  path: string = '';
  pathHash: number = 0;
  rootId: string = '';
  size: number = 0;
  mtimeMs: number = 0;
  status: number = AiSummaryStatus.OK;
  flags: number = 0;
  artifactIdIdx: number = 0;
  promptVersion: number = 0;
  policyVersion: number = 0;
  extractorVersion: number = 0;
  /** 生成该摘要时的模型键（指纹的一部分；重启 / WAL 重放后必须保留，否则会被误判 stale） */
  modelKey: string = '';
  fingerprint: string = '';
  updatedAt: number = 0;
  errorCode: number = 0;
  attempts: number = 0;
  latencyMs: number = 0;
  tokensIn: number = 0;
  tokensOut: number = 0;
}

export class DocRecord {
  docId: number = 0;
  summary: SummaryContent = new SummaryContent();
  evidence: EvidenceItem[] = [];
}

export class PostingEntry {
  docId: number = 0;
  /** meta / docs 所在桶（= bucketOfPath(path)） */
  bucket: number = 0;
  oneLine: number = 0;
  keywords: number = 0;
  bullets: number = 0;

  tf(): FieldTf {
    return new FieldTf(this.oneLine, this.keywords, this.bullets);
  }
}

export class PostingsRecord {
  token: string = '';
  entries: PostingEntry[] = [];
}

/** 由文档计算 meta flags */
export function flagsOfDoc(doc: AiSummaryDoc): number {
  let flags: number = 0;
  if (doc.stale) {
    flags |= FLAG_STALE;
  }
  if (doc.generator === AiSummaryGenerator.EXTRACTIVE) {
    flags |= FLAG_EXTRACTIVE;
  }
  if (doc.truncated) {
    flags |= FLAG_TRUNCATED;
  }
  if (doc.evidence.length > 0) {
    flags |= FLAG_HAS_EVIDENCE;
  }
  if (doc.backend === BackendId.CPU) {
    flags |= FLAG_BACKEND_CPU;
  }
  return flags;
}

export function metaRecordFromDoc(doc: AiSummaryDoc, artifactIdIdx: number = 0): MetaRecord {
  const m: MetaRecord = new MetaRecord();
  m.docId = doc.docId;
  m.path = doc.path;
  m.pathHash = fnv1a32(doc.path);
  m.rootId = doc.rootId;
  m.size = doc.size;
  m.mtimeMs = doc.mtimeMs;
  m.status = doc.status;
  m.flags = flagsOfDoc(doc);
  m.artifactIdIdx = artifactIdIdx;
  m.promptVersion = doc.promptVersion;
  m.policyVersion = doc.policyVersion;
  m.extractorVersion = doc.extractorVersion;
  m.modelKey = doc.modelKey;
  m.fingerprint = doc.fingerprint;
  m.updatedAt = doc.updatedAt;
  m.errorCode = doc.errorCode;
  m.attempts = doc.attempts;
  m.latencyMs = doc.latencyMs;
  m.tokensIn = doc.tokensIn;
  m.tokensOut = doc.tokensOut;
  return m;
}

/** 用 meta 记录回填文档的标量字段（不动 summary / evidence） */
export function applyMetaToDoc(meta: MetaRecord, doc: AiSummaryDoc): void {
  doc.docId = meta.docId;
  doc.path = meta.path;
  doc.rootId = meta.rootId;
  doc.size = meta.size;
  doc.mtimeMs = meta.mtimeMs;
  doc.status = meta.status as AiSummaryStatus;
  doc.stale = (meta.flags & FLAG_STALE) !== 0;
  doc.generator = (meta.flags & FLAG_EXTRACTIVE) !== 0 ? AiSummaryGenerator.EXTRACTIVE : AiSummaryGenerator.MODEL;
  doc.truncated = (meta.flags & FLAG_TRUNCATED) !== 0;
  doc.backend = (meta.flags & FLAG_BACKEND_CPU) !== 0 ? BackendId.CPU : BackendId.NPU;
  doc.promptVersion = meta.promptVersion;
  doc.policyVersion = meta.policyVersion;
  doc.extractorVersion = meta.extractorVersion;
  doc.modelKey = meta.modelKey;
  doc.fingerprint = meta.fingerprint;
  doc.updatedAt = meta.updatedAt;
  doc.errorCode = meta.errorCode;
  doc.attempts = meta.attempts;
  doc.latencyMs = meta.latencyMs;
  doc.tokensIn = meta.tokensIn;
  doc.tokensOut = meta.tokensOut;
}

export function docFromRecords(meta: MetaRecord, rec: DocRecord | null): AiSummaryDoc {
  const doc: AiSummaryDoc = new AiSummaryDoc();
  applyMetaToDoc(meta, doc);
  if (rec !== null) {
    doc.summary = rec.summary.clone();
    doc.evidence = rec.evidence.slice();
  }
  return doc;
}

// ---------- meta 记录 ----------

export function encodeMetaRecord(meta: MetaRecord): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  writeMetaRecordBody(w, meta);
  return w.toUint8Array();
}

export function writeMetaRecordBody(w: ByteWriter, meta: MetaRecord): void {
  w.varint(meta.docId);
  w.u32(fnv1a32(meta.path));
  w.str(meta.rootId);
  w.str(meta.path);
  w.varint(meta.size);
  w.varint(meta.mtimeMs);
  w.u8(meta.status);
  w.u8(meta.flags);
  w.u8(meta.artifactIdIdx);
  w.u8(meta.promptVersion);
  w.u8(meta.policyVersion);
  w.u8(meta.extractorVersion);
  w.str(meta.modelKey);
  w.str(meta.fingerprint);
  w.varint(meta.updatedAt);
  w.u8(meta.errorCode);
  w.u8(meta.attempts);
  w.varint(meta.latencyMs);
  w.varint(meta.tokensIn);
  w.varint(meta.tokensOut);
}

export function readMetaRecordBody(r: ByteReader): MetaRecord {
  const m: MetaRecord = new MetaRecord();
  m.docId = r.varint();
  const pathHash: number = r.u32();
  m.rootId = r.str();
  m.path = r.str();
  m.pathHash = fnv1a32(m.path);
  if (m.pathHash !== pathHash) {
    throw new Error('PATH_HASH_MISMATCH');
  }
  m.size = r.varint();
  m.mtimeMs = r.varint();
  m.status = r.u8();
  m.flags = r.u8();
  m.artifactIdIdx = r.u8();
  m.promptVersion = r.u8();
  m.policyVersion = r.u8();
  m.extractorVersion = r.u8();
  m.modelKey = r.str();
  m.fingerprint = r.str();
  m.updatedAt = r.varint();
  m.errorCode = r.u8();
  m.attempts = r.u8();
  m.latencyMs = r.varint();
  m.tokensIn = r.varint();
  m.tokensOut = r.varint();
  return m;
}

export function decodeMetaRecord(body: Uint8Array): MetaRecord {
  const r: ByteReader = new ByteReader(body);
  const m: MetaRecord = readMetaRecordBody(r);
  if (!r.eof()) {
    throw new Error('META_TRAILING_BYTES');
  }
  return m;
}

// ---------- docs 记录 ----------

export function encodeDocRecord(docId: number, summary: SummaryContent, evidence: EvidenceItem[]): Uint8Array {
  const w: ByteWriter = new ByteWriter();
  writeDocRecordBody(w, docId, summary, evidence);
  return w.toUint8Array();
}

export function writeDocRecordBody(w: ByteWriter, docId: number, summary: SummaryContent, evidence: EvidenceItem[]): void {
  w.varint(docId);
  w.str(summary.oneLine);
  w.varint(summary.bullets.length);
  for (let i = 0; i < summary.bullets.length; i++) {
    w.str(summary.bullets[i]);
  }
  w.varint(summary.keywords.length);
  for (let i = 0; i < summary.keywords.length; i++) {
    w.str(summary.keywords[i]);
  }
  w.str(summary.lang);
  const ev: EvidenceItem[] = evidence.slice(0, AI_EVIDENCE_MAX_COUNT);
  w.varint(ev.length);
  for (let i = 0; i < ev.length; i++) {
    w.str(ev[i].quote);
    w.varint(ev[i].chunkIndex);
    w.varint(ev[i].start);
    w.varint(ev[i].end);
  }
}

export function readDocRecordBody(r: ByteReader): DocRecord {
  const rec: DocRecord = new DocRecord();
  rec.docId = r.varint();
  const summary: SummaryContent = new SummaryContent();
  summary.oneLine = r.str();
  const bulletCount: number = r.varint();
  if (bulletCount > 64) {
    throw new Error('DOC_BULLETS_INVALID');
  }
  for (let i = 0; i < bulletCount; i++) {
    summary.bullets.push(r.str());
  }
  const keywordCount: number = r.varint();
  if (keywordCount > 64) {
    throw new Error('DOC_KEYWORDS_INVALID');
  }
  for (let i = 0; i < keywordCount; i++) {
    summary.keywords.push(r.str());
  }
  summary.lang = r.str();
  const evCount: number = r.varint();
  if (evCount > AI_EVIDENCE_MAX_COUNT + 8) {
    throw new Error('DOC_EVIDENCE_INVALID');
  }
  const evidence: EvidenceItem[] = [];
  for (let i = 0; i < evCount; i++) {
    const item: EvidenceItem = new EvidenceItem();
    item.quote = r.str();
    item.chunkIndex = r.varint();
    item.start = r.varint();
    item.end = r.varint();
    evidence.push(item);
  }
  rec.summary = summary;
  rec.evidence = evidence;
  return rec;
}

export function decodeDocRecord(body: Uint8Array): DocRecord {
  const r: ByteReader = new ByteReader(body);
  const rec: DocRecord = readDocRecordBody(r);
  if (!r.eof()) {
    throw new Error('DOC_TRAILING_BYTES');
  }
  return rec;
}

// ---------- postings 记录 ----------

/** 编码一条倒排记录：token + 按 docId 升序的 entries（delta varint + bucket u8 + 3 个词频字节） */
export function encodePostingsRecord(token: string, entries: PostingEntry[]): Uint8Array {
  const sorted: PostingEntry[] = entries.slice().sort((a: PostingEntry, b: PostingEntry) => a.docId - b.docId);
  const w: ByteWriter = new ByteWriter();
  w.str(token);
  w.varint(sorted.length);
  let prev: number = 0;
  for (let i = 0; i < sorted.length; i++) {
    const e: PostingEntry = sorted[i];
    if (e.docId < prev) {
      throw new Error('POSTING_ORDER_INVALID');
    }
    w.varint(e.docId - prev);
    prev = e.docId;
    w.u8(e.bucket & 0xff);
    w.u8(capTf(e.oneLine));
    w.u8(capTf(e.keywords));
    w.u8(capTf(e.bullets));
  }
  return w.toUint8Array();
}

function varintSize(value: number): number {
  let v: number = value < 0 ? 0 : Math.floor(value);
  let n: number = 1;
  while (v >= 128) {
    v = Math.floor(v / 128);
    n += 1;
  }
  return n;
}

/**
 * 把一条倒排列表（按 docId 升序）编码为一条或多条记录体，每条 ≤ AI_RECORD_MAX_BYTES。
 * 单个 token 的 posting 列表在高 docFreq（公共词）下会超过单条记录 8 KiB 上限：
 * 按 docId 顺序切片成多段同 token 记录，读取方按出现顺序拼接（见 mergePostingsRecord）。
 */
export function encodePostingsRecords(token: string, entries: PostingEntry[],
  maxBodyBytes: number = AI_RECORD_MAX_BYTES): Uint8Array[] {
  const sorted: PostingEntry[] = entries.slice().sort((a: PostingEntry, b: PostingEntry) => a.docId - b.docId);
  const out: Uint8Array[] = [];
  if (sorted.length === 0) {
    out.push(encodePostingsRecord(token, sorted));
    return out;
  }
  // 头部保留：token 长度前缀 + 字节 + count varint + 余量
  const reserve: number = utf8Encode(token).length + 16;
  const budget: number = maxBodyBytes > reserve + 8 ? maxBodyBytes - reserve : 8;
  let cur: PostingEntry[] = [];
  let curBytes: number = 0;
  let prev: number = 0;
  for (let i = 0; i < sorted.length; i++) {
    const e: PostingEntry = sorted[i];
    let delta: number = e.docId >= prev ? e.docId - prev : 0;
    let eb: number = varintSize(delta) + 4;
    if (cur.length > 0 && curBytes + eb > budget) {
      out.push(encodePostingsRecord(token, cur));
      cur = [];
      curBytes = 0;
      prev = 0;
      delta = e.docId >= 0 ? e.docId : 0;
      eb = varintSize(delta) + 4;
    }
    cur.push(e);
    curBytes += eb;
    prev = e.docId;
  }
  if (cur.length > 0) {
    out.push(encodePostingsRecord(token, cur));
  }
  return out;
}

/** 把同一 token 的下一段倒排记录并入已有记录（段按写入顺序到达，各段内部按 docId 升序） */
export function mergePostingsRecord(target: PostingsRecord, part: PostingsRecord): void {
  for (let i = 0; i < part.entries.length; i++) {
    target.entries.push(part.entries[i]);
  }
}

function capTf(v: number): number {
  if (!Number.isFinite(v) || v <= 0) {
    return 0;
  }
  return v > 255 ? 255 : Math.floor(v);
}

export function decodePostingsRecord(body: Uint8Array): PostingsRecord {
  const r: ByteReader = new ByteReader(body);
  const out: PostingsRecord = new PostingsRecord();
  out.token = r.str();
  const count: number = r.varint();
  // 每条 entry 至少 4 字节（delta + bucket + 3 tf）→ 上界防越界循环
  if (count > r.remaining() / 4 + 1) {
    throw new Error('POSTINGS_COUNT_INVALID');
  }
  let docId: number = 0;
  for (let i = 0; i < count; i++) {
    const delta: number = r.varint();
    docId += delta;
    const e: PostingEntry = new PostingEntry();
    e.docId = docId;
    e.bucket = r.u8();
    e.oneLine = r.u8();
    e.keywords = r.u8();
    e.bullets = r.u8();
    out.entries.push(e);
  }
  if (!r.eof()) {
    throw new Error('POSTINGS_TRAILING_BYTES');
  }
  return out;
}

/** 由文档构建 FieldTf 到 PostingEntry 的转换（存储层建倒排用） */
export function postingEntryOf(docId: number, bucket: number, tf: FieldTf): PostingEntry {
  const e: PostingEntry = new PostingEntry();
  e.docId = docId;
  e.bucket = bucket;
  e.oneLine = capTf(tf.oneLine);
  e.keywords = capTf(tf.keywords);
  e.bullets = capTf(tf.bullets);
  return e;
}
