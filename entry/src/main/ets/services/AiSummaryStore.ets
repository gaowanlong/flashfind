/**
 * AI 摘要：分片存储层（设计方案 §5 / §7）
 * ------------------------------------------------------------------
 * 目录（相对 AI 根目录，由 StoreIoPort 提供）：
 *   manifest.json      ≤2KB 提交点：版本 / 模型 / 计数 / WAL 状态
 *   meta.<b>.bin       元数据桶（path / size / mtime / flags / docId…）
 *   docs.<b>.bin       摘要正文桶（oneLine / bullets / keywords / evidence）
 *   postings.<b>.bin   倒排桶（N ≥ AI_POSTINGS_PERSIST_MIN 时落盘）
 *   wal.log            追加日志（单条 ≤2KB），compaction 后清空
 *   tmp/…              写入临时文件（原子 rename 用）
 * 两种运行模式：
 *   - 内存模式（默认，N < 阈值）：启动读入全部桶到内存并建倒排；WAL 直接重放到内存；
 *   - 懒读模式（postingsPersisted=true）：启动只读 manifest 与 WAL（重放到 overlay），
 *     查询按词读倒排桶、按命中读 meta/docs 桶；compaction 只重写受影响（dirty）桶。
 * 写入总是先追加 WAL，再更新内存；compaction 是唯一提交点（manifest 最后原子替换）。
 * 本模块不依赖任何 Kit，可在 Node 中注入内存 StoreIoPort 单测。
 */
import {
  KIND_DOCS,
  KIND_META,
  KIND_POSTINGS,
  BucketRecord,
  decodeBucket,
  encodeBucket,
  utf8Decode,
  utf8Encode
} from '../core/AiSummaryCodec';
import {
  AiEmptyReason,
  AiSummaryDoc,
  AiSummaryGenerator,
  AiSummaryHit,
  AiSummarySearchResult,
  AiSummaryStatus,
  EvidenceItem,
  SummaryContent
} from '../core/AiSummaryModels';
import {
  DocRecord,
  MetaRecord,
  PostingEntry,
  PostingsRecord,
  bucketOfPath,
  bucketOfToken,
  decodeDocRecord,
  decodeMetaRecord,
  decodePostingsRecord,
  docFromRecords,
  encodeDocRecord,
  encodeMetaRecord,
  encodePostingsRecords,
  flagsOfDoc,
  mergePostingsRecord,
  metaRecordFromDoc,
  postingEntryOf
} from '../core/AiSummaryBuckets';
import {
  AI_COMPACT_OPS,
  AI_COMPACT_WAL_BYTES,
  AI_MAX_DOCS,
  AI_POSTINGS_PERSIST_MIN,
  AI_RECORD_MAX_BYTES
} from '../core/AiSummaryLimits';
import {
  AiSummaryManifest,
  artifactAt,
  findOrAddArtifact,
  parseManifest,
  serializeManifest
} from '../core/AiSummarySchema';
import {
  WalOp,
  WalDecodeResult,
  WAL_DELETE_DOC,
  WAL_MARK_FAILED,
  WAL_MARK_STALE,
  WAL_RENAME,
  WAL_UPSERT_DOC,
  decodeWal,
  encodeWalRecord,
  makeDeleteOp,
  makeMarkStaleOp,
  makeRenameOp,
  makeUpsertOp
} from '../core/AiSummaryWal';
import { ArtifactMeta } from '../core/AiBackendModels';
import { StoreIoPort } from '../core/SummaryModelPort';
import { AiSummarySearchIndex, AiSummaryIndexHit } from '../core/AiSummarySearchIndex';
import {
  countSummaryTokens,
  scoreDoc,
  ScoreOutcome,
  FieldTf,
  RankableHit
} from '../core/AiSummaryScorer';
import { hasSearchableToken, queryTokens } from '../core/AiSummaryTokenizer';
import { logWarn } from '../common/Log';

const MANIFEST_FILE: string = 'manifest.json';
const WAL_FILE: string = 'wal.log';
const META_PREFIX: string = 'meta.';
const DOCS_PREFIX: string = 'docs.';
const POSTINGS_PREFIX: string = 'postings.';
const BIN_SUFFIX: string = '.bin';
const TMP_PREFIX: string = 'tmp/';

export class StoreLoadResult {
  ok: boolean = false;
  created: boolean = false;
  corrupted: boolean = false;
  error: string = '';
  replayedOps: number = 0;
  corruptedBuckets: number = 0;
  docs: number = 0;
}

class RankItem extends RankableHit {
  bucket: number = 0;
}

function mainName(bucket: number, prefix: string): string {
  return prefix + bucket.toString() + BIN_SUFFIX;
}

function parseBucketIndex(name: string, prefix: string): number {
  if (!name.startsWith(prefix) || !name.endsWith(BIN_SUFFIX)) {
    return -1;
  }
  const mid: string = name.substring(prefix.length, name.length - BIN_SUFFIX.length);
  if (mid.length === 0) {
    return -1;
  }
  const n: number = Number(mid);
  if (!Number.isInteger(n) || n < 0 || n >= 1024) {
    return -1;
  }
  return n;
}

function emptyDocRecord(): DocRecord {
  return new DocRecord();
}

export class AiSummaryStore {
  private io: StoreIoPort;
  private manifest: AiSummaryManifest = new AiSummaryManifest();
  /** 内存模式：全部文档在内存 + 倒排；懒读模式为 false */
  private memoryMode: boolean = true;
  private docs: Map<number, AiSummaryDoc> = new Map<number, AiSummaryDoc>();
  private pathToId: Map<string, number> = new Map<string, number>();
  private memIndex: AiSummarySearchIndex = new AiSummarySearchIndex();
  // 懒读模式的未合并变更（WAL 重放 / 运行时新增）
  private overlay: Map<number, AiSummaryDoc> = new Map<number, AiSummaryDoc>();
  private overlayDeleted: Set<number> = new Set<number>();
  private overlayIndex: AiSummarySearchIndex = new AiSummarySearchIndex();
  // 懒读模式桶缓存
  private metaCache: Map<number, Map<number, MetaRecord>> = new Map<number, Map<number, MetaRecord>>();
  private docCache: Map<number, Map<number, DocRecord>> = new Map<number, Map<number, DocRecord>>();
  private postCache: Map<number, Map<string, PostingsRecord>> = new Map<number, Map<string, PostingsRecord>>();
  private metaOverlay: Map<number, Map<number, MetaRecord | null>> = new Map<number, Map<number, MetaRecord | null>>();
  private docOverlay: Map<number, Map<number, DocRecord | null>> = new Map<number, Map<number, DocRecord | null>>();
  private dirtyMeta: Set<number> = new Set<number>();
  private dirtyPost: Set<number> = new Set<number>();
  private changedDocs: Set<number> = new Set<number>();

  constructor(io: StoreIoPort, dir: string = '') {
    this.io = io;
    void dir;
  }

  // ------------------------------------------------------------------
  // 读取 / 加载
  // ------------------------------------------------------------------

  getManifest(): AiSummaryManifest {
    return this.manifest;
  }

  isMemoryMode(): boolean {
    return this.memoryMode;
  }

  totalCount(): number {
    return this.manifest.counts.total;
  }

  private artifactIdOf(idx: number): string {
    const ref = artifactAt(this.manifest, idx);
    return ref === null ? '' : ref.id;
  }

  /** 把 doc 的 artifactId 登记到 manifest.artifacts（用于写 meta 的 artifactIdIdx） */
  private artifactIdxOf(doc: AiSummaryDoc): number {
    const meta: ArtifactMeta = new ArtifactMeta();
    meta.artifactId = doc.artifactId;
    meta.modelKey = doc.modelKey;
    meta.variant = doc.backend;
    meta.soc = '';
    return findOrAddArtifact(this.manifest, meta);
  }

  private async readManifest(): Promise<Uint8Array | null> {
    try {
      return await this.io.read(MANIFEST_FILE);
    } catch (err) {
      return null;
    }
  }

  private async writeManifest(): Promise<void> {
    const text: string = serializeManifest(this.manifest);
    await this.io.write(TMP_PREFIX + 'manifest.json', utf8Encode(text));
    await this.io.rename(TMP_PREFIX + 'manifest.json', MANIFEST_FILE);
  }

  /** 把损坏的 manifest / 桶文件改名隔离（失败忽略） */
  private async quarantine(name: string, nowMs: number): Promise<void> {
    try {
      await this.io.rename(name, 'corrupt-' + nowMs.toString() + '-' + name.replace('/', '_'));
    } catch (err) {
      void err;
    }
  }

  private async quarantineExistingData(nowMs: number): Promise<void> {
    let files: string[] = [];
    try {
      files = await this.io.list('');
    } catch (err) {
      return;
    }
    for (let i = 0; i < files.length; i++) {
      const n: string = files[i];
      if (parseBucketIndex(n, META_PREFIX) >= 0 || parseBucketIndex(n, DOCS_PREFIX) >= 0 ||
        parseBucketIndex(n, POSTINGS_PREFIX) >= 0 || n === WAL_FILE) {
        await this.quarantine(n, nowMs);
      }
    }
  }

