/**
 * AI 摘要：分块（纯函数，设计方案 §3.2）
 * ------------------------------------------------------------------
 * - 每块目标 ≤ 768 token（粗估：CJK 0.7 token/字、ASCII 0.3 token/字符，保守系数 0.8）；
 * - 切断顺序：段落 → 句子（。！？.!?）→ 空白 → 硬切；
 * - 块间重叠 ≤ 64 token；最多取 3 块（开头 2 块 + 结尾抽样 1 块），超出截断；
 * - 每个 chunk 的 [start, end) 偏移指向原文，text === original.slice(start, end)。
 */
import { isCjkChar } from './AiSummaryTokenizer';
import {
  AI_CHUNK_MAX_COUNT,
  AI_CHUNK_OVERLAP_TOKENS,
  AI_CHUNK_TARGET_TOKENS
} from './AiSummaryLimits';

export class TextChunk {
  index: number = 0;
  start: number = 0;
  end: number = 0;
  text: string = '';
}

export class ChunkResult {
  chunks: TextChunk[] = [];
  truncated: boolean = false;
  coveredChars: number = 0;
  totalChars: number = 0;
}

/** 估算 token 数（粗估 + 保守系数 0.8） */
export function estimateTokens(text: string): number {
  if (typeof text !== 'string' || text.length === 0) {
    return 0;
  }
  let cjk: number = 0;
  let other: number = 0;
  for (let i = 0; i < text.length; i++) {
    if (isCjkChar(text.charCodeAt(i))) {
      cjk++;
    } else {
      other++;
    }
  }
  const raw: number = cjk * 0.7 + other * 0.3;
  return Math.ceil(raw / 0.8);
}

class Span {
  start: number = 0;
  end: number = 0;

  constructor(start: number = 0, end: number = 0) {
    this.start = start;
    this.end = end;
  }
}

function isSpaceCode(code: number): boolean {
  return code === 32 || code === 9 || code === 10 || code === 13 || code === 0x3000;
}

function trimSpan(text: string, start: number, end: number): Span {
  let s: number = start;
  let e: number = end;
  while (s < e && isSpaceCode(text.charCodeAt(s))) {
    s++;
  }
  while (e > s && isSpaceCode(text.charCodeAt(e - 1))) {
    e--;
  }
  return new Span(s, e);
}

function splitParagraphs(text: string): Span[] {
  const spans: Span[] = [];
  const n: number = text.length;
  let i: number = 0;
  let paraStart: number = 0;
  while (i < n) {
    // 找到一行结束
    let j: number = i;
    while (j < n && text.charCodeAt(j) !== 10) {
      j++;
    }
    const line: string = text.substring(i, j).trim();
    if (line.length === 0) {
      if (i > paraStart) {
        const sp: Span = trimSpan(text, paraStart, i);
        if (sp.end > sp.start) {
          spans.push(sp);
        }
      }
      paraStart = j + 1;
    }
    i = j + 1;
  }
  if (paraStart < n) {
    const sp: Span = trimSpan(text, paraStart, n);
    if (sp.end > sp.start) {
      spans.push(sp);
    }
  }
  return spans;
}

function isSentenceEnd(text: string, idx: number): boolean {
  const code: number = text.charCodeAt(idx);
  if (code === 0x3002 || code === 0xff01 || code === 0xff1f || code === 0x21 || code === 0x3f) {
    return true; // 。！？!?
  }
  if (code === 0x2e) { // '.'
    const next: number = idx + 1 < text.length ? text.charCodeAt(idx + 1) : 0;
    return next === 0 || next === 32 || next === 10 || next === 13 || next === 9;
  }
  return false;
}

function splitSentences(text: string, span: Span): Span[] {
  const spans: Span[] = [];
  let segStart: number = span.start;
  let i: number = span.start;
  while (i < span.end) {
    if (isSentenceEnd(text, i)) {
      let j: number = i + 1;
      // 连续标点与右引号 / 右括号并入当前句
      while (j < span.end) {
        const c: number = text.charCodeAt(j);
        if (isSentenceEnd(text, j) || c === 0x300d || c === 0x300f || c === 0x201d || c === 0x27 ||
          c === 0x29 || c === 0x5d) {
          j++;
        } else {
          break;
        }
      }
      const sp: Span = trimSpan(text, segStart, j);
      if (sp.end > sp.start) {
        spans.push(sp);
      }
      segStart = j;
      i = j;
    } else {
      i++;
    }
  }
  if (segStart < span.end) {
    const sp: Span = trimSpan(text, segStart, span.end);
    if (sp.end > sp.start) {
      spans.push(sp);
    }
  }
  return spans;
}

function splitByWhitespace(text: string, span: Span): Span[] {
  const spans: Span[] = [];
  let i: number = span.start;
  while (i < span.end) {
    while (i < span.end && isSpaceCode(text.charCodeAt(i))) {
      i++;
    }
    let j: number = i;
    while (j < span.end && !isSpaceCode(text.charCodeAt(j))) {
      j++;
    }
    if (j > i) {
      spans.push(new Span(i, j));
    }
    i = j;
  }
  return spans;
}

