/**
 * AI 摘要：模型输出解析、契约校验、幻觉防护、证据摘录与抽取式降级（设计方案 §3.5 / §3.6）
 * ------------------------------------------------------------------
 * 全部为纯函数：
 * - parseSummaryOutput：严格 JSON 契约（字段齐全、类型正确、无多余字段、无 URL / 代码块）；
 * - validateSummary：长度 / 语言 / 关键词必须命中原文 / 数字一致 / 实体不新增 / 去重；
 * - assembleEvidence：为每条要点在原文里找最长公共子串并摘出 ≤120 字原句；无依据的要点丢弃；
 * - buildExtractiveSummary：模型不可用或校验失败且开启降级时的确定性摘要。
 */
import {
  AI_BULLET_MAX_CHARS,
  AI_BULLET_MAX_COUNT,
  AI_EVIDENCE_MAX_CHARS,
  AI_EVIDENCE_MAX_COUNT,
  AI_KEYWORD_MAX_CHARS,
  AI_KEYWORD_MAX_COUNT,
  AI_ONE_LINE_MAX_CHARS
} from './AiSummaryLimits';
import { EvidenceItem, SummaryContent } from './AiSummaryModels';
import { clipText, collapseSpaces, trimSummary } from './AiSummaryPrompt';
import { TextChunk } from './AiSummaryChunker';
import { tokenizeUnique } from './AiSummaryTokenizer';

/** 证据最少需命中的连续字符数（不足即认为该要点无原文依据） */
export const MIN_EVIDENCE_MATCH: number = 4;

export class ParseResult {
  ok: boolean = false;
  error: string = '';
  content: SummaryContent | null = null;
}

const ALLOWED_FIELDS: string[] = ['oneLine', 'bullets', 'keywords', 'lang'];
const URL_PATTERN: RegExp = /(https?:\/\/|ftp:\/\/|www\.)/i;

function hasCodeBlock(text: string): boolean {
  return text.indexOf('```') >= 0;
}

/** 严格解析模型输出为摘要契约（接受对象，越权字段 / 类型错误 / URL / 代码块一律拒绝） */
export function parseSummaryOutput(text: string): ParseResult {
  const out: ParseResult = new ParseResult();
  if (typeof text !== 'string') {
    out.error = 'EMPTY';
    return out;
  }
  const raw: string = text.trim();
  if (raw.length === 0) {
    out.error = 'EMPTY';
    return out;
  }
  if (hasCodeBlock(raw)) {
    out.error = 'CODE_BLOCK';
    return out;
  }
  if (URL_PATTERN.test(raw)) {
    out.error = 'URL';
    return out;
  }
  let parsed: Object | null = null;
  try {
    parsed = JSON.parse(raw) as Object;
  } catch (err) {
    out.error = 'JSON';
    return out;
  }
  if (parsed === null || typeof parsed !== 'object' || Array.isArray(parsed)) {
    out.error = 'NOT_OBJECT';
    return out;
  }
  const rec: Record<string, Object> = parsed as Record<string, Object>;
  const keys: string[] = Object.keys(rec);
  for (let i = 0; i < keys.length; i++) {
    if (ALLOWED_FIELDS.indexOf(keys[i]) < 0) {
      out.error = 'EXTRA_FIELD';
      return out;
    }
  }
  const oneLineVal: Object | undefined = rec['oneLine'];
  const bulletsVal: Object | undefined = rec['bullets'];
  const keywordsVal: Object | undefined = rec['keywords'];
  const langVal: Object | undefined = rec['lang'];
  if (typeof oneLineVal !== 'string' || !Array.isArray(bulletsVal) || !Array.isArray(keywordsVal) ||
    typeof langVal !== 'string') {
    out.error = 'SCHEMA';
    return out;
  }
  const bulletsRaw: Object[] = bulletsVal as Object[];
  const keywordsRaw: Object[] = keywordsVal as Object[];
  const bullets: string[] = [];
  for (let i = 0; i < bulletsRaw.length; i++) {
    if (typeof bulletsRaw[i] !== 'string') {
      out.error = 'SCHEMA';
      return out;
    }
    bullets.push(bulletsRaw[i] as string);
  }
  const keywords: string[] = [];
  for (let i = 0; i < keywordsRaw.length; i++) {
    if (typeof keywordsRaw[i] !== 'string') {
      out.error = 'SCHEMA';
      return out;
    }
    keywords.push(keywordsRaw[i] as string);
  }
  const content: SummaryContent = new SummaryContent();
  content.oneLine = oneLineVal as string;
  content.bullets = bullets;
  content.keywords = keywords;
  content.lang = langVal as string;
  out.ok = true;
  out.content = content;
  return out;
}