  private resetState(): void {
    this.docs.clear();
    this.pathToId.clear();
    this.memIndex.clear();
    this.overlay.clear();
    this.overlayDeleted.clear();
    this.overlayIndex.clear();
    this.metaCache.clear();
    this.docCache.clear();
    this.postCache.clear();
    this.metaOverlay.clear();
    this.docOverlay.clear();
    this.dirtyMeta.clear();
    this.dirtyPost.clear();
    this.changedDocs.clear();
    this.memoryMode = true;
  }

  /**
   * 加载存储：读 manifest（≤2KB）→ 读 WAL 并重放。
   * 内存模式会把全部桶读入内存并重建倒排；懒读模式不读桶体。
   * manifest 缺失 → 新建；损坏 → 隔离后新建（corrupted=true），不抛异常。
   */
  async load(nowMs: number): Promise<StoreLoadResult> {
    const res: StoreLoadResult = new StoreLoadResult();
    this.resetState();
    const raw: Uint8Array | null = await this.readManifest();
    if (raw === null) {
      const files: string[] = await this.safeList();
      if (files.length > 0) {
        await this.quarantineExistingData(nowMs);
        res.corrupted = true;
      }
      this.manifest = new AiSummaryManifest();
      // 新建的库一律从内存模式起步（倒排未落盘）；manifest 作为唯一提交点立即落盘，
      // 这样「只写 WAL 未 compact 即退出」的数据在下次启动仍可重放恢复。
      this.manifest.counts.postingsPersisted = false;
      this.manifest.updatedAt = nowMs;
      try {
        await this.writeManifest();
      } catch (err) {
        res.error = 'MANIFEST_WRITE_FAILED';
      }
      res.created = true;
      res.ok = true;
      return res;
    }
    const parsed = parseManifest(utf8Decode(raw));
    if (!parsed.ok) {
      await this.quarantine(MANIFEST_FILE, nowMs);
      await this.quarantineExistingData(nowMs);
      this.manifest = new AiSummaryManifest();
      this.manifest.counts.postingsPersisted = false;
      this.manifest.updatedAt = nowMs;
      res.corrupted = true;
      res.ok = true;
      res.error = parsed.error;
      try {
        await this.writeManifest();
      } catch (err) {
        res.error = parsed.error.length > 0 ? parsed.error : 'MANIFEST_WRITE_FAILED';
      }
      return res;
    }
    this.manifest = parsed.manifest;
    this.memoryMode = !this.manifest.counts.postingsPersisted;

    let walBytes: number = 0;
    let walOps: WalOp[] = [];
    const walRaw: Uint8Array | null = await this.safeRead(WAL_FILE);
    if (walRaw !== null) {
      walBytes = walRaw.length;
      const decoded: WalDecodeResult = decodeWal(walRaw);
      walOps = decoded.ops;
    }

    if (this.memoryMode) {
      await this.loadAllBuckets(res, nowMs);
      this.recomputeCounts();
      for (let i = 0; i < walOps.length; i++) {
        this.applyOpMemory(walOps[i], nowMs);
      }
      res.replayedOps = walOps.length;
    } else {
      for (let i = 0; i < walOps.length; i++) {
        await this.applyOpLazy(walOps[i], nowMs);
      }
      res.replayedOps = walOps.length;
    }
    let maxSeq: number = this.manifest.lastSeq;
    for (let i = 0; i < walOps.length; i++) {
      if (walOps[i].seq > maxSeq) {
        maxSeq = walOps[i].seq;
      }
    }
    this.manifest.lastSeq = maxSeq;
    this.manifest.walBytes = walBytes;
    this.manifest.walOps = walBytes > 0 ? walOps.length : 0;
    res.docs = this.manifest.counts.total;
    res.ok = true;
    return res;
  }

  private async safeList(): Promise<string[]> {
    try {
      return await this.io.list('');
    } catch (err) {
      return [];
    }
  }

  private async safeRead(name: string): Promise<Uint8Array | null> {
    try {
      return await this.io.read(name);
    } catch (err) {
      return null;
    }
  }

  private async loadAllBuckets(res: StoreLoadResult, nowMs: number): Promise<void> {
    const files: string[] = await this.safeList();
    // 先读 docs 桶：docId → DocRecord
    const docRecs: Map<number, DocRecord> = new Map<number, DocRecord>();
    for (let i = 0; i < files.length; i++) {
      const name: string = files[i];
      const b: number = parseBucketIndex(name, DOCS_PREFIX);
      if (b < 0) {
        continue;
      }
      const bytes: Uint8Array | null = await this.safeRead(name);
      if (bytes === null) {
        continue;
      }
      const decoded = decodeBucket(bytes);
      if (!decoded.ok || decoded.kind !== KIND_DOCS) {
        res.corruptedBuckets += 1;
        await this.quarantine(name, nowMs);
        continue;
      }
      for (let j = 0; j < decoded.records.length; j++) {
        try {
          const rec: DocRecord = decodeDocRecord(decoded.records[j].body);
          docRecs.set(rec.docId, rec);
        } catch (err) {
          res.corruptedBuckets += 1;
        }
      }
    }
    for (let i = 0; i < files.length; i++) {
      const name: string = files[i];
      const b: number = parseBucketIndex(name, META_PREFIX);
      if (b < 0) {
        continue;
      }
      const bytes: Uint8Array | null = await this.safeRead(name);
      if (bytes === null) {
        continue;
      }
      const decoded = decodeBucket(bytes);
      if (!decoded.ok || decoded.kind !== KIND_META) {
        res.corruptedBuckets += 1;
        await this.quarantine(name, nowMs);
        continue;
      }
      for (let j = 0; j < decoded.records.length; j++) {
        try {
          const meta: MetaRecord = decodeMetaRecord(decoded.records[j].body);
          const gotRec: DocRecord | undefined = docRecs.get(meta.docId);
          const rec: DocRecord | null = gotRec === undefined ? null : gotRec;
          const doc: AiSummaryDoc = docFromRecords(meta, rec);
          doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
          this.putMemoryDoc(doc);
        } catch (err) {
          res.corruptedBuckets += 1;
        }
      }
    }
  }

  private putMemoryDoc(doc: AiSummaryDoc): void {
    const old: AiSummaryDoc | undefined = this.docs.get(doc.docId);
    if (old !== undefined) {
      this.memIndex.remove(old.docId);
      if (this.pathToId.get(old.path) === old.docId) {
        this.pathToId.delete(old.path);
      }
    }
    const staleByPath: number | undefined = this.pathToId.get(doc.path);
    if (staleByPath !== undefined && staleByPath !== doc.docId) {
      const prev: AiSummaryDoc | undefined = this.docs.get(staleByPath);
      if (prev !== undefined) {
        this.memIndex.remove(prev.docId);
        this.docs.delete(prev.docId);
      }
    }
    this.docs.set(doc.docId, doc);
    this.pathToId.set(doc.path, doc.docId);
    if (doc.status === AiSummaryStatus.OK) {
      this.memIndex.add(doc);
    }
  }

  private removeMemoryDoc(docId: number): void {
    const old: AiSummaryDoc | undefined = this.docs.get(docId);
    if (old === undefined) {
      return;
    }
    this.memIndex.remove(docId);
    this.docs.delete(docId);
    if (this.pathToId.get(old.path) === docId) {
      this.pathToId.delete(old.path);
    }
  }

  // ------------------------------------------------------------------
  // 计数维护（增量；启动时内存模式会重算）
  // ------------------------------------------------------------------

  private countAdd(doc: AiSummaryDoc, delta: number): void {
    const c = this.manifest.counts;
    c.total += delta;
    if (doc.status === AiSummaryStatus.OK) {
      c.ok += delta;
      if (doc.stale) {
        c.stale += delta;
      }
      if (doc.generator === AiSummaryGenerator.EXTRACTIVE) {
        c.extractive += delta;
      }
      if (doc.truncated) {
        c.truncated += delta;
      }
    } else if (doc.status === AiSummaryStatus.FAILED) {
      c.failed += delta;
    }
    if (c.total < 0) {
      c.total = 0;
    }
  }

  private recomputeCounts(): void {
    const c = this.manifest.counts;
    c.total = 0;
    c.ok = 0;
    c.failed = 0;
    c.stale = 0;
    c.extractive = 0;
    c.truncated = 0;
    this.docs.forEach((doc: AiSummaryDoc) => {
      this.countAdd(doc, 1);
    });
  }

  // ------------------------------------------------------------------
  // WAL 应用（内存模式 / 懒读模式）
  // ------------------------------------------------------------------

  private findMemoryByPath(path: string): AiSummaryDoc | null {
    const id: number | undefined = this.pathToId.get(path);
    if (id === undefined) {
      return null;
    }
    const d: AiSummaryDoc | undefined = this.docs.get(id);
    return d === undefined ? null : d;
  }

