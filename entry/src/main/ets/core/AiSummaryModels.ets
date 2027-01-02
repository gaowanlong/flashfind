/**
 * AI 摘要：业务数据模型（设计方案 §3.5 / §5.3 / §7.2 / §10.3）
 * ------------------------------------------------------------------
 * 纯数据结构：文档条目、摘要正文、证据、检索请求 / 命中、统计与队列项。
 */
import { BackendId } from './AiBackendModels';
import { AI_SEARCH_LIMIT } from './AiSummaryLimits';

export enum AiSummaryStatus {
  OK = 0,
  FAILED = 1,
  UNSUPPORTED = 2,
  TOO_LARGE = 3,
  EMPTY = 4,
  SKIPPED = 5
}

export enum AiSummaryGenerator {
  MODEL = 0,
  EXTRACTIVE = 1
}

export enum AiSummaryError {
  NONE = 0,
  MODEL_NOT_IMPORTED = 1,
  MODEL_LOAD_FAILED = 2,
  MODEL_CORRUPT = 3,
  DOWNLOAD_FAILED = 4,
  DISK_FULL = 5,
  GENERATE_TIMEOUT = 6,
  GENERATE_CANCELLED = 7,
  PARSE_FAILED = 8,
  VALIDATE_FAILED = 9,
  READ_FAILED = 10,
  DECODE_FAILED = 11,
  NO_EVIDENCE = 12,
  QUOTA_EXCEEDED = 13,
  STORE_IO_FAILED = 14,
  BACKEND_UNAVAILABLE = 15,
  MODEL_MISSING = 16,
  LIMIT_REACHED = 17,
  UNKNOWN = 99
}

/** 错误码 → 稳定英文名（与设计方案 §2.5.5 白名单、前端文案映射对齐） */
export function aiErrorName(code: number): string {
  switch (code) {
    case AiSummaryError.NONE:
      return 'NONE';
    case AiSummaryError.MODEL_NOT_IMPORTED:
      return 'MODEL_NOT_IMPORTED';
    case AiSummaryError.MODEL_LOAD_FAILED:
      return 'MODEL_LOAD_FAILED';
    case AiSummaryError.MODEL_CORRUPT:
      return 'MODEL_CORRUPT';
    case AiSummaryError.DOWNLOAD_FAILED:
      return 'DOWNLOAD_FAILED';
    case AiSummaryError.DISK_FULL:
      return 'DISK_FULL';
    case AiSummaryError.GENERATE_TIMEOUT:
      return 'GENERATE_TIMEOUT';
    case AiSummaryError.GENERATE_CANCELLED:
      return 'CANCELLED';
    case AiSummaryError.PARSE_FAILED:
      return 'PARSE_FAILED';
    case AiSummaryError.VALIDATE_FAILED:
      return 'VALIDATE_FAILED';
    case AiSummaryError.READ_FAILED:
      return 'READ_FAILED';
    case AiSummaryError.DECODE_FAILED:
      return 'DECODE_FAILED';
    case AiSummaryError.NO_EVIDENCE:
      return 'NO_EVIDENCE';
    case AiSummaryError.QUOTA_EXCEEDED:
      return 'QUOTA_EXCEEDED';
    case AiSummaryError.STORE_IO_FAILED:
      return 'STORE_IO_FAILED';
    case AiSummaryError.BACKEND_UNAVAILABLE:
      return 'BACKEND_UNAVAILABLE';
    case AiSummaryError.MODEL_MISSING:
      return 'MODEL_MISSING';
    case AiSummaryError.LIMIT_REACHED:
      return 'LIMIT_REACHED';
    default:
      return 'UNKNOWN';
  }
}

