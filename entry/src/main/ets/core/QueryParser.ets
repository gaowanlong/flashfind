import {
  FileKind,
  MS_PER_DAY,
  ParsedQuery,
  QueryTerm,
  QueryTermType,
  SizeFilter,
  TimeFilter
} from './Models';

const KB: number = 1024;
const MB: number = 1024 * 1024;
const GB: number = 1024 * 1024 * 1024;
const TB: number = 1024 * 1024 * 1024 * 1024;

export class TokenizeResult {
  tokens: string[] = [];
  unclosedQuote: boolean = false;
}

export class TimeBounds {
  startMs: number;
  endMs: number;

  constructor(startMs: number, endMs: number) {
    this.startMs = startMs;
    this.endMs = endMs;
  }
}

export class SizeBounds {
  minSize: number;
  maxSize: number;

  constructor(minSize: number, maxSize: number) {
    this.minSize = minSize;
    this.maxSize = maxSize;
  }
}

class SizeBound {
  ok: boolean = false;
  value: number = 0;
  op: string = '=';
}

export function startOfDayMs(ms: number): number {
  const d: Date = new Date(ms);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate(), 0, 0, 0, 0).getTime();
}

export function startOfNextDayMs(ms: number): number {
  const d: Date = new Date(ms);
  return new Date(d.getFullYear(), d.getMonth(), d.getDate() + 1, 0, 0, 0, 0).getTime();
}

export function startOfYearMs(ms: number): number {
  const d: Date = new Date(ms);
  return new Date(d.getFullYear(), 0, 1, 0, 0, 0, 0).getTime();
}

/** 解析 YYYY-MM-DD 为本地零点时间戳；非法日期返回 -1 */
export function parseDayStart(text: string): number {
  const m: RegExpMatchArray | null = text.trim().match(/^(\d{4})-(\d{1,2})-(\d{1,2})$/);
  if (m === null) {
    return -1;
  }
  const y: number = Number.parseInt(m[1], 10);
  const mon: number = Number.parseInt(m[2], 10);
  const day: number = Number.parseInt(m[3], 10);
  if (y < 1970 || y > 2200 || mon < 1 || mon > 12 || day < 1 || day > 31) {
    return -1;
  }
  const d: Date = new Date(y, mon - 1, day, 0, 0, 0, 0);
  if (d.getFullYear() !== y || d.getMonth() !== mon - 1 || d.getDate() !== day) {
    return -1;
  }
  return d.getTime();
}

function isSpace(ch: string): boolean {
  return ch === ' ' || ch === '\t' || ch === '\n' || ch === '\r' || ch === '\u3000';
}

/**
 * 引号内保留空格，引号本身不进入 token；未闭合引号会记录标记，由 parseQuery 给出提示。
 */
export function tokenizeQuery(raw: string): TokenizeResult {
  const result: TokenizeResult = new TokenizeResult();
  let current: string = '';
  let inQuote: boolean = false;
  for (let i = 0; i < raw.length; i++) {
    const ch: string = raw.charAt(i);
    if (ch === '"') {
      inQuote = !inQuote;
      continue;
    }
    if (!inQuote && isSpace(ch)) {
      if (current.length > 0) {
        result.tokens.push(current);
        current = '';
      }
    } else {
      current += ch;
    }
  }
  if (current.length > 0) {
    result.tokens.push(current);
  }
  result.unclosedQuote = inQuote;
  return result;
}