  private applyUpsertMemory(meta: MetaRecord | null, docRec: DocRecord | null): void {
    if (meta === null) {
      return;
    }
    const rec: DocRecord | null = docRec === null ? null : docRec;
    const doc: AiSummaryDoc = docFromRecords(meta, rec);
    doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
    const old: AiSummaryDoc | undefined = this.docs.get(doc.docId);
    if (old !== undefined) {
      this.countAdd(old, -1);
      this.removeMemoryDoc(old.docId);
    }
    const prev: AiSummaryDoc | null = this.findMemoryByPath(doc.path);
    if (prev !== null && prev.docId !== doc.docId) {
      this.countAdd(prev, -1);
      this.removeMemoryDoc(prev.docId);
    }
    this.putMemoryDoc(doc);
    this.countAdd(doc, 1);
    if (doc.docId >= this.manifest.nextDocId) {
      this.manifest.nextDocId = doc.docId + 1;
    }
  }

  private applyOpMemory(op: WalOp, nowMs: number): void {
    if (op.kind === WAL_UPSERT_DOC) {
      this.applyUpsertMemory(op.metaRec, op.docRec);
      return;
    }
    if (op.kind === WAL_DELETE_DOC) {
      const doc: AiSummaryDoc | null = this.findMemoryByPath(op.path);
      if (doc !== null) {
        this.countAdd(doc, -1);
        this.removeMemoryDoc(doc.docId);
      }
      return;
    }
    if (op.kind === WAL_RENAME) {
      const doc: AiSummaryDoc | undefined = this.docs.get(op.docId);
      if (doc === undefined || doc.path !== op.path) {
        return;
      }
      if (this.pathToId.get(doc.path) === doc.docId) {
        this.pathToId.delete(doc.path);
      }
      doc.path = op.newPath;
      this.pathToId.set(op.newPath, doc.docId);
      if (doc.status === AiSummaryStatus.OK) {
        this.memIndex.remove(doc.docId);
        this.memIndex.add(doc);
      }
      return;
    }
    if (op.kind === WAL_MARK_STALE) {
      const doc: AiSummaryDoc | null = this.findMemoryByPath(op.path);
      if (doc === null || doc.stale) {
        return;
      }
      doc.stale = true;
      doc.updatedAt = op.updatedAt > 0 ? op.updatedAt : nowMs;
      this.manifest.counts.stale += 1;
      return;
    }
    if (op.kind === WAL_MARK_FAILED) {
      const doc: AiSummaryDoc | null = this.findMemoryByPath(op.path);
      if (doc === null) {
        return;
      }
      if (doc.status === AiSummaryStatus.OK) {
        this.memIndex.remove(doc.docId);
        this.manifest.counts.ok -= 1;
        if (doc.stale) {
          this.manifest.counts.stale -= 1;
        }
        if (doc.generator === AiSummaryGenerator.EXTRACTIVE) {
          this.manifest.counts.extractive -= 1;
        }
        if (doc.truncated) {
          this.manifest.counts.truncated -= 1;
        }
      } else if (doc.status === AiSummaryStatus.FAILED) {
        this.manifest.counts.failed -= 1;
      }
      doc.status = AiSummaryStatus.FAILED;
      doc.errorCode = op.errorCode;
      doc.attempts = op.attempts;
      doc.updatedAt = op.updatedAt > 0 ? op.updatedAt : nowMs;
      this.manifest.counts.failed += 1;
    }
  }

  // ---------- 懒读模式桶缓存 ----------

  private async ensureMetaBucket(bucket: number): Promise<Map<number, MetaRecord>> {
    let m: Map<number, MetaRecord> | undefined = this.metaCache.get(bucket);
    if (m !== undefined) {
      return m;
    }
    m = new Map<number, MetaRecord>();
    const bytes: Uint8Array | null = await this.safeRead(mainName(bucket, META_PREFIX));
    if (bytes !== null) {
      const decoded = decodeBucket(bytes);
      if (decoded.ok && decoded.kind === KIND_META) {
        for (let i = 0; i < decoded.records.length; i++) {
          try {
            const rec: MetaRecord = decodeMetaRecord(decoded.records[i].body);
            m.set(rec.docId, rec);
          } catch (err) {
            void err;
          }
        }
      } else {
        logWarn('ai-store', 'META_BUCKET_CORRUPT');
      }
    }
    this.metaCache.set(bucket, m);
    return m;
  }

  private async ensureDocBucket(bucket: number): Promise<Map<number, DocRecord>> {
    let m: Map<number, DocRecord> | undefined = this.docCache.get(bucket);
    if (m !== undefined) {
      return m;
    }
    m = new Map<number, DocRecord>();
    const bytes: Uint8Array | null = await this.safeRead(mainName(bucket, DOCS_PREFIX));
    if (bytes !== null) {
      const decoded = decodeBucket(bytes);
      if (decoded.ok && decoded.kind === KIND_DOCS) {
        for (let i = 0; i < decoded.records.length; i++) {
          try {
            const rec: DocRecord = decodeDocRecord(decoded.records[i].body);
            m.set(rec.docId, rec);
          } catch (err) {
            void err;
          }
        }
      }
    }
    this.docCache.set(bucket, m);
    return m;
  }

  private async ensurePostBucket(bucket: number): Promise<Map<string, PostingsRecord>> {
    let m: Map<string, PostingsRecord> | undefined = this.postCache.get(bucket);
    if (m !== undefined) {
      return m;
    }
    m = new Map<string, PostingsRecord>();
    const bytes: Uint8Array | null = await this.safeRead(mainName(bucket, POSTINGS_PREFIX));
    if (bytes !== null) {
      const decoded = decodeBucket(bytes);
      if (decoded.ok && decoded.kind === KIND_POSTINGS) {
        for (let i = 0; i < decoded.records.length; i++) {
          try {
            const rec: PostingsRecord = decodePostingsRecord(decoded.records[i].body);
            const existing: PostingsRecord | undefined = m.get(rec.token);
            if (existing === undefined) {
              m.set(rec.token, rec);
            } else {
              // 同一 token 的高 docFreq 列表被切成多条记录：按出现顺序拼接
              mergePostingsRecord(existing, rec);
            }
          } catch (err) {
            void err;
          }
        }
      }
    }
    this.postCache.set(bucket, m);
    return m;
  }

  private overlaySet(doc: AiSummaryDoc): void {
    this.overlayDeleted.delete(doc.docId);
    this.overlay.set(doc.docId, doc);
    this.overlayIndex.remove(doc.docId);
    if (doc.status === AiSummaryStatus.OK) {
      this.overlayIndex.add(doc);
    }
    this.markMetaDirty(doc);
  }

  private markMetaDirty(doc: AiSummaryDoc): void {
    const bucket: number = bucketOfPath(doc.path, this.manifest.bucketCount);
    this.dirtyMeta.add(bucket);
    const prev = this.metaOverlay.get(bucket);
    const mm: Map<number, MetaRecord | null> = prev === undefined ? new Map<number, MetaRecord | null>() : prev;
    mm.set(doc.docId, metaRecordFromDoc(doc, this.artifactIdxOf(doc)));
    this.metaOverlay.set(bucket, mm);
    const dmPrev = this.docOverlay.get(bucket);
    const dm: Map<number, DocRecord | null> = dmPrev === undefined ? new Map<number, DocRecord | null>() : dmPrev;
    if (doc.status === AiSummaryStatus.OK) {
      const rec: DocRecord = new DocRecord();
      rec.docId = doc.docId;
      rec.summary = doc.summary.clone();
      rec.evidence = doc.evidence.slice();
      dm.set(doc.docId, rec);
    } else {
      dm.set(doc.docId, null);
    }
    this.docOverlay.set(bucket, dm);
    this.changedDocs.add(doc.docId);
    const tokens: Map<string, FieldTf> = countSummaryTokens(doc.summary.oneLine, doc.summary.bullets,
      doc.summary.keywords);
    tokens.forEach((tf: FieldTf, token: string) => {
      void tf;
      this.dirtyPost.add(bucketOfToken(token, this.manifest.bucketCount));
    });
  }

  private overlayDeleteById(docId: number, path: string): void {
    const overlayDoc: AiSummaryDoc | undefined = this.overlay.get(docId);
    if (overlayDoc !== undefined) {
      this.overlayIndex.remove(docId);
      if (overlayDoc.path !== path) {
        const b0: number = bucketOfPath(overlayDoc.path, this.manifest.bucketCount);
        this.setOverlayDelete(b0, docId);
      }
      this.overlay.delete(docId);
    }
    this.overlayDeleted.add(docId);
    this.overlayIndex.remove(docId);
    this.setOverlayDelete(bucketOfPath(path, this.manifest.bucketCount), docId);
    if (overlayDoc !== undefined) {
      this.markPostDirtyOf(overlayDoc);
    }
    this.changedDocs.add(docId);
  }

  /** 标记一条摘要涉及的全部倒排桶为 dirty（删除 / 改摘要时，倒排桶也必须参与下一次 compaction） */
  private markPostDirtyOf(doc: AiSummaryDoc): void {
    if (doc.status !== AiSummaryStatus.OK) {
      return;
    }
    const tokens: Map<string, FieldTf> = countSummaryTokens(doc.summary.oneLine, doc.summary.bullets,
      doc.summary.keywords);
    tokens.forEach((tf: FieldTf, token: string) => {
      void tf;
      this.dirtyPost.add(bucketOfToken(token, this.manifest.bucketCount));
    });
  }

