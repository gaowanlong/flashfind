import { HighlightRange, ParsedQuery, QueryTerm, QueryTermType, TextSegment } from './Models';

/** 提取需要高亮的正向文本子句（PLAIN / NAME / PATH） */
export function highlightTerms(parsed: ParsedQuery): string[] {
  const terms: string[] = [];
  for (let i = 0; i < parsed.terms.length; i++) {
    const term: QueryTerm = parsed.terms[i];
    if (term.negated || term.text.length === 0) {
      continue;
    }
    if (term.type === QueryTermType.PLAIN || term.type === QueryTermType.NAME || term.type === QueryTermType.PATH) {
      if (terms.indexOf(term.text) < 0) {
        terms.push(term.text);
      }
    }
  }
  return terms;
}

/** 找出一个文件名中所有命中词的位置（不区分大小写），并合并重叠/相邻区间 */
export function buildHighlightRanges(name: string, lowerTerms: string[]): HighlightRange[] {
  if (lowerTerms.length === 0 || name.length === 0) {
    return [];
  }
  const lowerName: string = name.toLowerCase();
  const raw: HighlightRange[] = [];
  for (let t = 0; t < lowerTerms.length; t++) {
    const term: string = lowerTerms[t];
    if (term.length === 0) {
      continue;
    }
    let from: number = 0;
    while (from <= lowerName.length - term.length) {
      const idx: number = lowerName.indexOf(term, from);
      if (idx < 0) {
        break;
      }
      raw.push(new HighlightRange(idx, idx + term.length));
      from = idx + Math.max(1, term.length);
    }
  }
  return mergeRanges(raw);
}

export function mergeRanges(ranges: HighlightRange[]): HighlightRange[] {
  if (ranges.length <= 1) {
    return ranges;
  }
  const sorted: HighlightRange[] = ranges.slice().sort((a: HighlightRange, b: HighlightRange) => {
    if (a.start !== b.start) {
      return a.start - b.start;
    }
    return a.end - b.end;
  });
  const merged: HighlightRange[] = [];
  let current: HighlightRange = new HighlightRange(sorted[0].start, sorted[0].end);
  for (let i = 1; i < sorted.length; i++) {
    const next: HighlightRange = sorted[i];
    if (next.start <= current.end) {
      current.end = Math.max(current.end, next.end);
    } else {
      merged.push(current);
      current = new HighlightRange(next.start, next.end);
    }
  }
  merged.push(current);
  return merged;
}

/** 把文件名切成「普通 / 高亮」片段，供 ArkUI 的 Text + Span 逐段着色 */
export function toTextSegments(text: string, ranges: HighlightRange[]): TextSegment[] {
  const segments: TextSegment[] = [];
  if (ranges.length === 0) {
    segments.push(new TextSegment(text, false));
    return segments;
  }
  let cursor: number = 0;
  for (let i = 0; i < ranges.length; i++) {
    const start: number = Math.max(0, Math.min(text.length, ranges[i].start));
    const end: number = Math.max(start, Math.min(text.length, ranges[i].end));
    if (start > cursor) {
      segments.push(new TextSegment(text.substring(cursor, start), false));
    }
    if (end > start) {
      segments.push(new TextSegment(text.substring(start, end), true));
    }
    cursor = end;
  }
  if (cursor < text.length) {
    segments.push(new TextSegment(text.substring(cursor), false));
  }
  return segments;
}
