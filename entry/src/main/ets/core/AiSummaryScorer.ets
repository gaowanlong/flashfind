/**
 * AI 摘要：字段词频统计与评分（纯函数，设计方案 §5.4 / §7.2）
 * ------------------------------------------------------------------
 * 索引字段及权重：oneLine 3.0 > keywords 2.5 > bullets 2.0；evidence 不进倒排。
 * 评分公式：对每个查询 token 累加 Σ_field weight_field × ln(1 + tf_field)，
 * 再乘覆盖率（命中 token 数 / 查询 token 总数）——AND 检索下覆盖率为 1，保留因子便于将来放宽为 OR。
 */
import { tokenize } from './AiSummaryTokenizer';

export const WEIGHT_ONE_LINE: number = 3.0;
export const WEIGHT_KEYWORDS: number = 2.5;
export const WEIGHT_BULLETS: number = 2.0;

/** 倒排桶里的字段编码（Codec / Buckets 共用） */
export const FIELD_KEYWORDS: number = 1;
export const FIELD_ONE_LINE: number = 2;
export const FIELD_BULLETS: number = 3;

/** 单文档在某 token 上各字段的词频 */
export class FieldTf {
  oneLine: number = 0;
  keywords: number = 0;
  bullets: number = 0;

  constructor(oneLine: number = 0, keywords: number = 0, bullets: number = 0) {
    this.oneLine = oneLine;
    this.keywords = keywords;
    this.bullets = bullets;
  }

  isEmpty(): boolean {
    return this.oneLine === 0 && this.keywords === 0 && this.bullets === 0;
  }
}

export class SummaryFields {
  oneLine: string = '';
  bullets: string[] = [];
  keywords: string[] = [];
}

export class TokenFieldCounts {
  token: string = '';
  tf: FieldTf = new FieldTf();
}

/** 统计摘要各字段的 token → 字段词频（仅含可索引字段） */
export function countSummaryTokens(oneLine: string, bullets: string[], keywords: string[],
  indexBullets: boolean = true): Map<string, FieldTf> {
  const counts: Map<string, FieldTf> = new Map<string, FieldTf>();
  const bump = (tokens: string[], field: number): void => {
    for (let i = 0; i < tokens.length; i++) {
      const t: string = tokens[i];
      let c: FieldTf | undefined = counts.get(t);
      if (c === undefined) {
        c = new FieldTf();
        counts.set(t, c);
      }
      if (field === FIELD_ONE_LINE) {
        c.oneLine++;
      } else if (field === FIELD_KEYWORDS) {
        c.keywords++;
      } else {
        c.bullets++;
      }
    }
  };
  bump(tokenize(oneLine), FIELD_ONE_LINE);
  if (keywords !== null && keywords !== undefined) {
    for (let i = 0; i < keywords.length; i++) {
      bump(tokenize(keywords[i]), FIELD_KEYWORDS);
    }
  }
  if (indexBullets && bullets !== null && bullets !== undefined) {
    for (let i = 0; i < bullets.length; i++) {
      bump(tokenize(bullets[i]), FIELD_BULLETS);
    }
  }
  return counts;
}

/** 单个 token 的字段加权贡献 */
export function tokenScore(tf: FieldTf): number {
  let s: number = 0;
  if (tf.oneLine > 0) {
    s += WEIGHT_ONE_LINE * Math.log(1 + tf.oneLine);
  }
  if (tf.keywords > 0) {
    s += WEIGHT_KEYWORDS * Math.log(1 + tf.keywords);
  }
  if (tf.bullets > 0) {
    s += WEIGHT_BULLETS * Math.log(1 + tf.bullets);
  }
  return s;
}

/** 命中字段列表（固定顺序：oneLine、bullets、keywords） */
export function matchedFieldsOf(tf: FieldTf): string[] {
  const fields: string[] = [];
  if (tf.oneLine > 0) {
    fields.push('oneLine');
  }
  if (tf.bullets > 0) {
    fields.push('bullets');
  }
  if (tf.keywords > 0) {
    fields.push('keywords');
  }
  return fields;
}

export class ScoreOutcome {
  matched: boolean = false;
  score: number = 0;
  matchedFields: string[] = [];
}

/**
 * 对一组查询 token 计算文档得分：任一 token 无命中即不匹配（AND 语义）。
 * perToken 为「该文档在各 token 上的 FieldTf」映射。
 */
export function scoreDoc(queryTokens: string[], perToken: Map<string, FieldTf>): ScoreOutcome {
  const out: ScoreOutcome = new ScoreOutcome();
  if (queryTokens.length === 0) {
    return out;
  }
  let sum: number = 0;
  let matchedCount: number = 0;
  let anyOneLine: boolean = false;
  let anyBullets: boolean = false;
  let anyKeywords: boolean = false;
  for (let i = 0; i < queryTokens.length; i++) {
    const tf: FieldTf | undefined = perToken.get(queryTokens[i]);
    if (tf === undefined || tf.isEmpty()) {
      return out;
    }
    matchedCount++;
    sum += tokenScore(tf);
    if (tf.oneLine > 0) {
      anyOneLine = true;
    }
    if (tf.bullets > 0) {
      anyBullets = true;
    }
    if (tf.keywords > 0) {
      anyKeywords = true;
    }
  }
  const coverage: number = matchedCount / queryTokens.length;
  out.matched = true;
  out.score = sum * coverage;
  if (anyOneLine) {
    out.matchedFields.push('oneLine');
  }
  if (anyBullets) {
    out.matchedFields.push('bullets');
  }
  if (anyKeywords) {
    out.matchedFields.push('keywords');
  }
  return out;
}

/** 可由 FieldTf 反推 matchedFields（倒排检索路径用） */
export function matchedFieldsFromTf(tf: FieldTf): string[] {
  const fields: string[] = [];
  if (tf.oneLine > 0) {
    fields.push('oneLine');
  }
  if (tf.bullets > 0) {
    fields.push('bullets');
  }
  if (tf.keywords > 0) {
    fields.push('keywords');
  }
  return fields;
}

export class RankableHit {
  docId: number = 0;
  score: number = 0;
  mtimeMs: number = 0;
  path: string = '';
  matchedFields: string[] = [];
}

/** 稳定排序：分数降序 → mtimeMs 降序 → path 升序 */
export function compareHits(a: RankableHit, b: RankableHit): number {
  if (a.score !== b.score) {
    return b.score - a.score;
  }
  if (a.mtimeMs !== b.mtimeMs) {
    return b.mtimeMs - a.mtimeMs;
  }
  if (a.path === b.path) {
    return a.docId - b.docId;
  }
  return a.path < b.path ? -1 : 1;
}

export function sortHits<T extends RankableHit>(hits: T[]): T[] {
  return hits.slice().sort(compareHits);
}