  private setOverlayDelete(bucket: number, docId: number): void {
    this.dirtyMeta.add(bucket);
    const mmPrev = this.metaOverlay.get(bucket);
    const mm: Map<number, MetaRecord | null> = mmPrev === undefined ? new Map<number, MetaRecord | null>() : mmPrev;
    mm.set(docId, null);
    this.metaOverlay.set(bucket, mm);
    const dmPrev = this.docOverlay.get(bucket);
    const dm: Map<number, DocRecord | null> = dmPrev === undefined ? new Map<number, DocRecord | null>() : dmPrev;
    dm.set(docId, null);
    this.docOverlay.set(bucket, dm);
  }

  private async findPersistedByPath(path: string): Promise<AiSummaryDoc | null> {
    const bucket: number = bucketOfPath(path, this.manifest.bucketCount);
    const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(bucket);
    let found: MetaRecord | null = null;
    metas.forEach((m: MetaRecord) => {
      if (m.path === path) {
        found = m;
      }
    });
    if (found === null) {
      return null;
    }
    const meta: MetaRecord = found;
    if (this.overlayDeleted.has(meta.docId)) {
      return null;
    }
    const overlayDoc: AiSummaryDoc | undefined = this.overlay.get(meta.docId);
    if (overlayDoc !== undefined) {
      return overlayDoc.path === path ? overlayDoc : null;
    }
    const docs: Map<number, DocRecord> = await this.ensureDocBucket(bucket);
    const rec: DocRecord | undefined = docs.get(meta.docId);
    const doc: AiSummaryDoc = docFromRecords(meta, rec === undefined ? null : rec);
    doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
    return doc;
  }

  private overlaysByPath(path: string): AiSummaryDoc | null {
    let found: AiSummaryDoc | null = null;
    this.overlay.forEach((d: AiSummaryDoc) => {
      if (d.path === path) {
        found = d;
      }
    });
    return found;
  }

  private async applyUpsertLazy(meta: MetaRecord | null, docRec: DocRecord | null, nowMs: number): Promise<void> {
    if (meta === null) {
      return;
    }
    const rec: DocRecord | null = docRec;
    const doc: AiSummaryDoc = docFromRecords(meta, rec);
    doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
    const prevByPath: AiSummaryDoc | null = await this.findByPath(meta.path);
    let prevCounted: AiSummaryDoc | null = null;
    if (prevByPath !== null && prevByPath.docId !== doc.docId) {
      prevCounted = prevByPath;
      this.overlayDeleteById(prevByPath.docId, meta.path);
    }
    const existingInOverlay: AiSummaryDoc | undefined = this.overlay.get(doc.docId);
    if (existingInOverlay !== undefined) {
      prevCounted = existingInOverlay;
    } else if (prevCounted === null) {
      const persisted: AiSummaryDoc | null = await this.findPersistedById(doc.docId);
      if (persisted !== null) {
        prevCounted = persisted;
      }
    }
    if (prevCounted !== null) {
      this.countAdd(prevCounted, -1);
    }
    const oldSameId: AiSummaryDoc | undefined = this.overlay.get(doc.docId);
    if (oldSameId !== undefined && oldSameId.path !== doc.path) {
      this.setOverlayDelete(bucketOfPath(oldSameId.path, this.manifest.bucketCount), doc.docId);
    }
    const persistedSame: AiSummaryDoc | null = oldSameId === undefined ? await this.findPersistedById(doc.docId) : null;
    if (persistedSame !== null && persistedSame.path !== doc.path && !this.overlayDeleted.has(doc.docId)) {
      this.setOverlayDelete(bucketOfPath(persistedSame.path, this.manifest.bucketCount), doc.docId);
      this.changedDocs.add(doc.docId);
    }
    this.overlaySet(doc);
    this.countAdd(doc, 1);
    if (doc.docId >= this.manifest.nextDocId) {
      this.manifest.nextDocId = doc.docId + 1;
    }
    void nowMs;
  }

  private async findPersistedById(docId: number): Promise<AiSummaryDoc | null> {
    // 仅在已缓存的桶中查找（WAL 重放时调用，不触发全桶扫描）
    let found: AiSummaryDoc | null = null;
    const buckets: number[] = [];
    this.metaCache.forEach((m: Map<number, MetaRecord>, bucket: number) => {
      if (m.has(docId)) {
        buckets.push(bucket);
      }
    });
    for (let i = 0; i < buckets.length; i++) {
      const cm: Map<number, MetaRecord> | undefined = this.metaCache.get(buckets[i]);
      if (cm === undefined) {
        continue;
      }
      const metaOpt: MetaRecord | undefined = cm.get(docId);
      if (metaOpt === undefined) {
        continue;
      }
      const meta: MetaRecord = metaOpt;
      if (this.overlayDeleted.has(docId)) {
        return null;
      }
      const docs: Map<number, DocRecord> = await this.ensureDocBucket(buckets[i]);
      const rec: DocRecord | undefined = docs.get(docId);
      found = docFromRecords(meta, rec === undefined ? null : rec);
      found.artifactId = this.artifactIdOf(meta.artifactIdIdx);
    }
    return found;
  }

  private async applyOpLazy(op: WalOp, nowMs: number): Promise<void> {
    if (op.kind === WAL_UPSERT_DOC) {
      await this.applyUpsertLazy(op.metaRec, op.docRec, nowMs);
      return;
    }
    if (op.kind === WAL_DELETE_DOC) {
      const doc: AiSummaryDoc | null = await this.findByPath(op.path);
      if (doc !== null) {
        this.countAdd(doc, -1);
        this.overlayDeleteById(doc.docId, op.path);
        if (doc.status === AiSummaryStatus.FAILED) {
          this.manifest.counts.failed -= 0;
        }
      }
      return;
    }
    if (op.kind === WAL_RENAME) {
      const doc: AiSummaryDoc | null = await this.findPersistedById(op.docId);
      const overlayDoc: AiSummaryDoc | undefined = this.overlay.get(op.docId);
      const current: AiSummaryDoc | null = overlayDoc !== undefined ? overlayDoc : doc;
      if (current === null || current.path !== op.path) {
        return;
      }
      const moved: AiSummaryDoc = current.clone();
      moved.path = op.newPath;
      this.overlayDeleteById(moved.docId, op.path);
      this.overlaySet(moved);
      return;
    }
    if (op.kind === WAL_MARK_STALE) {
      const doc: AiSummaryDoc | null = await this.findByPath(op.path);
      if (doc === null || doc.stale) {
        return;
      }
      const updated: AiSummaryDoc = doc.clone();
      updated.stale = true;
      updated.updatedAt = op.updatedAt > 0 ? op.updatedAt : nowMs;
        this.manifest.counts.stale += 1;
      this.overlaySet(updated);
      return;
    }
    if (op.kind === WAL_MARK_FAILED) {
      const doc: AiSummaryDoc | null = await this.findByPath(op.path);
      if (doc === null) {
        return;
      }
      const updated: AiSummaryDoc = doc.clone();
      if (doc.status === AiSummaryStatus.OK) {
        this.manifest.counts.ok -= 1;
        if (doc.stale) {
          this.manifest.counts.stale -= 1;
        }
        if (doc.generator === AiSummaryGenerator.EXTRACTIVE) {
          this.manifest.counts.extractive -= 1;
        }
        if (doc.truncated) {
          this.manifest.counts.truncated -= 1;
        }
      }
      updated.status = AiSummaryStatus.FAILED;
      updated.errorCode = op.errorCode;
      updated.attempts = op.attempts;
      updated.updatedAt = op.updatedAt > 0 ? op.updatedAt : nowMs;
      this.manifest.counts.failed += 1;
      this.overlaySet(updated);
    }
  }

  // ------------------------------------------------------------------
  // 查询
  // ------------------------------------------------------------------

  findByPath(path: string): AiSummaryDoc | null {
    if (this.memoryMode) {
      return this.findMemoryByPath(path);
    }
    const ov: AiSummaryDoc | null = this.overlaysByPath(path);
    if (ov !== null) {
      return ov;
    }
    return null;
  }

  async findByPathAsync(path: string): Promise<AiSummaryDoc | null> {
    if (this.memoryMode) {
      return this.findMemoryByPath(path);
    }
    const ov: AiSummaryDoc | null = this.overlaysByPath(path);
    if (ov !== null) {
      return ov;
    }
    return await this.findPersistedByPath(path);
  }

  getDoc(docId: number): AiSummaryDoc | null {
    if (this.memoryMode) {
      const d: AiSummaryDoc | undefined = this.docs.get(docId);
      return d === undefined ? null : d;
    }
    const ov: AiSummaryDoc | undefined = this.overlay.get(docId);
    return ov === undefined ? null : ov;
  }