export class ValidationResult {
  ok: boolean = false;
  error: string = '';
  content: SummaryContent | null = null;
  droppedBullets: number = 0;
  droppedKeywords: number = 0;
  reasons: string[] = [];
}

// ---------- 数字一致性 ----------

/** 提取文本中的数字串（支持千分位与小数点、百分号），归一化为去逗号、去 % 的形式 */
export function extractNumbers(text: string): string[] {
  const out: string[] = [];
  const re: RegExp = /\d+(?:[.,]\d+)*%?/g;
  let m: RegExpExecArray | null = re.exec(text);
  while (m !== null) {
    let s: string = m[0];
    if (s.charAt(s.length - 1) === '%') {
      s = s.slice(0, s.length - 1);
    }
    s = s.replace(/,/g, '');
    out.push(s);
    m = re.exec(text);
  }
  return out;
}

function numberSetOf(text: string): Set<string> {
  const set: Set<string> = new Set<string>();
  const nums: string[] = extractNumbers(text);
  for (let i = 0; i < nums.length; i++) {
    set.add(nums[i]);
  }
  return set;
}

function numbersSupported(text: string, sourceNumbers: Set<string>): boolean {
  const nums: string[] = extractNumbers(text);
  for (let i = 0; i < nums.length; i++) {
    if (!sourceNumbers.has(nums[i])) {
      return false;
    }
  }
  return true;
}

// ---------- 实体不新增 ----------

/** 提取必须能在原文找到的实体：引号 / 书名号 / 反引号内片段 + CamelCase / 全大写标识符 */
export function extractEntities(text: string): string[] {
  const out: string[] = [];
  const quoted: RegExp = /「([^」]{1,40})」|『([^』]{1,40})』|《([^》]{1,40})》|“([^”]{1,40})”|"([^"]{1,40})"|`([^`]{1,40})`/g;
  let m: RegExpExecArray | null = quoted.exec(text);
  while (m !== null) {
    for (let i = 1; i < m.length; i++) {
      if (m[i] !== undefined && m[i].length > 0) {
        out.push(m[i]);
        break;
      }
    }
    m = quoted.exec(text);
  }
  const ident: RegExp = /[A-Za-z][A-Za-z0-9._-]{1,}/g;
  let t: RegExpExecArray | null = ident.exec(text);
  while (t !== null) {
    const tok: string = t[0];
    const isUpper: boolean = tok.length >= 2 && tok === tok.toUpperCase() && /[A-Z]/.test(tok);
    const isCamel: boolean = /[a-z]/.test(tok) && /[A-Z]/.test(tok.substring(1));
    if (isUpper || isCamel) {
      out.push(tok);
    }
    t = ident.exec(text);
  }
  return out;
}

function containsInsensitive(haystackLower: string, needle: string): boolean {
  const n: string = needle.trim().toLowerCase();
  if (n.length === 0) {
    return true;
  }
  return haystackLower.indexOf(n) >= 0;
}

function entitiesSupported(text: string, sourceLower: string): boolean {
  const ents: string[] = extractEntities(text);
  for (let i = 0; i < ents.length; i++) {
    if (!containsInsensitive(sourceLower, ents[i])) {
      return false;
    }
  }
  return true;
}

function hasCjk(text: string): boolean {
  return /[\u4e00-\u9fff]/.test(text);
}

function hasLatinWord(text: string): boolean {
  return /[A-Za-z]{2,}/.test(text);
}

function containsUrlOrBlock(text: string): boolean {
  return URL_PATTERN.test(text) || hasCodeBlock(text);
}

/**
 * 契约校验与幻觉防护（设计方案 §3.5）。
 * 顺序：裁剪 → 非空 → 语言 → 越权输出 → 数字一致 → 实体不新增 → 关键词命中 → 条数下限。
 * oneLine 任一项不过 → 失败；bullet 任一项不过 → 丢弃该条（计入 droppedBullets）。
 */
