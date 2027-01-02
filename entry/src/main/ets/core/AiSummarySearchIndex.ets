/**
 * AI 摘要：内存倒排索引（设计方案 §10.1；供小规模校验、测试与离线工具使用）
 * ------------------------------------------------------------------
 * 与持久化倒排桶（AiSummaryBuckets.postings）使用完全相同的分词与字段词频语义：
 * token → (docId → FieldTf)。检索为多词 AND 求交 + 评分 + 稳定排序。
 */
import { AiSummaryDoc } from './AiSummaryModels';
import {
  countSummaryTokens,
  FieldTf,
  matchedFieldsFromTf,
  RankableHit,
  scoreDoc,
  sortHits
} from './AiSummaryScorer';

export class IndexedDoc {
  docId: number = 0;
  mtimeMs: number = 0;
  path: string = '';
  doc: AiSummaryDoc | null = null;
}

export class AiSummaryIndexHit {
  docId: number = 0;
  score: number = 0;
  matchedFields: string[] = [];
}

export class AiSummarySearchIndex {
  private byId: Map<number, IndexedDoc> = new Map<number, IndexedDoc>();
  private byPath: Map<string, number> = new Map<string, number>();
  private postings: Map<string, Map<number, FieldTf>> = new Map<string, Map<number, FieldTf>>();
  private docTokens: Map<number, Map<string, FieldTf>> = new Map<number, Map<string, FieldTf>>();

  size(): number {
    return this.byId.size;
  }

  hasDocId(docId: number): boolean {
    return this.byId.has(docId);
  }

  /** 添加 / 替换一条文档（同 docId 或同 path 旧条目先移除） */
  add(doc: AiSummaryDoc, indexBullets: boolean = true): void {
    const oldByPath: number | undefined = this.byPath.get(doc.path);
    if (oldByPath !== undefined && oldByPath !== doc.docId) {
      this.remove(oldByPath);
    }
    if (this.byId.has(doc.docId)) {
      this.remove(doc.docId);
    }
    const counts: Map<string, FieldTf> = countSummaryTokens(doc.summary.oneLine, doc.summary.bullets,
      doc.summary.keywords, indexBullets);
    const indexed: IndexedDoc = new IndexedDoc();
    indexed.docId = doc.docId;
    indexed.mtimeMs = doc.mtimeMs;
    indexed.path = doc.path;
    indexed.doc = doc;
    this.byId.set(doc.docId, indexed);
    this.byPath.set(doc.path, doc.docId);
    this.docTokens.set(doc.docId, counts);
    counts.forEach((tf: FieldTf, token: string) => {
      let m: Map<number, FieldTf> | undefined = this.postings.get(token);
      if (m === undefined) {
        m = new Map<number, FieldTf>();
        this.postings.set(token, m);
      }
      m.set(doc.docId, tf);
    });
  }

  remove(docId: number): boolean {
    const entry: IndexedDoc | undefined = this.byId.get(docId);
    if (entry === undefined) {
      return false;
    }
    const tokens: Map<string, FieldTf> | undefined = this.docTokens.get(docId);
    if (tokens !== undefined) {
      tokens.forEach((tf: FieldTf, token: string) => {
        void tf;
        const m: Map<number, FieldTf> | undefined = this.postings.get(token);
        if (m !== undefined) {
          m.delete(docId);
          if (m.size === 0) {
            this.postings.delete(token);
          }
        }
      });
    }
    this.docTokens.delete(docId);
    this.byId.delete(docId);
    if (this.byPath.get(entry.path) === docId) {
      this.byPath.delete(entry.path);
    }
    return true;
  }

  clear(): void {
    this.byId.clear();
    this.byPath.clear();
    this.postings.clear();
    this.docTokens.clear();
  }

  get(docId: number): IndexedDoc | null {
    const e: IndexedDoc | undefined = this.byId.get(docId);
    return e === undefined ? null : e;
  }

  /** 某 token 的倒排长度（测试 / 诊断） */
  postingLength(token: string): number {
    const m: Map<number, FieldTf> | undefined = this.postings.get(token);
    return m === undefined ? 0 : m.size;
  }

  /** 多词 AND 检索：返回按 score 降序、mtime 降序、path 升序排序的前 limit 条（docId + score + 字段） */
  search(queryTokens: string[], limit: number): AiSummaryIndexHit[] {
    const out: AiSummaryIndexHit[] = [];
    if (queryTokens.length === 0 || limit <= 0) {
      return out;
    }
    const lists: Map<number, FieldTf>[] = [];
    for (let i = 0; i < queryTokens.length; i++) {
      const m: Map<number, FieldTf> | undefined = this.postings.get(queryTokens[i]);
      if (m === undefined || m.size === 0) {
        return out;
      }
      lists.push(m);
    }
    // 从最短 posting 列表出发做求交；lists[i] 必须始终与 queryTokens[i] 一一对应（不可重排，否则词频错位）
    let smallestIdx: number = 0;
    for (let i = 1; i < lists.length; i++) {
      if (lists[i].size < lists[smallestIdx].size) {
        smallestIdx = i;
      }
    }
    const candidates: RankableHit[] = [];
    lists[smallestIdx].forEach((tf0: FieldTf, docId: number) => {
      void tf0;
      const perToken: Map<string, FieldTf> = new Map<string, FieldTf>();
      for (let i = 0; i < queryTokens.length; i++) {
        const tf: FieldTf | undefined = lists[i].get(docId);
        if (tf === undefined) {
          return;
        }
        perToken.set(queryTokens[i], tf);
      }
      const outcome = scoreDoc(queryTokens, perToken);
      if (!outcome.matched) {
        return;
      }
      const doc: IndexedDoc | undefined = this.byId.get(docId);
      if (doc === undefined) {
        return;
      }
      const h: RankableHit = new RankableHit();
      h.docId = docId;
      h.score = outcome.score;
      h.mtimeMs = doc.mtimeMs;
      h.path = doc.path;
      h.matchedFields = outcome.matchedFields;
      candidates.push(h);
    });
    const sorted: RankableHit[] = sortHits(candidates);
    const n: number = Math.min(limit, sorted.length);
    for (let i = 0; i < n; i++) {
      const hit: AiSummaryIndexHit = new AiSummaryIndexHit();
      hit.docId = sorted[i].docId;
      hit.score = sorted[i].score;
      hit.matchedFields = sorted[i].matchedFields;
      out.push(hit);
    }
    return out;
  }

  /** 按文档重建索引（离线校验 / 小规模场景） */
  rebuild(docs: AiSummaryDoc[], indexBullets: boolean = true): void {
    this.clear();
    for (let i = 0; i < docs.length; i++) {
      this.add(docs[i], indexBullets);
    }
  }

  /** 某文档各 token 的字段词频（测试对比倒排桶用） */
  tokensOf(docId: number): Map<string, FieldTf> | null {
    const m: Map<string, FieldTf> | undefined = this.docTokens.get(docId);
    return m === undefined ? null : m;
  }

  /** 调试：按 matchedFields 补全（与 IndexHit 同源） */
  static fieldsFor(tf: FieldTf): string[] {
    return matchedFieldsFromTf(tf);
  }
}