  async getDocAsync(docId: number): Promise<AiSummaryDoc | null> {
    if (this.memoryMode) {
      return this.getDoc(docId);
    }
    const ov: AiSummaryDoc | undefined = this.overlay.get(docId);
    if (ov !== undefined) {
      return ov;
    }
    if (this.overlayDeleted.has(docId)) {
      return null;
    }
    for (let b = 0; b < this.manifest.bucketCount; b++) {
      const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(b);
      const meta: MetaRecord | undefined = metas.get(docId);
      if (meta !== undefined) {
        const docs: Map<number, DocRecord> = await this.ensureDocBucket(b);
        const rec: DocRecord | undefined = docs.get(docId);
        const doc: AiSummaryDoc = docFromRecords(meta, rec === undefined ? null : rec);
        doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
        return doc;
      }
    }
    return null;
  }

  /** 内存模式下的全部文档（懒读模式返回空数组；服务层用 allDocsForStats 或忽略） */
  allDocs(): AiSummaryDoc[] {
    const out: AiSummaryDoc[] = [];
    if (this.memoryMode) {
      this.docs.forEach((d: AiSummaryDoc) => {
        out.push(d);
      });
      return out;
    }
    this.overlay.forEach((d: AiSummaryDoc) => {
      out.push(d);
    });
    return out;
  }

  /** 遍历全部文件的路径（懒读模式读取全部 meta 桶；仅用于全量对账 / 标记 stale） */
  async allPaths(limit: number = AI_MAX_DOCS): Promise<string[]> {
    if (this.memoryMode) {
      const out: string[] = [];
      this.docs.forEach((d: AiSummaryDoc) => {
        out.push(d.path);
      });
      return out;
    }
    const out: string[] = [];
    const seen: Set<number> = new Set<number>();
    for (let b = 0; b < this.manifest.bucketCount && out.length < limit; b++) {
      const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(b);
      metas.forEach((m: MetaRecord) => {
        if (!seen.has(m.docId) && !this.overlayDeleted.has(m.docId)) {
          const ov: AiSummaryDoc | undefined = this.overlay.get(m.docId);
          seen.add(m.docId);
          out.push(ov !== undefined ? ov.path : m.path);
        }
      });
    }
    this.overlay.forEach((d: AiSummaryDoc) => {
      if (!seen.has(d.docId)) {
        seen.add(d.docId);
        out.push(d.path);
      }
    });
    return out;
  }

  private tokens(text: string): string[] {
    return queryTokens(text);
  }

  /**
   * 检索：分词 → 倒排求交（内存模式走 memIndex；懒读模式读命中词所在倒排桶并合并 overlay）→
   * 评分排序 → TopK → 读 meta/docs 组装结果 → 内存过滤（不足时扩大一档）。
   * 不加载模型、不探测后端；不扫描全部摘要文本。
   */
  async search(query: string, limit: number, filter: ((doc: AiSummaryDoc) => boolean) | null): Promise<AiSummarySearchResult> {
    const started: number = Date.now();
    const out: AiSummarySearchResult = new AiSummarySearchResult();
    if (!hasSearchableToken(query)) {
      out.emptyReason = AiEmptyReason.QUERY_TOO_SHORT;
      out.elapsedMs = Date.now() - started;
      return out;
    }
    const tokens: string[] = queryTokens(query);
    if (tokens.length === 0) {
      out.emptyReason = AiEmptyReason.QUERY_TOO_SHORT;
      out.elapsedMs = Date.now() - started;
      return out;
    }
    const safeLimit: number = limit > 0 ? limit : 1;
    const fetchLimit: number = filter === null ? safeLimit : safeLimit * 3;
    if (this.memoryMode) {
      // 取全部命中：total 必须是过滤后的真实命中数，limit 只截断返回列表
      const hits: AiSummaryIndexHit[] = this.memIndex.search(tokens, this.memIndex.size());
      const collected: AiSummaryHit[] = [];
      let total: number = 0;
      for (let i = 0; i < hits.length; i++) {
        const doc: AiSummaryDoc | undefined = this.docs.get(hits[i].docId);
        if (doc === undefined || doc.status !== AiSummaryStatus.OK) {
          continue;
        }
        if (filter !== null && !filter(doc)) {
          continue;
        }
        total += 1;
        if (collected.length < safeLimit) {
          const h: AiSummaryHit = new AiSummaryHit();
          h.doc = doc;
          h.score = hits[i].score;
          h.matchedFields = hits[i].matchedFields;
          collected.push(h);
        }
      }
      out.hits = collected;
      out.total = total;
      out.truncated = total > collected.length;
      if (collected.length === 0) {
        out.emptyReason = this.manifest.counts.total === 0 ? AiEmptyReason.NO_SUMMARY : AiEmptyReason.NO_MATCH;
      }
      out.elapsedMs = Date.now() - started;
      return out;
    }
    return await this.searchLazy(tokens, safeLimit, fetchLimit, filter, started);
  }

  private async searchLazy(tokens: string[], limit: number, fetchLimit: number,
    filter: ((doc: AiSummaryDoc) => boolean) | null, started: number): Promise<AiSummarySearchResult> {
    const out: AiSummarySearchResult = new AiSummarySearchResult();
    // 取每个词的 posting 列表（含 bucket）
    const lists: Map<number, PostingEntry>[] = [];
    for (let i = 0; i < tokens.length; i++) {
      const bucket: number = bucketOfToken(tokens[i], this.manifest.bucketCount);
      const pm: Map<string, PostingsRecord> = await this.ensurePostBucket(bucket);
      const rec: PostingsRecord | undefined = pm.get(tokens[i]);
      if (rec === undefined || rec.entries.length === 0) {
        lists.length = 0;
        break;
      }
      const m: Map<number, PostingEntry> = new Map<number, PostingEntry>();
      for (let j = 0; j < rec.entries.length; j++) {
        m.set(rec.entries[j].docId, rec.entries[j]);
      }
      lists.push(m);
    }
    const ranked: RankItem[] = [];
    if (lists.length === tokens.length) {
      let smallest: Map<number, PostingEntry> = lists[0];
      for (let i = 1; i < lists.length; i++) {
        if (lists[i].size < smallest.size) {
          smallest = lists[i];
        }
      }
      smallest.forEach((e: PostingEntry, docId: number) => {
        if (this.overlayDeleted.has(docId) || this.overlay.has(docId)) {
          return;
        }
        const perToken: Map<string, FieldTf> = new Map<string, FieldTf>();
        for (let i = 0; i < tokens.length; i++) {
          const eOpt: PostingEntry | undefined = lists[i].get(docId);
          if (eOpt === undefined) {
            return;
          }
          perToken.set(tokens[i], eOpt.tf());
        }
        const score: ScoreOutcome = scoreDoc(tokens, perToken);
        if (!score.matched) {
          return;
        }
        const item: RankItem = new RankItem();
        item.docId = docId;
        item.score = score.score;
        item.matchedFields = score.matchedFields;
        item.bucket = e.bucket;
        ranked.push(item);
      });
    }
    // 同分时先按 docId 降序（新条目 docId 更大）取 TopK，解析后再按 mtime / path 精排
    ranked.sort((a: RankItem, b: RankItem): number => {
      if (a.score !== b.score) {
        return b.score - a.score;
      }
      return b.docId - a.docId;
    });

    // overlay 新增 / 修改文档：走内存倒排（取全部命中以统计 total）
    const ovHits: AiSummaryIndexHit[] = this.overlayIndex.search(tokens, this.overlayIndex.size());
    let ovTotal: number = 0;
    for (let i = 0; i < ovHits.length; i++) {
      const doc: AiSummaryDoc | undefined = this.overlay.get(ovHits[i].docId);
      if (doc === undefined || doc.status !== AiSummaryStatus.OK) {
        continue;
      }
      if (filter === null || filter(doc)) {
        ovTotal += 1;
      }
    }
    const results: AiSummaryHit[] = [];
    const resolve = async (docId: number, bucketHint: number): Promise<AiSummaryDoc | null> => {
      const overlayDoc: AiSummaryDoc | undefined = this.overlay.get(docId);
      if (overlayDoc !== undefined) {
        return overlayDoc.path !== '' ? overlayDoc : null;
      }
      if (this.overlayDeleted.has(docId) || bucketHint < 0) {
        return null;
      }
      const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(bucketHint);
      const meta: MetaRecord | undefined = metas.get(docId);
      if (meta === undefined) {
        return null;
      }
      const docs: Map<number, DocRecord> = await this.ensureDocBucket(bucketHint);
      const rec: DocRecord | undefined = docs.get(docId);
      const doc: AiSummaryDoc = docFromRecords(meta, rec === undefined ? null : rec);
      doc.artifactId = this.artifactIdOf(meta.artifactIdIdx);
      return doc;
    };
    // 仅解析 TopK 候选（fetchLimit）的正文；total 不依赖逐条读桶
    const prelim: AiSummaryHit[] = [];
    const topN: number = ranked.length < fetchLimit ? ranked.length : fetchLimit;
    for (let i = 0; i < topN; i++) {
      const item: RankItem = ranked[i];
      const doc: AiSummaryDoc | null = await resolve(item.docId, item.bucket);
      if (doc === null || doc.status !== AiSummaryStatus.OK) {
        continue;
      }
      if (filter !== null && !filter(doc)) {
        continue;
      }
      const h: AiSummaryHit = new AiSummaryHit();
      h.doc = doc;
      h.score = item.score;
      h.matchedFields = item.matchedFields;
      prelim.push(h);
    }
    let ovAdded: number = 0;
    for (let i = 0; i < ovHits.length && ovAdded < fetchLimit; i++) {
      const doc: AiSummaryDoc | undefined = this.overlay.get(ovHits[i].docId);
      if (doc === undefined || doc.status !== AiSummaryStatus.OK) {
        continue;
      }
      if (filter !== null && !filter(doc)) {
        continue;
      }
      const h: AiSummaryHit = new AiSummaryHit();
      h.doc = doc;
      h.score = ovHits[i].score;
      h.matchedFields = ovHits[i].matchedFields;
      prelim.push(h);
      ovAdded += 1;
    }
    prelim.sort((a: AiSummaryHit, b: AiSummaryHit): number => {
      if (a.score !== b.score) {
        return b.score - a.score;
      }
      if (a.doc.mtimeMs !== b.doc.mtimeMs) {
        return b.doc.mtimeMs - a.doc.mtimeMs;
      }
      return a.doc.path < b.doc.path ? -1 : (a.doc.path > b.doc.path ? 1 : 0);
    });
    for (let i = 0; i < prelim.length && results.length < limit; i++) {
      results.push(prelim[i]);
    }
    // total：无过滤时为全部命中数（持久化候选 + overlay 命中）；带过滤时为本轮已解析并命中的数量
    const total: number = filter === null ? ranked.length + ovTotal : prelim.length;
    out.hits = results;
    out.total = total;
    out.truncated = total > results.length;
    if (results.length === 0) {
      out.emptyReason = this.manifest.counts.total === 0 ? AiEmptyReason.NO_SUMMARY : AiEmptyReason.NO_MATCH;
    }
    out.elapsedMs = Date.now() - started;
    return out;
  }