export function validateSummary(input: SummaryContent, sourceText: string): ValidationResult {
  const out: ValidationResult = new ValidationResult();
  const src: string = typeof sourceText === 'string' ? sourceText : '';
  const srcLower: string = src.toLowerCase();
  const srcNumbers: Set<string> = numberSetOf(src);
  const base: SummaryContent = trimSummary(input);

  if (base.oneLine.length === 0) {
    out.error = 'EMPTY_ONE_LINE';
    out.reasons.push('EMPTY_ONE_LINE');
    return out;
  }
  if (hasCjk(src) && !hasCjk(base.oneLine)) {
    out.error = 'LANG';
    out.reasons.push('LANG');
    return out;
  }
  // 越权输出：URL / 代码块
  if (containsUrlOrBlock(base.oneLine)) {
    out.error = 'URL';
    out.reasons.push('ONE_LINE_URL');
    return out;
  }
  // 数字一致性：oneLine 出现原文没有的数字 → 失败
  if (!numbersSupported(base.oneLine, srcNumbers)) {
    out.error = 'NUMBER';
    out.reasons.push('ONE_LINE_NUMBER');
    return out;
  }
  if (!entitiesSupported(base.oneLine, srcLower)) {
    out.error = 'ENTITY';
    out.reasons.push('ONE_LINE_ENTITY');
    return out;
  }
  // 关键词：必须命中原文；全部落空 → 失败
  const keptKeywords: string[] = [];
  for (let i = 0; i < base.keywords.length; i++) {
    const k: string = base.keywords[i];
    if (containsInsensitive(srcLower, k)) {
      keptKeywords.push(k);
    } else {
      out.droppedKeywords += 1;
      out.reasons.push('KEYWORD_DROPPED');
    }
  }
  if (keptKeywords.length === 0) {
    out.error = 'KEYWORDS_UNSUPPORTED';
    out.reasons.push('KEYWORDS_UNSUPPORTED');
    return out;
  }
  // 要点逐条校验：不通过则丢弃
  const keptBullets: string[] = [];
  for (let i = 0; i < base.bullets.length; i++) {
    const b: string = base.bullets[i];
    if (containsUrlOrBlock(b)) {
      out.droppedBullets += 1;
      out.reasons.push('BULLET_URL');
      continue;
    }
    if (!numbersSupported(b, srcNumbers)) {
      out.droppedBullets += 1;
      out.reasons.push('BULLET_NUMBER');
      continue;
    }
    if (!entitiesSupported(b, srcLower)) {
      out.droppedBullets += 1;
      out.reasons.push('BULLET_ENTITY');
      continue;
    }
    keptBullets.push(b);
  }
  if (keptBullets.length === 0) {
    out.error = 'NO_BULLETS';
    out.reasons.push('NO_BULLETS');
    return out;
  }
  const cleaned: SummaryContent = new SummaryContent();
  cleaned.oneLine = clipText(collapseSpaces(base.oneLine), AI_ONE_LINE_MAX_CHARS);
  cleaned.bullets = keptBullets.slice(0, AI_BULLET_MAX_COUNT);
  cleaned.keywords = keptKeywords.slice(0, AI_KEYWORD_MAX_COUNT);
  // 语言字段：源文只有中文则强制 zh；源文无中文而模型标 zh 时回落 mixed
  const srcZh: boolean = hasCjk(src);
  const srcEn: boolean = hasLatinWord(src);
  if (srcZh && !srcEn) {
    cleaned.lang = 'zh';
  } else if (srcZh && srcEn) {
    cleaned.lang = base.lang === 'en' ? 'mixed' : (base.lang === 'zh' ? 'zh' : 'mixed');
  } else {
    cleaned.lang = base.lang === 'zh' ? 'mixed' : (base.lang === 'en' ? 'en' : 'mixed');
  }
  out.ok = true;
  out.content = cleaned;
  return out;
}

// ---------- 证据摘录 ----------

export class EvidenceResult {
  evidence: EvidenceItem[] = [];
  /** 找到依据的要点（保持原顺序与原文） */
  keptBullets: string[] = [];
  /** 因无依据被丢弃的要点数 */
  dropped: number = 0;
}

