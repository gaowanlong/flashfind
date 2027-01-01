/**
 * 闪搜 FlashFind · 核心数据模型
 *
 * 本目录（core/）只包含纯 ArkTS/TypeScript 逻辑，不依赖 ArkUI 或系统 Kit，
 * 因此既可以在鸿蒙端直接编译，也可以在 Node 中转译后做单元测试。
 */

import { SEARCH_LIMIT } from './Limits';

/** 文件类型；ANY 仅用于筛选项，不会出现在 FileRecord 中 */
export enum FileKind {
  ANY = 0,
  FOLDER = 1,
  DOCUMENT = 2,
  IMAGE = 3,
  VIDEO = 4,
  AUDIO = 5,
  ARCHIVE = 6,
  CODE = 7,
  APP = 8,
  OTHER = 9
}

export enum TimeFilter {
  ANY = 0,
  TODAY = 1,
  LAST_7_DAYS = 2,
  LAST_30_DAYS = 3,
  THIS_YEAR = 4
}

export enum SizeFilter {
  ANY = 0,
  SMALL = 1,
  MEDIUM = 2,
  LARGE = 3,
  HUGE = 4
}

export enum SortBy {
  RELEVANCE = 0,
  NAME = 1,
  MTIME = 2,
  SIZE = 3,
  KIND = 4
}

export enum QueryTermType {
  PLAIN = 0,
  NAME = 1,
  PATH = 2,
  EXT = 3,
  KIND = 4,
  SIZE = 5,
  DATE = 6
}

export enum RootStatus {
  EMPTY = 'empty',
  READY = 'ready',
  NEEDS_AUTH = 'needs_auth',
  UNAVAILABLE = 'unavailable'
}

export enum IssueCode {
  PERMISSION_DENIED = 'PERMISSION_DENIED',
  NOT_FOUND = 'NOT_FOUND',
  IO_ERROR = 'IO_ERROR',
  PERSIST_FAILED = 'PERSIST_FAILED',
  CACHE_CORRUPTED = 'CACHE_CORRUPTED',
  CACHE_REPAIRED = 'CACHE_REPAIRED',
  RENAME_RECOVERED = 'RENAME_RECOVERED',
  SCAN_LIMIT = 'SCAN_LIMIT'
}

/** 可搜索对象；path 为完整绝对路径，同时作为跨会话的稳定身份键 */
export class FileRecord {
  path: string;
  dir: string;
  name: string;
  lowerName: string;
  lowerPath: string;
  ext: string;
  kind: FileKind;
  isDir: boolean;
  size: number;
  mtime: number;
  rootId: string;

  constructor(path: string, dir: string, name: string, lowerName: string, lowerPath: string,
    ext: string, kind: FileKind, isDir: boolean, size: number, mtime: number, rootId: string) {
    this.path = path;
    this.dir = dir;
    this.name = name;
    this.lowerName = lowerName;
    this.lowerPath = lowerPath;
    this.ext = ext;
    this.kind = kind;
    this.isDir = isDir;
    this.size = size;
    this.mtime = mtime;
    this.rootId = rootId;
  }
}

/** 查询语言解析后的单个子句（全部子句按 AND 组合，单个子句内部逗号列表为 OR） */
export class QueryTerm {
  type: QueryTermType;
  negated: boolean = false;
  /** 小写后的文本，用于 PLAIN / NAME / PATH */
  text: string = '';
  /** EXT 的扩展名列表（小写、不含点） */
  values: string[] = [];
  /** KIND 的类型列表 */
  kinds: FileKind[] = [];
  /** SIZE 的闭区间 [minSize, maxSize]，-1 表示无该侧边界 */
  minSize: number = -1;
  maxSize: number = -1;
  /** DATE 的 [startMs, endMs)，endMs 为 -1 表示无上界 */
  startMs: number = 0;
  endMs: number = -1;

  constructor(type: QueryTermType, negated: boolean) {
    this.type = type;
    this.negated = negated;
  }
}

export class ParsedQuery {
  raw: string = '';
  terms: QueryTerm[] = [];
  errors: string[] = [];
}

export class SearchFilters {
  rootId: string = '';
  matchPath: boolean = false;
  kind: FileKind = FileKind.ANY;
  time: TimeFilter = TimeFilter.ANY;
  size: SizeFilter = SizeFilter.ANY;
  sortBy: SortBy = SortBy.RELEVANCE;
  sortDesc: boolean = true;
  limit: number = SEARCH_LIMIT;
}