function kindFromToken(token: string): FileKind | undefined {
  const map: Map<string, FileKind> = new Map();
  const add: (names: string[], kind: FileKind) => void = (names: string[], kind: FileKind) => {
    names.forEach((n: string) => map.set(n, kind));
  };
  add(['folder', 'dir', 'directory', '文件夹', '目录'], FileKind.FOLDER);
  add(['doc', 'document', '文档', '文件'], FileKind.DOCUMENT);
  add(['image', 'img', 'picture', 'photo', '图片', '图像'], FileKind.IMAGE);
  add(['video', 'movie', '视频', '影片'], FileKind.VIDEO);
  add(['audio', 'music', 'sound', '音频', '音乐'], FileKind.AUDIO);
  add(['archive', 'zip', '压缩包', '压缩文件'], FileKind.ARCHIVE);
  add(['code', 'source', '代码', '源码'], FileKind.CODE);
  add(['app', 'application', 'exe', '应用', '程序', '安装包'], FileKind.APP);
  add(['other', '其他', '其它'], FileKind.OTHER);
  return map.get(token.toLowerCase());
}

function parseSizeBound(raw: string): SizeBound {
  const out: SizeBound = new SizeBound();
  const m: RegExpMatchArray | null = raw.trim().toLowerCase()
    .match(/^(>=|<=|>|<|=)?\s*([0-9]+(?:\.[0-9]+)?)\s*(b|kb|k|mb|m|gb|g|tb|t)?$/);
  if (m === null) {
    return out;
  }
  out.op = m[1] === undefined ? '=' : m[1];
  const num: number = Number.parseFloat(m[2]);
  if (Number.isNaN(num) || num < 0) {
    return out;
  }
  const unit: string = m[3] === undefined ? 'b' : m[3];
  let multiplier: number = 1;
  if (unit === 'kb' || unit === 'k') {
    multiplier = KB;
  } else if (unit === 'mb' || unit === 'm') {
    multiplier = MB;
  } else if (unit === 'gb' || unit === 'g') {
    multiplier = GB;
  } else if (unit === 'tb' || unit === 't') {
    multiplier = TB;
  }
  out.value = Math.floor(num * multiplier);
  out.ok = true;
  return out;
}

/** 解析 size 子句；失败时写入 errors 并返回 null */
function buildSizeTerm(rest: string, negated: boolean, errors: string[]): QueryTerm | null {
  const spec: string = rest.trim().toLowerCase();
  const dotRange: string[] = spec.split('..');
  const term: QueryTerm = new QueryTerm(QueryTermType.SIZE, negated);
  if (dotRange.length === 2) {
    const low: SizeBound = parseSizeBound(dotRange[0]);
    const high: SizeBound = parseSizeBound(dotRange[1]);
    if (low.ok && high.ok && low.op === '=' && high.op === '=' && low.value <= high.value) {
      term.minSize = low.value;
      term.maxSize = high.value;
      return term;
    }
    errors.push(`无效的大小范围 "size:${rest}"，示例：size:1mb..100mb`);
    return null;
  }
  // 支持 10mb-100mb 这种连字符范围；单个比较式（>、<）不含连字符
  const hyphen: RegExpMatchArray | null = spec.match(/^(.+?)\s*-\s*(.+)$/);
  if (hyphen !== null) {
    const low: SizeBound = parseSizeBound(hyphen[1]);
    const high: SizeBound = parseSizeBound(hyphen[2]);
    if (low.ok && high.ok && low.op === '=' && high.op === '=' && low.value <= high.value) {
      term.minSize = low.value;
      term.maxSize = high.value;
      return term;
    }
  }
  const single: SizeBound = parseSizeBound(spec);
  if (!single.ok) {
    errors.push(`无效的大小筛选 "size:${rest}"，示例：size:>100mb、size:1mb..100mb`);
    return null;
  }
  if (single.op === '>') {
    term.minSize = single.value + 1;
    term.maxSize = -1;
  } else if (single.op === '>=') {
    term.minSize = single.value;
    term.maxSize = -1;
  } else if (single.op === '<') {
    if (single.value === 0) {
      term.minSize = 1;
      term.maxSize = 0;
    } else {
      term.minSize = -1;
      term.maxSize = single.value - 1;
    }
  } else if (single.op === '<=') {
    term.minSize = -1;
    term.maxSize = single.value;
  } else {
    term.minSize = single.value;
    term.maxSize = single.value;
  }
  return term;
}