  // ------------------------------------------------------------------
  // 写入（WAL 追加 + 内存 / overlay 应用）
  // ------------------------------------------------------------------

  private async appendWal(op: WalOp): Promise<void> {
    const rec: Uint8Array = encodeWalRecord(op);
    if (rec.length > 4096) {
      throw new Error('WAL_RECORD_TOO_LARGE');
    }
    await this.io.append(WAL_FILE, rec);
    this.manifest.walBytes += rec.length;
    this.manifest.walOps += 1;
    this.manifest.lastSeq = op.seq;
  }

  private nextSeq(): number {
    this.manifest.lastSeq += 1;
    return this.manifest.lastSeq;
  }

  /** 写入 / 覆盖一条摘要（成功或失败条目都经此；失败条目 summary 为空） */
  async upsert(doc: AiSummaryDoc, nowMs: number): Promise<void> {
    const saved: AiSummaryDoc = doc.clone();
    saved.updatedAt = saved.updatedAt > 0 ? saved.updatedAt : nowMs;
    const artifactIdx: number = this.artifactIdxOf(saved);
    const meta: MetaRecord = metaRecordFromDoc(saved, artifactIdx);
    meta.flags = flagsOfDoc(saved);
    const docRec: DocRecord = new DocRecord();
    docRec.docId = saved.docId;
    docRec.summary = saved.summary.clone();
    docRec.evidence = saved.evidence.slice();
    const op: WalOp = makeUpsertOp(this.nextSeq(), meta, docRec);
    await this.appendWal(op);
    if (this.memoryMode) {
      this.applyUpsertMemory(meta, docRec);
    } else {
      await this.applyUpsertLazy(meta, docRec, nowMs);
    }
  }

  /** 分配新 docId（仅内存；随下一次 upsert 持久化） */
  allocDocId(): number {
    return this.manifest.nextDocId;
  }

  async removeByPath(path: string, nowMs: number): Promise<boolean> {
    const doc: AiSummaryDoc | null = this.memoryMode ? this.findMemoryByPath(path) : await this.findByPathAsync(path);
    if (doc === null) {
      return false;
    }
    const op: WalOp = makeDeleteOp(this.nextSeq(), path);
    await this.appendWal(op);
    this.countAdd(doc, -1);
    if (this.memoryMode) {
      this.removeMemoryDoc(doc.docId);
    } else {
      // 持久化条目不在 overlay 中：按已解析出的 doc 标记其倒排桶 dirty，压缩时才能清除 posting
      this.markPostDirtyOf(doc);
      this.overlayDeleteById(doc.docId, path);
    }
    void nowMs;
    return true;
  }

  async renamePath(oldPath: string, newPath: string, nowMs: number): Promise<boolean> {
    if (oldPath === newPath) {
      return false;
    }
    const doc: AiSummaryDoc | null = this.memoryMode ? this.findMemoryByPath(oldPath) : await this.findByPathAsync(oldPath);
    if (doc === null) {
      return false;
    }
    const op: WalOp = makeRenameOp(this.nextSeq(), doc.docId, oldPath, newPath);
    await this.appendWal(op);
    if (this.memoryMode) {
      const mem: AiSummaryDoc | undefined = this.docs.get(doc.docId);
      if (mem !== undefined) {
        this.pathToId.delete(oldPath);
        mem.path = newPath;
        this.pathToId.set(newPath, mem.docId);
        if (mem.status === AiSummaryStatus.OK) {
          this.memIndex.remove(mem.docId);
          this.memIndex.add(mem);
        }
      }
    } else {
      const moved: AiSummaryDoc = doc.clone();
      moved.path = newPath;
      this.overlayDeleteById(moved.docId, oldPath);
      this.overlaySet(moved);
    }
    void nowMs;
    return true;
  }

  /** 把所有尚未标记 stale 的摘要标为 stale（换模型 / 提示词 / 策略时调用）；返回标记数量 */
  async markAllStale(modelKey: string, promptVersion: number, policyVersion: number,
    extractorVersion: number, nowMs: number): Promise<number> {
    let count: number = 0;
    if (this.memoryMode) {
      const targets: AiSummaryDoc[] = [];
      this.docs.forEach((d: AiSummaryDoc) => {
        if (d.status === AiSummaryStatus.OK && !d.stale) {
          targets.push(d);
        }
      });
      for (let i = 0; i < targets.length; i++) {
        const op: WalOp = makeMarkStaleOp(this.nextSeq(), targets[i].path, modelKey, promptVersion,
          policyVersion, extractorVersion);
        op.updatedAt = nowMs;
        await this.appendWal(op);
        this.applyOpMemory(op, nowMs);
        count += 1;
      }
      return count;
    }
    const paths: string[] = [];
    for (let b = 0; b < this.manifest.bucketCount; b++) {
      const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(b);
      metas.forEach((m: MetaRecord, docId: number) => {
        const isStale: boolean = (m.flags & 1) !== 0;
        const ov: AiSummaryDoc | undefined = this.overlay.get(docId);
        if (ov !== undefined) {
          if (ov.status === AiSummaryStatus.OK && !ov.stale) {
            paths.push(ov.path);
          }
          return;
        }
        if (!isStale && !this.overlayDeleted.has(docId) && m.status === AiSummaryStatus.OK) {
          paths.push(m.path);
        }
      });
    }
    for (let i = 0; i < paths.length; i++) {
      const op: WalOp = makeMarkStaleOp(this.nextSeq(), paths[i], modelKey, promptVersion,
        policyVersion, extractorVersion);
      op.updatedAt = nowMs;
      await this.appendWal(op);
      await this.applyOpLazy(op, nowMs);
      count += 1;
    }
    return count;
  }

  /** 记录失败（经 UPSERT 写入 status=FAILED 的条目；不产生 docs 正文） */
  async markFailed(path: string, rootId: string, size: number, mtimeMs: number, fingerprint: string,
    errorCode: number, attempts: number, nowMs: number, modelKey: string = '',
    promptVersion: number = 0, policyVersion: number = 0, extractorVersion: number = 0): Promise<AiSummaryDoc> {
    const existing: AiSummaryDoc | null = this.memoryMode ? this.findMemoryByPath(path)
      : await this.findByPathAsync(path);
    const doc: AiSummaryDoc = existing !== null ? existing.clone() : new AiSummaryDoc();
    doc.path = path;
    doc.rootId = rootId;
    doc.docId = existing !== null ? existing.docId : this.allocDocId();
    doc.size = size;
    doc.mtimeMs = mtimeMs;
    doc.status = AiSummaryStatus.FAILED;
    doc.errorCode = errorCode;
    doc.attempts = attempts;
    doc.updatedAt = nowMs;
    doc.fingerprint = fingerprint;
    doc.modelKey = modelKey;
    doc.promptVersion = promptVersion;
    doc.policyVersion = policyVersion;
    doc.extractorVersion = extractorVersion;
    doc.summary = new SummaryContent();
    doc.evidence = [];
    await this.upsert(doc, nowMs);
    return doc;
  }

  // ------------------------------------------------------------------
  // Compaction
  // ------------------------------------------------------------------

  shouldCompact(): boolean {
    return this.manifest.walOps >= AI_COMPACT_OPS || this.manifest.walBytes >= AI_COMPACT_WAL_BYTES;
  }

  pendingWalOps(): number {
    return this.manifest.walOps;
  }