export class SearchRequest {
  parsed: ParsedQuery;
  filters: SearchFilters;
  nowMs: number;

  constructor(parsed: ParsedQuery, filters: SearchFilters, nowMs: number) {
    this.parsed = parsed;
    this.filters = filters;
    this.nowMs = nowMs;
  }
}

export class HighlightRange {
  start: number;
  end: number;

  constructor(start: number, end: number) {
    this.start = start;
    this.end = end;
  }
}

export class SearchHit {
  record: FileRecord;
  score: number;
  highlights: HighlightRange[];

  constructor(record: FileRecord, score: number, highlights: HighlightRange[]) {
    this.record = record;
    this.score = score;
    this.highlights = highlights;
  }
}

export class SearchResult {
  hits: SearchHit[] = [];
  total: number = 0;
  elapsedMs: number = 0;
  totalIndexed: number = 0;
  truncated: boolean = false;
}

export class IndexStats {
  total: number = 0;
  files: number = 0;
  folders: number = 0;
  dead: number = 0;
  trigrams: number = 0;
}

export class TextSegment {
  text: string;
  match: boolean;

  constructor(text: string, match: boolean) {
    this.text = text;
    this.match = match;
  }
}

/** 已加入索引的根目录 */
export class IndexRoot {
  id: string = '';
  uri: string = '';
  path: string = '';
  /** 侧栏展示名；顶层目录通常为「桌面 / 文档 / 下载」等友好名称 */
  name: string = '';
  addedAt: number = 0;
  lastScanAt: number = 0;
  /** 最近一次完整校验时间；增量扫描只处理目录 mtime 变化，原地内容/时间修改要靠完整校验刷新 */
  lastFullScanAt: number = 0;
  scanDurationMs: number = 0;
  fileCount: number = 0;
  folderCount: number = 0;
  /** 是否已把 Picker 临时授权持久化 */
  persistent: boolean = true;
  /** 持久化授权是否同时包含写入 / 重命名能力（支持在结果里右键重命名） */
  writable: boolean = false;
  status: RootStatus = RootStatus.EMPTY;
  error: string = '';
}

/** 扫描/权限/索引异常；message 直接面向用户，detail 供排查 */
export class IndexIssue {
  id: string = '';
  time: number = 0;
  code: IssueCode = IssueCode.IO_ERROR;
  path: string = '';
  message: string = '';
  rootId: string = '';
  detail: string = '';

  constructor(id: string, time: number, code: IssueCode, path: string, message: string, rootId: string,
    detail: string = '') {
    this.id = id;
    this.time = time;
    this.code = code;
    this.path = path;
    this.message = message;
    this.rootId = rootId;
    this.detail = detail;
  }
}

export enum ScanPhase {
  IDLE = 'idle',
  ENUMERATING = 'enumerating',
  APPLYING = 'applying',
  SAVING = 'saving',
  DONE = 'done',
  /** 用户停止：枚举阶段中止（旧索引保持不变）或写入完成后不再继续后续位置 */
  CANCELLED = 'cancelled'
}

export class ScanProgress {
  rootId: string = '';
  rootName: string = '';
  phase: ScanPhase = ScanPhase.IDLE;
  dirsVisited: number = 0;
  dirsSkipped: number = 0;
  filesSeen: number = 0;
  /** 正在把扫描结果写入索引（ScanPhase.APPLYING）时：已写入 / 待写入条数 */
  applied: number = 0;
  applyTotal: number = 0;
  currentPath: string = '';
  elapsedMs: number = 0;
  issueCount: number = 0;
}

/** 单次扫描收尾报告 */
export class ScanReport {
  rootId: string = '';
  rootName: string = '';
  full: boolean = true;
  /** 请求为增量，但因距上次完整校验超过 AUTO_FULL_INTERVAL_MS 被自动升级为完整校验 */
  autoFull: boolean = false;
  fatal: boolean = false;
  /** 未执行：索引服务正被其它扫描或修改操作占用（errorMessage 为统一 busy 提示） */
  busy: boolean = false;
  /** 被用户取消：本次扫描未完整完成（errorMessage 为停止原因提示） */
  cancelled: boolean = false;
  /**
   * 取消请求在写入阶段才到达：当前根目录的计算结果已完整写入索引并落盘，
   * 仅表示调用方不应再继续后续根目录（仅 cancelled=true 时有意义）
   */
  cancelDeferred: boolean = false;
  errorMessage: string = '';
  dirsVisited: number = 0;
  dirsSkipped: number = 0;
  recordsSeen: number = 0;
  upserts: number = 0;
  removed: number = 0;
  issueCount: number = 0;
  durationMs: number = 0;
  saveOk: boolean = true;
}