function buildDateTerm(field: string, rest: string, negated: boolean, nowMs: number,
  errors: string[]): QueryTerm | null {
  const value: string = rest.trim().toLowerCase();
  const term: QueryTerm = new QueryTerm(QueryTermType.DATE, negated);
  if (field === 'after' || field === 'before') {
    const dayStart: number = parseDayStart(value);
    if (dayStart < 0) {
      errors.push(`无效的日期 "${field}:${rest}"，请使用 YYYY-MM-DD，例如 ${field}:2026-01-01`);
      return null;
    }
    if (field === 'after') {
      term.startMs = dayStart;
      term.endMs = -1;
    } else {
      term.startMs = 0;
      term.endMs = dayStart;
    }
    return term;
  }
  if (value === 'today' || value === '今天') {
    term.startMs = startOfDayMs(nowMs);
    term.endMs = startOfNextDayMs(nowMs);
    return term;
  }
  if (value === '7d' || value === 'week' || value === '近7天' || value === '一周') {
    term.startMs = nowMs - 7 * MS_PER_DAY;
    term.endMs = -1;
    return term;
  }
  if (value === '30d' || value === 'month' || value === '近30天' || value === '一月') {
    term.startMs = nowMs - 30 * MS_PER_DAY;
    term.endMs = -1;
    return term;
  }
  if (value === 'year' || value === '今年' || value === '本年') {
    term.startMs = startOfYearMs(nowMs);
    term.endMs = -1;
    return term;
  }
  const dayStart: number = parseDayStart(value);
  if (dayStart >= 0) {
    const day: Date = new Date(dayStart);
    term.startMs = dayStart;
    term.endMs = new Date(day.getFullYear(), day.getMonth(), day.getDate() + 1, 0, 0, 0, 0).getTime();
    return term;
  }
  errors.push(`无效的日期 "date:${rest}"，示例：date:today、date:7d、date:30d、date:year、date:2026-01-01`);
  return null;
}

/**
 * 解析 Everything 风格的查询串。
 * 支持：普通词（AND）、"带空格短语"、-否定词、name:、path:、ext:pdf,docx、kind:image、
 * size:>100mb、size:1mb..100mb、date:today|7d|30d|year|YYYY-MM-DD、after:/before:YYYY-MM-DD。
 * 无法识别的字段会作为普通词处理；字段值非法则忽略该子句并写入 errors 供界面提示。
 */