  /** 把倒排桶的 token → posting 列表编码为桶记录；单条列表超 8 KiB 时按 docId 切片（不得静默丢弃） */
  private appendPostingRecords(recs: BucketRecord[], tokenMap: Map<string, PostingsRecord>): void {
    tokenMap.forEach((pr: PostingsRecord) => {
      const bodies: Uint8Array[] = encodePostingsRecords(pr.token, pr.entries);
      for (let i = 0; i < bodies.length; i++) {
        const rec: BucketRecord = new BucketRecord();
        rec.kindFlags = 0;
        rec.body = bodies[i];
        recs.push(rec);
      }
    });
  }

  private async writeBucketFile(kind: number, bucket: number, generation: number,
    records: BucketRecord[]): Promise<void> {
    const bytes: Uint8Array = encodeBucket(kind, bucket, generation, records);
    const name: string = kind === KIND_META ? mainName(bucket, META_PREFIX) :
      (kind === KIND_DOCS ? mainName(bucket, DOCS_PREFIX) : mainName(bucket, POSTINGS_PREFIX));
    const tmp: string = TMP_PREFIX + name;
    await this.io.write(tmp, bytes);
    await this.io.rename(tmp, name);
  }

  private metaRecordsOfBucket(docs: AiSummaryDoc[]): BucketRecord[] {
    const recs: BucketRecord[] = [];
    for (let i = 0; i < docs.length; i++) {
      const d: AiSummaryDoc = docs[i];
      const body: Uint8Array = encodeMetaRecord(metaRecordFromDoc(d, this.artifactIdxOf(d)));
      const rec: BucketRecord = new BucketRecord();
      rec.kindFlags = 0;
      rec.body = body;
      recs.push(rec);
    }
    return recs;
  }

  private docRecordsOfBucket(docs: AiSummaryDoc[]): BucketRecord[] {
    const recs: BucketRecord[] = [];
    for (let i = 0; i < docs.length; i++) {
      const d: AiSummaryDoc = docs[i];
      let body: Uint8Array = encodeDocRecord(d.docId, d.summary, d.evidence);
      if (body.length > AI_RECORD_MAX_BYTES - 4) {
        // 超长：丢弃证据后重编码（正文长度已由契约裁剪，正常不会触发）
        body = encodeDocRecord(d.docId, d.summary, []);
      }
      const rec: BucketRecord = new BucketRecord();
      rec.kindFlags = 0;
      rec.body = body;
      recs.push(rec);
    }
    return recs;
  }

  /**
   * 压缩：内存模式全量重写桶（小规模）；懒读模式只重写 dirty 桶。
   * 顺序：写 tmp → rename 桶 → 写 manifest（提交点）→ 清空 wal。
   */
  async compact(nowMs: number): Promise<void> {
    const generation: number = this.manifest.generation + 1;
    if (this.memoryMode) {
      await this.compactMemory(generation);
    } else {
      await this.compactLazy(generation);
    }
    this.manifest.generation = generation;
    this.manifest.walBytes = 0;
    this.manifest.walOps = 0;
    this.manifest.compactedAt = nowMs;
    this.manifest.updatedAt = nowMs;
    await this.writeManifest();
    await this.io.write(WAL_FILE, new Uint8Array(0));
  }

  private async compactMemory(generation: number): Promise<void> {
    const bucketCount: number = this.manifest.bucketCount;
    const metaByBucket: Map<number, AiSummaryDoc[]> = new Map<number, AiSummaryDoc[]>();
    const docByBucket: Map<number, AiSummaryDoc[]> = new Map<number, AiSummaryDoc[]>();
    let okDocs: number = 0;
    this.docs.forEach((d: AiSummaryDoc) => {
      const b: number = bucketOfPath(d.path, bucketCount);
      let ml: AiSummaryDoc[] | undefined = metaByBucket.get(b);
      if (ml === undefined) {
        ml = [];
        metaByBucket.set(b, ml);
      }
      ml.push(d);
      if (d.status === AiSummaryStatus.OK) {
        okDocs += 1;
        let dl: AiSummaryDoc[] | undefined = docByBucket.get(b);
        if (dl === undefined) {
          dl = [];
          docByBucket.set(b, dl);
        }
        dl.push(d);
      }
    });
    const sortByDocId = (arr: AiSummaryDoc[]): AiSummaryDoc[] => {
      return arr.slice().sort((a: AiSummaryDoc, b: AiSummaryDoc) => a.docId - b.docId);
    };
    for (let b = 0; b < bucketCount; b++) {
      const ml: AiSummaryDoc[] = metaByBucket.get(b) ?? [];
      const dl: AiSummaryDoc[] = docByBucket.get(b) ?? [];
      if (ml.length > 0) {
        await this.writeBucketFile(KIND_META, b, generation, this.metaRecordsOfBucket(sortByDocId(ml)));
      }
      if (dl.length > 0) {
        await this.writeBucketFile(KIND_DOCS, b, generation, this.docRecordsOfBucket(sortByDocId(dl)));
      }
    }
    // 清理已变空的旧桶文件
    const files: string[] = await this.safeList();
    for (let i = 0; i < files.length; i++) {
      const fb: number = parseBucketIndex(files[i], META_PREFIX);
      if (fb >= 0 && (metaByBucket.get(fb) ?? []).length === 0) {
        await this.io.remove(files[i]);
      }
      const db: number = parseBucketIndex(files[i], DOCS_PREFIX);
      if (db >= 0 && (docByBucket.get(db) ?? []).length === 0) {
        await this.io.remove(files[i]);
      }
    }
    // 倒排：N ≥ 阈值时落盘
    if (this.docs.size >= AI_POSTINGS_PERSIST_MIN) {
      await this.compactPostingsFromAll(generation);
      this.manifest.counts.postingsPersisted = true;
    } else {
      this.manifest.counts.postingsPersisted = false;
      for (let i = 0; i < files.length; i++) {
        if (parseBucketIndex(files[i], POSTINGS_PREFIX) >= 0) {
          await this.io.remove(files[i]);
        }
      }
    }
    void okDocs;
  }

  /** 内存模式：从全部文档生成倒排桶（按 token 分桶，每桶一个 bucket 文件） */
  async buildAllPostingsForTest(): Promise<Map<number, Map<string, PostingsRecord>>> {
    const bucketCount: number = this.manifest.bucketCount;
    const byBucket: Map<number, Map<string, PostingsRecord>> = new Map<number, Map<string, PostingsRecord>>();
    this.docs.forEach((d: AiSummaryDoc) => {
      if (d.status !== AiSummaryStatus.OK) {
        return;
      }
      const docBucket: number = bucketOfPath(d.path, bucketCount);
      const tfMap: Map<string, FieldTf> = countSummaryTokens(d.summary.oneLine, d.summary.bullets,
        d.summary.keywords);
      tfMap.forEach((tf: FieldTf, token: string) => {
        const tb: number = bucketOfToken(token, bucketCount);
        let bm: Map<string, PostingsRecord> | undefined = byBucket.get(tb);
        if (bm === undefined) {
          bm = new Map<string, PostingsRecord>();
          byBucket.set(tb, bm);
        }
        let pr: PostingsRecord | undefined = bm.get(token);
        if (pr === undefined) {
          pr = new PostingsRecord();
          pr.token = token;
          bm.set(token, pr);
        }
        pr.entries.push(postingEntryOf(d.docId, docBucket, tf));
      });
    });
    return byBucket;
  }

  private async compactPostingsFromAll(generation: number): Promise<void> {
    const byBucket: Map<number, Map<string, PostingsRecord>> = await this.buildAllPostingsForTest();
    const writes: number[] = [];
    byBucket.forEach((bm: Map<string, PostingsRecord>, b: number) => {
      writes.push(b);
    });
    for (let i = 0; i < writes.length; i++) {
      const b: number = writes[i];
      const bmOpt: Map<string, PostingsRecord> | undefined = byBucket.get(b);
      if (bmOpt === undefined) {
        continue;
      }
      const bm: Map<string, PostingsRecord> = bmOpt;
      const recs: BucketRecord[] = [];
      this.appendPostingRecords(recs, bm);
      await this.writeBucketFile(KIND_POSTINGS, b, generation, recs);
    }
    const files: string[] = await this.safeList();
    for (let i = 0; i < files.length; i++) {
      const pb: number = parseBucketIndex(files[i], POSTINGS_PREFIX);
      if (pb >= 0 && !byBucket.has(pb)) {
        await this.io.remove(files[i]);
      }
    }
  }