/** 在 [start, end) 内按 token 预算二分出最大可容纳的前缀终点 */
function fitPrefix(text: string, start: number, end: number, maxTokens: number): number {
  let lo: number = start + 1;
  let hi: number = end;
  let best: number = start + 1;
  while (lo <= hi) {
    const mid: number = Math.floor((lo + hi) / 2);
    if (estimateTokens(text.substring(start, mid)) <= maxTokens) {
      best = mid;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return best;
}

/** 把单个超长段落切到 ≤ target token 的单元（句子 → 空白 → 硬切） */
function breakLongSpan(text: string, span: Span, target: number, out: Span[]): void {
  if (estimateTokens(text.substring(span.start, span.end)) <= target) {
    out.push(span);
    return;
  }
  const sentences: Span[] = splitSentences(text, span);
  for (let i = 0; i < sentences.length; i++) {
    const s: Span = sentences[i];
    if (estimateTokens(text.substring(s.start, s.end)) <= target) {
      out.push(s);
      continue;
    }
    const words: Span[] = splitByWhitespace(text, s);
    // 句子可能是无明显空白的长串（中文）：逐词累加，超限时硬切
    let cursor: number = s.start;
    while (cursor < s.end) {
      const remainingTokens: number = estimateTokens(text.substring(cursor, s.end));
      if (remainingTokens <= target) {
        const tail: Span = trimSpan(text, cursor, s.end);
        if (tail.end > tail.start) {
          out.push(tail);
        }
        break;
      }
      const cut: number = fitPrefix(text, cursor, s.end, target);
      const piece: Span = trimSpan(text, cursor, cut);
      if (piece.end > piece.start) {
        out.push(piece);
      }
      cursor = cut;
    }
    void words;
  }
}

function buildCoveredSpans(text: string, target: number): Span[] {
  const paragraphs: Span[] = splitParagraphs(text);
  const units: Span[] = [];
  for (let i = 0; i < paragraphs.length; i++) {
    breakLongSpan(text, paragraphs[i], target, units);
  }
  return units;
}

/**
 * 把文本切成 1..AI_CHUNK_MAX_COUNT 个块。
 * 超长文本（超过 maxCount 块）保留前两块与最后一块（“结尾抽样”），其余丢弃并置 truncated=true。
 */
export function chunkText(text: string, targetTokens: number = AI_CHUNK_TARGET_TOKENS,
  maxChunks: number = AI_CHUNK_MAX_COUNT, overlapTokens: number = AI_CHUNK_OVERLAP_TOKENS): ChunkResult {
  const out: ChunkResult = new ChunkResult();
  if (typeof text !== 'string' || text.length === 0) {
    return out;
  }
  out.totalChars = text.length;
  const units: Span[] = buildCoveredSpans(text, targetTokens);
  if (units.length === 0) {
    return out;
  }
  const all: Span[] = [];
  let curStartUnit: number = 0;
  let curEndUnit: number = 0;
  let curTokens: number = 0;
  let i: number = 0;
  while (i < units.length) {
    const u: Span = units[i];
    const ut: number = estimateTokens(text.substring(u.start, u.end));
    if (curTokens === 0) {
      curStartUnit = i;
      curEndUnit = i;
      curTokens = ut;
      i++;
      continue;
    }
    if (curTokens + ut <= targetTokens) {
      curEndUnit = i;
      curTokens += ut;
      i++;
      continue;
    }
    // 当前块已满：落盘（记录单元区间），再以「尾部重叠 + 新单元」开下一块
    all.push(new Span(units[curStartUnit].start, units[curEndUnit].end));
    let tailTokens: number = 0;
    let newStartUnit: number = i;
    // 尽量向前包含若干尾部单元作为重叠（仅当不与新单元一起超出预算）
    let overlapAdded: number = 0;
    let k: number = curEndUnit;
    while (k > curStartUnit && tailTokens <= overlapTokens) {
      const t: number = estimateTokens(text.substring(units[k].start, units[k].end));
      if (tailTokens + t > overlapTokens || tailTokens + t + ut > targetTokens) {
        break;
      }
      tailTokens += t;
      overlapAdded++;
      newStartUnit = k;
      k--;
    }
    void overlapAdded;
    curStartUnit = newStartUnit;
    curEndUnit = i;
    curTokens = tailTokens + ut;
    i++;
  }
  if (curTokens > 0 && curEndUnit >= curStartUnit) {
    const last: Span = new Span(units[curStartUnit].start, units[curEndUnit].end);
    if (all.length === 0 || all[all.length - 1].end < last.end ||
      all[all.length - 1].start !== last.start) {
      all.push(last);
    }
  }
  if (all.length === 0) {
    return out;
  }
  // 超过 maxChunks：取前 (maxChunks - 1) 块 + 最后一块
  let selected: Span[] = all;
  if (all.length > maxChunks) {
    selected = [];
    const headCount: number = Math.max(0, maxChunks - 1);
    for (let h = 0; h < headCount; h++) {
      selected.push(all[h]);
    }
    selected.push(all[all.length - 1]);
  }
  let covered: number = 0;
  for (let c = 0; c < selected.length; c++) {
    const sp: Span = selected[c];
    const chunk: TextChunk = new TextChunk();
    chunk.index = c;
    chunk.start = sp.start;
    chunk.end = sp.end;
    chunk.text = text.substring(sp.start, sp.end);
    out.chunks.push(chunk);
    covered += sp.end - sp.start;
  }
  out.coveredChars = covered;
  out.truncated = all.length > maxChunks || covered < text.length;
  return out;
}