/** 错误码 → 用户可读中文文案 */
export function aiErrorText(code: number): string {
  switch (code) {
    case AiSummaryError.NONE:
      return '正常';
    case AiSummaryError.MODEL_NOT_IMPORTED:
      return '尚未下载模型';
    case AiSummaryError.MODEL_LOAD_FAILED:
      return '模型加载失败';
    case AiSummaryError.MODEL_CORRUPT:
      return '模型文件校验失败';
    case AiSummaryError.DOWNLOAD_FAILED:
      return '模型下载失败';
    case AiSummaryError.DISK_FULL:
      return '存储空间不足';
    case AiSummaryError.GENERATE_TIMEOUT:
      return '生成超时';
    case AiSummaryError.GENERATE_CANCELLED:
      return '已取消';
    case AiSummaryError.PARSE_FAILED:
      return '模型输出无法解析';
    case AiSummaryError.VALIDATE_FAILED:
      return '摘要未通过校验';
    case AiSummaryError.READ_FAILED:
      return '文件读取失败';
    case AiSummaryError.DECODE_FAILED:
      return '文件无法解码为文本';
    case AiSummaryError.NO_EVIDENCE:
      return '摘要缺少原文依据';
    case AiSummaryError.QUOTA_EXCEEDED:
      return '已达存储配额';
    case AiSummaryError.STORE_IO_FAILED:
      return '索引读写失败';
    case AiSummaryError.BACKEND_UNAVAILABLE:
      return '当前没有可用的推理后端';
    case AiSummaryError.MODEL_MISSING:
      return '缺少对应后端的模型';
    case AiSummaryError.LIMIT_REACHED:
      return '已达摘要条数上限';
    default:
      return '未知错误';
  }
}

/** 一条证据摘录：原文中的连续片段及其在文件中的偏移 */
export class EvidenceItem {
  quote: string = '';
  chunkIndex: number = 0;
  start: number = 0;
  end: number = 0;

  constructor(quote: string = '', chunkIndex: number = 0, start: number = 0, end: number = 0) {
    this.quote = quote;
    this.chunkIndex = chunkIndex;
    this.start = start;
    this.end = end;
  }
}

/** 结构化摘要正文（输出契约与持久化共用） */
export class SummaryContent {
  oneLine: string = '';
  bullets: string[] = [];
  keywords: string[] = [];
  lang: string = 'mixed';

  constructor(oneLine: string = '', bullets: string[] = [], keywords: string[] = [], lang: string = 'mixed') {
    this.oneLine = oneLine;
    this.bullets = bullets;
    this.keywords = keywords;
    this.lang = lang;
  }

  clone(): SummaryContent {
    return new SummaryContent(this.oneLine, this.bullets.slice(), this.keywords.slice(), this.lang);
  }
}

/** 单条文档的 AI 摘要条目（运行期视图；持久化由 meta / docs 桶承载） */
export class AiSummaryDoc {
  path: string = '';
  rootId: string = '';
  docId: number = 0;
  size: number = 0;
  mtimeMs: number = 0;
  status: AiSummaryStatus = AiSummaryStatus.OK;
  generator: AiSummaryGenerator = AiSummaryGenerator.MODEL;
  stale: boolean = false;
  truncated: boolean = false;
  summary: SummaryContent = new SummaryContent();
  evidence: EvidenceItem[] = [];
  modelKey: string = '';
  backend: BackendId = BackendId.CPU;
  artifactId: string = '';
  promptVersion: number = 0;
  policyVersion: number = 0;
  extractorVersion: number = 0;
  fingerprint: string = '';
  errorCode: number = AiSummaryError.NONE;
  attempts: number = 0;
  updatedAt: number = 0;
  latencyMs: number = 0;
  tokensIn: number = 0;
  tokensOut: number = 0;

  clone(): AiSummaryDoc {
    const d: AiSummaryDoc = new AiSummaryDoc();
    d.path = this.path;
    d.rootId = this.rootId;
    d.docId = this.docId;
    d.size = this.size;
    d.mtimeMs = this.mtimeMs;
    d.status = this.status;
    d.generator = this.generator;
    d.stale = this.stale;
    d.truncated = this.truncated;
    d.summary = this.summary.clone();
    d.evidence = this.evidence.slice();
    d.modelKey = this.modelKey;
    d.backend = this.backend;
    d.artifactId = this.artifactId;
    d.promptVersion = this.promptVersion;
    d.policyVersion = this.policyVersion;
    d.extractorVersion = this.extractorVersion;
    d.fingerprint = this.fingerprint;
    d.errorCode = this.errorCode;
    d.attempts = this.attempts;
    d.updatedAt = this.updatedAt;
    d.latencyMs = this.latencyMs;
    d.tokensIn = this.tokensIn;
    d.tokensOut = this.tokensOut;
    return d;
  }
}