  /** 懒读模式：只重写 dirty 桶（meta / docs 按 path 桶，postings 按 token 桶） */
  private async compactLazy(generation: number): Promise<void> {
    const bucketCount: number = this.manifest.bucketCount;
    const metaBuckets: number[] = [];
    this.dirtyMeta.forEach((b: number) => {
      metaBuckets.push(b);
    });
    for (let i = 0; i < metaBuckets.length; i++) {
      const b: number = metaBuckets[i];
      const diskMeta: Map<number, MetaRecord> = await this.ensureMetaBucket(b);
      const mergedMeta: Map<number, MetaRecord> = new Map<number, MetaRecord>();
      diskMeta.forEach((m: MetaRecord, docId: number) => {
        mergedMeta.set(docId, m);
      });
      const mo: Map<number, MetaRecord | null> | undefined = this.metaOverlay.get(b);
      if (mo !== undefined) {
        mo.forEach((m: MetaRecord | null, docId: number) => {
          if (m === null) {
            mergedMeta.delete(docId);
          } else {
            mergedMeta.set(docId, m);
          }
        });
      }
      const metaRecs: BucketRecord[] = [];
      const ids: number[] = [];
      mergedMeta.forEach((m: MetaRecord, docId: number) => {
        void m;
        ids.push(docId);
      });
      ids.sort((x: number, y: number) => x - y);
      for (let j = 0; j < ids.length; j++) {
        const mOpt: MetaRecord | undefined = mergedMeta.get(ids[j]);
        if (mOpt === undefined) {
          continue;
        }
        const m: MetaRecord = mOpt;
        const rec: BucketRecord = new BucketRecord();
        rec.kindFlags = 0;
        rec.body = encodeMetaRecord(m);
        metaRecs.push(rec);
      }
      await this.writeBucketFile(KIND_META, b, generation, metaRecs);

      const diskDocs: Map<number, DocRecord> = await this.ensureDocBucket(b);
      const mergedDocs: Map<number, DocRecord> = new Map<number, DocRecord>();
      diskDocs.forEach((d: DocRecord, docId: number) => {
        mergedDocs.set(docId, d);
      });
      const dop: Map<number, DocRecord | null> | undefined = this.docOverlay.get(b);
      if (dop !== undefined) {
        dop.forEach((d: DocRecord | null, docId: number) => {
          if (d === null) {
            mergedDocs.delete(docId);
          } else {
            mergedDocs.set(docId, d);
          }
        });
      }
      const docRecs: BucketRecord[] = [];
      const dIds: number[] = [];
      mergedDocs.forEach((d: DocRecord, docId: number) => {
        void d;
        dIds.push(docId);
      });
      dIds.sort((x: number, y: number) => x - y);
      for (let j = 0; j < dIds.length; j++) {
        const mergedRec: DocRecord | undefined = mergedDocs.get(dIds[j]);
        const msum: SummaryContent = mergedRec === undefined ? new SummaryContent() : mergedRec.summary;
        const mev: EvidenceItem[] = mergedRec === undefined ? [] : mergedRec.evidence;
        const body: Uint8Array = encodeDocRecord(dIds[j], msum, mev);
        const rec: BucketRecord = new BucketRecord();
        rec.kindFlags = 0;
        rec.body = body;
        docRecs.push(rec);
      }
      await this.writeBucketFile(KIND_DOCS, b, generation, docRecs);
      // 更新内存缓存为合并结果
      this.metaCache.set(b, mergedMeta);
      this.docCache.set(b, mergedDocs);
    }
    await this.compactPostingsLazy(generation, bucketCount);
    // 清理 overlay / dirty 集
    this.metaOverlay.clear();
    this.docOverlay.clear();
    this.dirtyMeta.clear();
    this.dirtyPost.clear();
    this.changedDocs.clear();
    this.overlayDeleted.clear();
    // overlay 文档已并入桶：清空（下次查询从桶读取）
    this.overlay.clear();
    this.overlayIndex.clear();
  }

  private async compactPostingsLazy(generation: number, bucketCount: number): Promise<void> {
    // 需要变更的文档：changedDocs 中的 docId → 当前文档（可能已删除 / 改路径）
    const touched: Map<number, AiSummaryDoc | null> = new Map<number, AiSummaryDoc | null>();
    this.changedDocs.forEach((docId: number) => {
      touched.set(docId, null);
    });
    // 从 metaCache 重建 touched 文档视图（compaction 时 metaCache 已是合并后状态）
    for (let b = 0; b < bucketCount; b++) {
      const metas: Map<number, MetaRecord> | undefined = this.metaCache.get(b);
      if (metas === undefined) {
        continue;
      }
      touched.forEach((v: AiSummaryDoc | null, docId: number) => {
        const metaOpt2: MetaRecord | undefined = metas.get(docId);
        if (metaOpt2 !== undefined) {
          const docBucketCache: Map<number, DocRecord> | undefined = this.docCache.get(b);
          const rec: DocRecord | undefined = docBucketCache === undefined ? undefined : docBucketCache.get(docId);
          const doc: AiSummaryDoc = docFromRecords(metaOpt2, rec === undefined ? null : rec);
          touched.set(docId, doc);
        }
      });
    }
    const dirtyPosts: number[] = [];
    this.dirtyPost.forEach((b: number) => {
      dirtyPosts.push(b);
    });
    for (let i = 0; i < dirtyPosts.length; i++) {
      const b: number = dirtyPosts[i];
      const existing: Map<string, PostingsRecord> = await this.ensurePostBucket(b);
      const rebuilt: Map<string, PostingsRecord> = new Map<string, PostingsRecord>();
      existing.forEach((pr: PostingsRecord, token: string) => {
        const kept: PostingEntry[] = [];
        for (let j = 0; j < pr.entries.length; j++) {
          const e: PostingEntry = pr.entries[j];
          // 受影响（modified/deleted）的文档条目一律丢弃：仍为 OK 的会在下方按当前摘要重建
          if (!touched.has(e.docId)) {
            kept.push(e);
          }
        }
        if (kept.length > 0) {
          const nr: PostingsRecord = new PostingsRecord();
          nr.token = token;
          nr.entries = kept;
          rebuilt.set(token, nr);
        }
      });
      touched.forEach((doc: AiSummaryDoc | null) => {
        if (doc === null || doc.status !== AiSummaryStatus.OK) {
          return;
        }
        const docBucket: number = bucketOfPath(doc.path, bucketCount);
        const tfMap: Map<string, FieldTf> = countSummaryTokens(doc.summary.oneLine, doc.summary.bullets,
          doc.summary.keywords);
        tfMap.forEach((tf: FieldTf, token: string) => {
          if (bucketOfToken(token, bucketCount) !== b) {
            return;
          }
          let pr: PostingsRecord | undefined = rebuilt.get(token);
          if (pr === undefined) {
            pr = new PostingsRecord();
            pr.token = token;
            rebuilt.set(token, pr);
          }
          pr.entries.push(postingEntryOf(doc.docId, docBucket, tf));
        });
      });
      const recs: BucketRecord[] = [];
      this.appendPostingRecords(recs, rebuilt);
      await this.writeBucketFile(KIND_POSTINGS, b, generation, recs);
      this.postCache.set(b, rebuilt);
    }
  }

  /** 全部条目的元信息视图（懒读模式读取全部 meta 桶；不含摘要正文，用于差异计划 / 全量对账） */
  async allMetaDocs(): Promise<AiSummaryDoc[]> {
    if (this.memoryMode) {
      const outMem: AiSummaryDoc[] = [];
      this.docs.forEach((d: AiSummaryDoc) => {
        outMem.push(d.clone());
      });
      return outMem;
    }
    const out: AiSummaryDoc[] = [];
    const seen: Set<number> = new Set<number>();
    for (let b = 0; b < this.manifest.bucketCount; b++) {
      const metas: Map<number, MetaRecord> = await this.ensureMetaBucket(b);
      metas.forEach((m: MetaRecord) => {
        if (seen.has(m.docId)) {
          return;
        }
        seen.add(m.docId);
        const ov: AiSummaryDoc | undefined = this.overlay.get(m.docId);
        if (ov !== undefined) {
          out.push(ov.clone());
          return;
        }
        if (this.overlayDeleted.has(m.docId)) {
          return;
        }
        const doc: AiSummaryDoc = docFromRecords(m, null);
        doc.artifactId = this.artifactIdOf(m.artifactIdIdx);
        out.push(doc);
      });
    }
    this.overlay.forEach((d: AiSummaryDoc) => {
      if (!seen.has(d.docId)) {
        out.push(d.clone());
      }
    });
    return out;
  }

  /** 更新 manifest 的模型 / 提示词 / 策略版本标识（换模型等场景；stale 由调用方在此之前标记） */
  async setIdentity(modelKey: string, promptVersion: number, policyVersion: number,
    extractorVersion: number, nowMs: number): Promise<void> {
    this.manifest.modelKey = modelKey;
    this.manifest.promptVersion = promptVersion;
    this.manifest.policyVersion = policyVersion;
    this.manifest.extractorVersion = extractorVersion;
    this.manifest.updatedAt = nowMs;
    await this.writeManifest();
  }

  async clearAll(): Promise<void> {
    this.resetState();
    this.manifest = new AiSummaryManifest();
    const files: string[] = await this.safeList();
    for (let i = 0; i < files.length; i++) {
      const n: string = files[i];
      if (n === MANIFEST_FILE || n === WAL_FILE || parseBucketIndex(n, META_PREFIX) >= 0 ||
        parseBucketIndex(n, DOCS_PREFIX) >= 0 || parseBucketIndex(n, POSTINGS_PREFIX) >= 0) {
        try {
          await this.io.remove(n);
        } catch (err) {
          void err;
        }
      }
    }
  }
}