class MatchSpan {
  len: number = 0;
  pos: number = 0;
}

/** 在 haystackLower 中找 needleLower 的最长公共子串（返回长度与起点；无则 len=0） */
function longestCommonSubstring(needleLower: string, haystackLower: string): MatchSpan {
  const span: MatchSpan = new MatchSpan();
  const n: number = needleLower.length;
  const h: number = haystackLower.length;
  if (n === 0 || h === 0) {
    return span;
  }
  let lo: number = 1;
  let hi: number = Math.min(n, h);
  while (lo <= hi) {
    const mid: number = (lo + hi) >> 1;
    let found: number = -1;
    for (let start = 0; start + mid <= n; start++) {
      const piece: string = needleLower.substring(start, start + mid);
      const idx: number = haystackLower.indexOf(piece);
      if (idx >= 0) {
        found = idx;
        break;
      }
    }
    if (found >= 0) {
      span.len = mid;
      span.pos = found;
      lo = mid + 1;
    } else {
      hi = mid - 1;
    }
  }
  return span;
}

const SENTENCE_BREAKS: string = '。！？!?；;\n';

function isBreakChar(ch: string): boolean {
  return SENTENCE_BREAKS.indexOf(ch) >= 0 || ch === '.';
}

/** 取包含 [pos, pos+len) 的最长原句（≤ maxChars，超出时以命中点为中心开窗） */
function quoteAround(chunkText: string, pos: number, len: number, maxChars: number): string {
  let s: number = pos;
  while (s > 0 && !isBreakChar(chunkText.charAt(s - 1))) {
    s -= 1;
  }
  let e: number = pos + len;
  while (e < chunkText.length && !isBreakChar(chunkText.charAt(e)) && e - s <= maxChars) {
    e += 1;
  }
  let quote: string = chunkText.substring(s, e).replace(/\s+/g, ' ').trim();
  if (quote.length > maxChars) {
    const center: number = pos - s;
    let start: number = center - Math.floor((maxChars - len) / 2);
    if (start < 0) {
      start = 0;
    }
    const maxStart: number = Math.max(0, quote.length - maxChars);
    if (start > maxStart) {
      start = maxStart;
    }
    quote = quote.substring(start, start + maxChars).trim();
  }
  return quote;
}

/**
 * 为每条要点在原文块中找依据：命中长度不足 MIN_EVIDENCE_MATCH（或要点短于 4 字时不足其全串）视为无依据丢弃。
 * 证据最多 maxItems 条（按要点顺序取前 N 条有依据的），但 keptBullets 保留全部有依据的要点。
 */
export function assembleEvidence(bullets: string[], chunks: TextChunk[],
  maxItems: number = AI_EVIDENCE_MAX_COUNT, maxChars: number = AI_EVIDENCE_MAX_CHARS): EvidenceResult {
  const out: EvidenceResult = new EvidenceResult();
  const lowerChunks: string[] = [];
  for (let i = 0; i < chunks.length; i++) {
    const ct: string = chunks[i].text;
    lowerChunks.push(ct.toLowerCase());
  }
  const seenQuotes: Set<string> = new Set<string>();
  for (let i = 0; i < bullets.length; i++) {
    const b: string = bullets[i];
    const lowerB: string = b.toLowerCase();
    if (lowerB.trim().length === 0) {
      out.dropped += 1;
      continue;
    }
    const need: number = Math.min(MIN_EVIDENCE_MATCH, lowerB.length);
    let bestLen: number = 0;
    let bestPos: number = 0;
    let bestChunk: number = -1;
    for (let c = 0; c < chunks.length; c++) {
      const span: MatchSpan = longestCommonSubstring(lowerB, lowerChunks[c]);
      if (span.len > bestLen) {
        bestLen = span.len;
        bestPos = span.pos;
        bestChunk = c;
      }
    }
    if (bestChunk < 0 || bestLen < need) {
      out.dropped += 1;
      continue;
    }
    out.keptBullets.push(b);
    if (out.evidence.length >= maxItems) {
      continue;
    }
    const chunk: TextChunk = chunks[bestChunk];
    const chunkText: string = chunk.text;
    const quote: string = quoteAround(chunkText, bestPos, bestLen, maxChars);
    if (quote.length === 0 || seenQuotes.has(quote)) {
      continue;
    }
    seenQuotes.add(quote);
    const item: EvidenceItem = new EvidenceItem();
    item.quote = quote;
    item.chunkIndex = chunk.index;
    item.start = chunk.start;
    item.end = chunk.start + chunkText.length;
    out.evidence.push(item);
  }
  return out;
}