/** 索引缓存使用的目录快照：未变化的目录只校验 mtime，不重新 listFile */
export class DirCacheEntry {
  path: string = '';
  mtime: number = 0;
  /** 直接子项名称（不含被排除或被跳过的符号链接） */
  names: string[] = [];
  /** 直接子目录名称 */
  dirNames: string[] = [];
  /** 与 names 平行的签名：name + 分隔符 + mtime + 分隔符 + size */
  sigs: string[] = [];
}

export class ExcludeChangeResult {
  changed: boolean = false;
  /** 未执行：索引服务正被扫描或其它修改操作占用（message 为统一 busy 提示） */
  busy: boolean = false;
  removedRecords: number = 0;
  message: string = '';
}

export class SaveStatus {
  ok: boolean = true;
  message: string = '';
}

export class FilterOption {
  value: number;
  label: string;
  hint: string;

  constructor(value: number, label: string, hint: string = '') {
    this.value = value;
    this.label = label;
    this.hint = hint;
  }
}

const DAY_MS: number = 24 * 60 * 60 * 1000;

export const MS_PER_DAY: number = DAY_MS;
export const MB: number = 1024 * 1024;
export const GB: number = 1024 * 1024 * 1024;

export const KIND_FILTER_OPTIONS: FilterOption[] = [
  new FilterOption(FileKind.ANY, '全部类型', '不过滤类型'),
  new FilterOption(FileKind.FOLDER, '文件夹', '仅目录'),
  new FilterOption(FileKind.DOCUMENT, '文档', 'PDF / Office / 文本 / Markdown'),
  new FilterOption(FileKind.IMAGE, '图片', '常见位图与设计稿'),
  new FilterOption(FileKind.VIDEO, '视频', '常见视频容器'),
  new FilterOption(FileKind.AUDIO, '音频', '音乐与录音'),
  new FilterOption(FileKind.ARCHIVE, '压缩包', 'ZIP / 7Z / TAR 等'),
  new FilterOption(FileKind.CODE, '代码', '源码与配置'),
  new FilterOption(FileKind.APP, '应用', '安装包与可执行文件'),
  new FilterOption(FileKind.OTHER, '其他', '未归类文件')
];

export const TIME_FILTER_OPTIONS: FilterOption[] = [
  new FilterOption(TimeFilter.ANY, '不限时间', ''),
  new FilterOption(TimeFilter.TODAY, '今天', '今天 00:00 之后修改'),
  new FilterOption(TimeFilter.LAST_7_DAYS, '近 7 天', '最近 7 天修改'),
  new FilterOption(TimeFilter.LAST_30_DAYS, '近 30 天', '最近 30 天修改'),
  new FilterOption(TimeFilter.THIS_YEAR, '今年', '今年 1 月 1 日之后修改')
];

export const SIZE_FILTER_OPTIONS: FilterOption[] = [
  new FilterOption(SizeFilter.ANY, '不限大小', ''),
  new FilterOption(SizeFilter.SMALL, '小于 1 MB', '仅文件；目录不参与大小筛选'),
  new FilterOption(SizeFilter.MEDIUM, '1–100 MB', '仅文件'),
  new FilterOption(SizeFilter.LARGE, '100 MB–1 GB', '仅文件'),
  new FilterOption(SizeFilter.HUGE, '大于 1 GB', '仅文件')
];

export const SORT_OPTIONS: FilterOption[] = [
  new FilterOption(SortBy.RELEVANCE, '相关度', '空查询时为最近修改优先'),
  new FilterOption(SortBy.NAME, '名称', ''),
  new FilterOption(SortBy.MTIME, '修改时间', ''),
  new FilterOption(SortBy.SIZE, '大小', ''),
  new FilterOption(SortBy.KIND, '类型', '')
];

/** 深拷贝一条异常记录：对外返回副本或构建快照时使用，调用方修改返回值不影响内部状态 */
export function cloneIssue(issue: IndexIssue): IndexIssue {
  return new IndexIssue(issue.id, issue.time, issue.code, issue.path, issue.message, issue.rootId, issue.detail);
}