export function parseQuery(raw: string, nowMs: number): ParsedQuery {
  const parsed: ParsedQuery = new ParsedQuery();
  parsed.raw = raw;
  const tokenized: TokenizeResult = tokenizeQuery(raw);
  if (tokenized.unclosedQuote) {
    parsed.errors.push('引号未闭合，已按剩余内容继续搜索');
  }
  for (let i = 0; i < tokenized.tokens.length; i++) {
    let token: string = tokenized.tokens[i];
    let negated: boolean = false;
    if (token.length > 1 && token.startsWith('-')) {
      negated = true;
      token = token.substring(1);
    }
    if (token.length === 0) {
      continue;
    }
    const colon: number = token.indexOf(':');
    if (colon <= 0) {
      const plain: QueryTerm = new QueryTerm(QueryTermType.PLAIN, negated);
      plain.text = token.toLowerCase();
      parsed.terms.push(plain);
      continue;
    }
    const field: string = token.substring(0, colon).toLowerCase();
    const rest: string = token.substring(colon + 1).trim();
    if (field === 'name' || field === 'path') {
      if (rest.length === 0) {
        parsed.errors.push(`${field}: 后缺少关键词，已忽略`);
        continue;
      }
      const term: QueryTerm = new QueryTerm(field === 'name' ? QueryTermType.NAME : QueryTermType.PATH, negated);
      term.text = field === 'path' ? rest.replace(/\\/g, '/').toLowerCase() : rest.toLowerCase();
      parsed.terms.push(term);
    } else if (field === 'ext') {
      const rawValues: string[] = rest.split(/[,;]+/);
      const values: string[] = [];
      rawValues.forEach((v: string) => {
        let clean: string = v.trim().toLowerCase();
        if (clean.startsWith('.')) {
          clean = clean.substring(1);
        }
        if (clean.length === 0) {
          return;
        }
        if (/^[a-z0-9][a-z0-9_+-]*$/.test(clean)) {
          if (values.indexOf(clean) < 0) {
            values.push(clean);
          }
        } else {
          parsed.errors.push(`已忽略无效扩展名 "${v.trim()}"`);
        }
      });
      if (values.length === 0) {
        if (rest.length === 0) {
          parsed.errors.push('ext: 后需要扩展名，示例：ext:pdf,docx');
        }
        continue;
      }
      const term: QueryTerm = new QueryTerm(QueryTermType.EXT, negated);
      term.values = values;
      parsed.terms.push(term);
    } else if (field === 'kind') {
      const rawValues: string[] = rest.split(/[,;]+/);
      const kinds: FileKind[] = [];
      rawValues.forEach((v: string) => {
        const clean: string = v.trim().toLowerCase();
        if (clean.length === 0) {
          return;
        }
        const kind: FileKind | undefined = kindFromToken(clean);
        if (kind === undefined) {
          parsed.errors.push(`未知类型 "kind:${v.trim()}"，已忽略`);
        } else if (kinds.indexOf(kind) < 0) {
          kinds.push(kind);
        }
      });
      if (kinds.length === 0) {
        if (rest.length === 0) {
          parsed.errors.push('kind: 后需要类型，示例：kind:image,video 或 kind:文档');
        }
        continue;
      }
      const term: QueryTerm = new QueryTerm(QueryTermType.KIND, negated);
      term.kinds = kinds;
      parsed.terms.push(term);
    } else if (field === 'size') {
      const term: QueryTerm | null = buildSizeTerm(rest, negated, parsed.errors);
      if (term !== null) {
        parsed.terms.push(term);
      }
    } else if (field === 'date' || field === 'after' || field === 'before') {
      const term: QueryTerm | null = buildDateTerm(field, rest, negated, nowMs, parsed.errors);
      if (term !== null) {
        parsed.terms.push(term);
      }
    } else {
      // 未识别的前缀按普通文本搜索（例如 URL、时间 12:30）
      const plain: QueryTerm = new QueryTerm(QueryTermType.PLAIN, negated);
      plain.text = token.toLowerCase();
      parsed.terms.push(plain);
    }
  }
  return parsed;
}

/** 界面「时间」筛选项 → 时间范围；返回 null 表示不限 */
export function timeBoundsForFilter(filter: TimeFilter, nowMs: number): TimeBounds | null {
  switch (filter) {
    case TimeFilter.TODAY:
      return new TimeBounds(startOfDayMs(nowMs), startOfNextDayMs(nowMs));
    case TimeFilter.LAST_7_DAYS:
      return new TimeBounds(nowMs - 7 * MS_PER_DAY, -1);
    case TimeFilter.LAST_30_DAYS:
      return new TimeBounds(nowMs - 30 * MS_PER_DAY, -1);
    case TimeFilter.THIS_YEAR:
      return new TimeBounds(startOfYearMs(nowMs), -1);
    default:
      return null;
  }
}

/** 界面「大小」筛选项 → 闭区间 [min, max]；-1 表示无边界，null 表示不限 */
export function sizeBoundsForFilter(filter: SizeFilter): SizeBounds | null {
  switch (filter) {
    case SizeFilter.SMALL:
      return new SizeBounds(0, MB - 1);
    case SizeFilter.MEDIUM:
      return new SizeBounds(MB, 100 * MB - 1);
    case SizeFilter.LARGE:
      return new SizeBounds(100 * MB, GB - 1);
    case SizeFilter.HUGE:
      return new SizeBounds(GB, -1);
    default:
      return null;
  }
}