// ---------- 抽取式降级 ----------

function splitSentences(text: string): string[] {
  const out: string[] = [];
  // 英文句点作句末（后接空白或结尾）时与中文句号等价；小数点（v1.4.2）不受影响
  const normalized: string = text.replace(/\.(\s|$)/g, '。$1');
  const parts: string[] = normalized.split(/[。！？!?\n]+/);
  for (let i = 0; i < parts.length; i++) {
    const s: string = collapseSpaces(parts[i]).replace(/^[#>*\-+•\d.、)\s]+/, '').trim();
    if (s.length > 0) {
      out.push(s);
    }
  }
  return out;
}

/**
 * 确定性抽取式摘要（模型不可用 / 校验失败且允许降级时）：
 * oneLine = 首句（≤60 字）；bullets = 随后 1–5 句（每句 ≤50 字）；keywords = 原文高频词（≤8）。
 * 生成器标记由调用方置为 EXTRACTIVE，界面展示为「规则摘要」。
 */
export function buildExtractiveSummary(title: string, text: string): SummaryContent {
  const out: SummaryContent = new SummaryContent();
  const src: string = typeof text === 'string' ? text : '';
  const sentences: string[] = splitSentences(src);
  let first: string = sentences.length > 0 ? sentences[0] : collapseSpaces(title);
  first = clipText(first, AI_ONE_LINE_MAX_CHARS);
  out.oneLine = first;
  const bullets: string[] = [];
  for (let i = 1; i < sentences.length && bullets.length < AI_BULLET_MAX_COUNT; i++) {
    const s: string = clipText(sentences[i], AI_BULLET_MAX_CHARS);
    if (s.length < 4 || s.toLowerCase() === first.toLowerCase()) {
      continue;
    }
    bullets.push(s);
  }
  if (bullets.length === 0 && sentences.length > 0) {
    // 极短文件：至少保留一条要点（即使与首句相同也允许，避免空摘要）
    bullets.push(clipText(sentences[0], AI_BULLET_MAX_CHARS));
  }
  out.bullets = bullets;
  const freq: Map<string, number> = new Map<string, number>();
  const order: string[] = [];
  const tokens: string[] = tokenizeUnique(src);
  for (let i = 0; i < tokens.length; i++) {
    const tk: string = tokens[i];
    if (tk.length < 2 || tk.length > AI_KEYWORD_MAX_CHARS) {
      continue;
    }
    const prev: number | undefined = freq.get(tk);
    if (prev === undefined) {
      order.push(tk);
      freq.set(tk, 1);
    } else {
      freq.set(tk, prev + 1);
    }
  }
  const ranked: string[] = order.slice();
  ranked.sort((a: string, b: string): number => {
    const va: number | undefined = freq.get(a);
    const vb: number | undefined = freq.get(b);
    const ca: number = va === undefined ? 0 : va;
    const cb: number = vb === undefined ? 0 : vb;
    if (cb !== ca) {
      return cb - ca;
    }
    return order.indexOf(a) - order.indexOf(b);
  });
  out.keywords = ranked.slice(0, AI_KEYWORD_MAX_COUNT);
  if (out.keywords.length === 0 && first.length > 0) {
    out.keywords.push(clipText(first, AI_KEYWORD_MAX_CHARS));
  }
  const zh: boolean = hasCjk(src);
  const en: boolean = hasLatinWord(src);
  out.lang = zh && en ? 'mixed' : (zh ? 'zh' : (en ? 'en' : 'mixed'));
  const trimmed: SummaryContent = trimSummary(out);
  if (trimmed.bullets.length === 0 && trimmed.oneLine.length > 0 && sentences.length > 0) {
    // trimSummary 会去掉与首句相同的要点；单句文件至少保留一条要点，避免空摘要
    trimmed.bullets.push(clipText(sentences[0], AI_BULLET_MAX_CHARS));
  }
  return trimmed;
}
