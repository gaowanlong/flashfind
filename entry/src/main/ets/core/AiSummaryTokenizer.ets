/**
 * AI 摘要：分词（CJK 2-gram + ASCII / 数字词，长度 ≥ 2），分词结果服务于建索引与查询两端。
 * 纯函数，不依赖系统 Kit。
 */

/** NFKC + 小写归一（不含去空白：调用方按需要保留原文做包含判断） */
export function normalizeForMatch(text: string): string {
  if (typeof text !== 'string' || text.length === 0) {
    return '';
  }
  let s: string = text;
  if (typeof s.normalize === 'function') {
    s = s.normalize('NFKC');
  }
  return s.toLowerCase();
}

/** 空白折叠为单空格并 trim（用于大小写不敏感的子串包含判断） */
export function foldWhitespace(text: string): string {
  return text.replace(/\s+/g, ' ').trim();
}

export function isCjkChar(code: number): boolean {
  return (code >= 0x4e00 && code <= 0x9fff) || (code >= 0x3400 && code <= 0x4dbf) ||
    (code >= 0xf900 && code <= 0xfaff) || (code >= 0x3040 && code <= 0x30ff);
}

function isAsciiAlnum(code: number): boolean {
  return (code >= 0x30 && code <= 0x39) || (code >= 0x61 && code <= 0x7a) || (code >= 0x41 && code <= 0x5a);
}

/**
 * 切词：
 * - 连续 CJK 字符：长度 ≥ 2 时输出全部 2-gram（单字不建 posting）；长度为 1 不产出；
 * - 连续 ASCII 字母 / 数字：长度 ≥ 2 时整体作为 1 个词（小写）；
 * - 其余字符（标点、空白、下划线等）作为分隔符。
 * 返回含重复项的数组（词频统计用）；去重版本见 tokenizeUnique。
 */
export function tokenize(text: string): string[] {
  const norm: string = normalizeForMatch(text);
  const out: string[] = [];
  if (norm.length === 0) {
    return out;
  }
  let i: number = 0;
  while (i < norm.length) {
    const code: number = norm.charCodeAt(i);
    if (isCjkChar(code)) {
      let j: number = i + 1;
      while (j < norm.length && isCjkChar(norm.charCodeAt(j))) {
        j++;
      }
      const runLen: number = j - i;
      if (runLen >= 2) {
        for (let k = i; k + 1 < j; k++) {
          out.push(norm.substring(k, k + 2));
        }
      }
      i = j;
    } else if (isAsciiAlnum(code)) {
      let j: number = i + 1;
      while (j < norm.length && isAsciiAlnum(norm.charCodeAt(j))) {
        j++;
      }
      if (j - i >= 2) {
        out.push(norm.substring(i, j));
      }
      i = j;
    } else {
      i++;
    }
  }
  return out;
}

/** 去重并保持首次出现顺序 */
export function tokenizeUnique(text: string): string[] {
  const all: string[] = tokenize(text);
  return uniqueInOrder(all);
}

export function uniqueInOrder(items: string[]): string[] {
  const seen: Set<string> = new Set<string>();
  const out: string[] = [];
  for (let i = 0; i < items.length; i++) {
    const t: string = items[i];
    if (!seen.has(t)) {
      seen.add(t);
      out.push(t);
    }
  }
  return out;
}

/** 查询分词：空白分隔的多段分别切词后去重；短于 2 字符（如单个汉字 / 单字母）不产出 token */
export function queryTokens(query: string): string[] {
  if (typeof query !== 'string') {
    return [];
  }
  return tokenizeUnique(query);
}

/** 文本是否包含任意可检索 token（用于判定「查询词过短」而非「无匹配」） */
export function hasSearchableToken(query: string): boolean {
  return queryTokens(query).length > 0;
}