/** 服务层对外状态（设置分区 / 模型面板展示） */
export class AiSummaryStats {
  total: number = 0;
  ok: number = 0;
  failed: number = 0;
  stale: number = 0;
  extractive: number = 0;
  truncated: number = 0;
  pending: number = 0;
  diskBytes: number = 0;
  quotaBytes: number = 0;
  maxDocs: number = 0;
  modelKey: string = '';
  modelReady: boolean = false;
  activeBackend: BackendId = BackendId.CPU;
  fallbackReason: string = '';
  forceCpu: boolean = false;
  enabled: boolean = false;
  lastError: string = '';
  updatedAt: number = 0;
}

/** 检索请求 */
export class AiSummarySearchRequest {
  query: string = '';
  limit: number = AI_SEARCH_LIMIT;
  /** 结果过滤谓词（TopK 之后应用，例如 kind: / ext: / 范围根）；null 表示不过滤 */
  filter: ((doc: AiSummaryDoc) => boolean) | null = null;
}

/** 检索命中 */
export class AiSummaryHit {
  doc: AiSummaryDoc = new AiSummaryDoc();
  score: number = 0;
  matchedFields: string[] = [];
}

/** 空结果分类（供界面给出准确引导，不把「没搜到」说成「文件里没有」） */
export enum AiEmptyReason {
  NONE = '',
  DISABLED = 'DISABLED',
  NO_SUMMARY = 'NO_SUMMARY',
  QUERY_TOO_SHORT = 'QUERY_TOO_SHORT',
  NO_MATCH = 'NO_MATCH'
}

/** 检索结果 */
export class AiSummarySearchResult {
  hits: AiSummaryHit[] = [];
  total: number = 0;
  elapsedMs: number = 0;
  truncated: boolean = false;
  notIndexedCount: number = 0;
  emptyReason: AiEmptyReason = AiEmptyReason.NONE;
}

/** 队列项来源（决定优先级） */
export enum AiQueueReason {
  NEW = 'new',
  CHANGED = 'changed',
  MODEL = 'model',
  MANUAL = 'manual',
  RETRY = 'retry'
}

/** 队列项 priority：数值越大越先处理 */
export function queuePriority(reason: AiQueueReason): number {
  switch (reason) {
    case AiQueueReason.MANUAL:
      return 4;
    case AiQueueReason.CHANGED:
      return 3;
    case AiQueueReason.NEW:
      return 2;
    case AiQueueReason.RETRY:
      return 2;
    default:
      return 1;
  }
}

export class AiQueueItem {
  path: string = '';
  rootId: string = '';
  reason: AiQueueReason = AiQueueReason.NEW;
  priority: number = 2;
  enqueuedAt: number = 0;
  attempts: number = 0;
  /** 生成时用于指纹的元信息（来自主索引的 FileRecord；0 表示未知） */
  size: number = 0;
  mtimeMs: number = 0;

  constructor(path: string = '', rootId: string = '', reason: AiQueueReason = AiQueueReason.NEW,
    enqueuedAt: number = 0, attempts: number = 0) {
    this.path = path;
    this.rootId = rootId;
    this.reason = reason;
    this.priority = queuePriority(reason);
    this.enqueuedAt = enqueuedAt;
    this.attempts = attempts;
  }
}

/** 更新 / 对账报告 */
export class AiSummaryUpdateReport {
  queued: number = 0;
  removed: number = 0;
  markedStale: number = 0;
  renamed: number = 0;
  skipped: number = 0;
}
