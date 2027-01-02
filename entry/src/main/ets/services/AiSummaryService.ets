/**
 * AI 摘要：服务层编排（设计方案 §4 / §6 / §7 / §10.3）
 * ------------------------------------------------------------------
 * - 依赖全部经构造注入（存储 / 文本来源 / 后端解析 / 偏好 / 运行状态），不依赖 Kit，
 *   可在 Node 单测中用内存实现跑通「入队 → 生成 → 校验 → 落盘 → 检索 → 清除」全流程；
 * - 生成流程：门控 → 读文本（≤2MiB、只读）→ 分块 → 模型逐块摘要 → 合并 → 校验 →
 *   证据摘录 → WAL 写入；模型不可用 / 失败时按偏好降级为确定性抽取式摘要（规则摘要）；
 * - 检索不加载模型、不探测后端；模型缺失 / 引擎不可用时已有摘要照常可搜；
 * - 所有失败只影响 AI 自身：不向调用方抛出未捕获异常（返回 null / 空结果并记录 lastError）。
 */
import {
  AiEmptyReason,
  AiQueueItem,
  AiQueueReason,
  AiSummaryDoc,
  AiSummaryError,
  AiSummaryGenerator,
  AiSummaryHit,
  AiSummarySearchResult,
  AiSummaryStats,
  AiSummaryStatus,
  AiSummaryUpdateReport,
  EvidenceItem,
  SummaryContent,
  aiErrorName
} from '../core/AiSummaryModels';
import {
  AI_BATCH_MAX_FILES,
  AI_EXTRACTOR_VERSION,
  AI_MAX_DOCS,
  AI_MAX_FILE_BYTES,
  AI_MIN_TEXT_CHARS,
  AI_POLICY_VERSION,
  AI_PROMPT_VERSION,
  AI_SEARCH_LIMIT,
  AI_STORAGE_QUOTA_BYTES
} from '../core/AiSummaryLimits';
import { AiSummaryStore } from './AiSummaryStore';
import { AiPrefsPort, AiSummaryPrefs } from './AiSummaryPrefs';
import {
  BackendId,
  BackendResolution
} from '../core/AiBackendModels';
import { GenerateOptions, GeneratedText, ContentSourcePort, SummaryModelPort } from '../core/SummaryModelPort';
import { genTimeoutFor } from '../core/BackendPolicy';
import { FileRecord, IndexRoot } from '../core/Models';
import {
  DiffCandidate,
  DiffOptions,
  planDiff,
  collectCandidates
} from '../core/AiSummaryDiff';
import { fingerprintForFile, canGenerate, GateContext, GateReason, gateReasonText } from '../core/AiSummaryPolicy';
import { chunkText, ChunkResult, TextChunk } from '../core/AiSummaryChunker';
import { buildChunkPrompt, mergeSummaries } from '../core/AiSummaryPrompt';
import {
  assembleEvidence,
  buildExtractiveSummary,
  parseSummaryOutput,
  validateSummary,
  ValidationResult
} from '../core/AiSummaryValidator';
import { AI_GEN_MAX_TOKENS } from '../core/AiSummaryLimits';

/** 默认模型键（与 AiModelRegistry 首项一致；prefs.modelKey 为空时使用） */
export const AI_DEFAULT_MODEL_KEY: string = 'qwen2.5-1.5b-instruct';

/** 后端提供者（生产实现 AiBackendResolver；单测可注入假实现） */
export interface ModelBackendProvider {
  ensureBackend(force?: boolean): Promise<BackendResolution>;

  getPort(): SummaryModelPort | null;

  onGenerateFailed(code: string): Promise<BackendResolution | null>;

  unload(): void;
}

/** 运行状态（电量 / 充电 / 热状态 / 前台；生产实现读取系统能力，单测注入常量） */
export interface RuntimeStatePort {
  batteryPct(): number;

  charging(): boolean;

  thermalWarning(): boolean;

  foreground(): boolean;

  /** 主扫描 / 重命名 / 搜索输入等忙状态 */
  busy(): boolean;
}

export class AlwaysReadyState implements RuntimeStatePort {
  batteryPct(): number {
    return 100;
  }

  charging(): boolean {
    return true;
  }

  thermalWarning(): boolean {
    return false;
  }

  foreground(): boolean {
    return true;
  }

  busy(): boolean {
    return false;
  }
}

/** 生成尝试结果 */
class AttemptResult {
  ok: boolean = false;
  content: SummaryContent | null = null;
  errorCode: number = AiSummaryError.NONE;
  errorName: string = '';
  latencyMs: number = 0;
  tokensIn: number = 0;
  tokensOut: number = 0;
  backend: BackendId = BackendId.CPU;
  artifactId: string = '';
  truncated: boolean = false;
}

function errorNameOfCode(code: number, backend: BackendId): string {
  if (code === AiSummaryError.GENERATE_TIMEOUT && backend === BackendId.NPU) {
    return 'NPU_GENERATE_TIMEOUT';
  }
  if (code === AiSummaryError.MODEL_LOAD_FAILED) {
    return 'ENGINE_LOAD_FAILED';
  }
  if (code === AiSummaryError.BACKEND_UNAVAILABLE) {
    return 'BACKEND_UNAVAILABLE';
  }
  return aiErrorName(code);
}

function codeOfError(err: Object | null | undefined): number {
  const msg: string = err instanceof Error ? err.message : (typeof err === 'string' ? err : '');
  if (msg.indexOf('TIMEOUT') >= 0) {
    return AiSummaryError.GENERATE_TIMEOUT;
  }
  if (msg.indexOf('CANCEL') >= 0) {
    return AiSummaryError.GENERATE_CANCELLED;
  }
  if (msg.indexOf('OOM') >= 0 || msg.indexOf('ALLOC') >= 0 || msg.indexOf('BUSY') >= 0 ||
    msg.indexOf('THERMAL') >= 0 || msg.indexOf('DEVICE_LOST') >= 0) {
    return AiSummaryError.MODEL_LOAD_FAILED;
  }
  if (msg.indexOf('LOAD') >= 0) {
    return AiSummaryError.MODEL_LOAD_FAILED;
  }
  if (msg.indexOf('PARSE') >= 0) {
    return AiSummaryError.PARSE_FAILED;
  }
  if (msg.indexOf('VALIDATE') >= 0) {
    return AiSummaryError.VALIDATE_FAILED;
  }
  return AiSummaryError.UNKNOWN;
}

/** 通过原生错误码 / 消息推断降级用的稳定原因名 */
function backendFailureName(code: number, err: Object | null | undefined, backend: BackendId): string {
  const msg: string = err instanceof Error ? err.message : '';
  const known: string[] = ['NPU_OOM', 'NPU_ALLOC_FAILED', 'NPU_DEVICE_LOST', 'NPU_GENERATE_TIMEOUT',
    'NPU_BUSY', 'NPU_THERMAL', 'NPU_INIT_FAILED', 'ENGINE_LOAD_FAILED', 'ENGINE_ABI_MISMATCH',
    'ENGINE_TOO_OLD', 'SELF_TEST_FAILED'];
  for (let i = 0; i < known.length; i++) {
    if (msg.indexOf(known[i]) >= 0) {
      return known[i];
    }
  }
  return errorNameOfCode(code, backend);
}

export class AiSummaryService {
  private store: AiSummaryStore;
  private source: ContentSourcePort;
  private backend: ModelBackendProvider;
  private prefsPort: AiPrefsPort;
  private runtime: RuntimeStatePort;
  private now: () => number;
  private prefs: AiSummaryPrefs = new AiSummaryPrefs();
  private loaded: boolean = false;
  private queue: AiQueueItem[] = [];
  private generating: boolean = false;
  private candidates: Map<string, DiffCandidate> = new Map<string, DiffCandidate>();
  private candidateCount: number = 0;
  private lastGateReason: string = '';
  private lastError: string = '';
  private modelError: string = '';
  private activeResolution: BackendResolution | null = null;
  private generationCount: number = 0;

  constructor(store: AiSummaryStore, source: ContentSourcePort, backend: ModelBackendProvider,
    prefsPort: AiPrefsPort, runtime: RuntimeStatePort, now: () => number) {
    this.store = store;
    this.source = source;
    this.backend = backend;
    this.prefsPort = prefsPort;
    this.runtime = runtime;
    this.now = now;
  }

  // ------------------------------------------------------------------
  // 生命周期
  // ------------------------------------------------------------------

  /** 延迟初始化：读取偏好；仅当功能开启时才加载 AI 存储（关闭时零开销） */
  async init(): Promise<void> {
    try {
      this.prefs = await this.prefsPort.load();
      if (this.prefs.modelKey.length === 0) {
        this.prefs.modelKey = AI_DEFAULT_MODEL_KEY;
      }
      if (!this.prefs.enabled) {
        return;
      }
      await this.ensureLoaded();
    } catch (err) {
      this.lastError = 'INIT_FAILED';
    }
  }

  private currentModelKey(): string {
    return this.prefs.modelKey.length > 0 ? this.prefs.modelKey : AI_DEFAULT_MODEL_KEY;
  }

  private async ensureLoaded(): Promise<void> {
    if (this.loaded) {
      return;
    }
    const nowMs: number = this.now();
    const res = await this.store.load(nowMs);
    if (!res.ok) {
      this.lastError = res.error;
      return;
    }
    this.loaded = true;
    const manifest = this.store.getManifest();
    const modelKey: string = this.currentModelKey();
    const versionsChanged: boolean = manifest.modelKey.length > 0 &&
      (manifest.modelKey !== modelKey || manifest.promptVersion !== AI_PROMPT_VERSION ||
        manifest.policyVersion !== AI_POLICY_VERSION || manifest.extractorVersion !== AI_EXTRACTOR_VERSION);
    if (versionsChanged) {
      // 换模型 / 提示词 / 策略：全量标 stale（保留可搜），后台滚动重生成
      await this.store.markAllStale(modelKey, AI_PROMPT_VERSION, AI_POLICY_VERSION, AI_EXTRACTOR_VERSION, nowMs);
    }
    if (manifest.modelKey !== modelKey || manifest.promptVersion !== AI_PROMPT_VERSION ||
      manifest.policyVersion !== AI_POLICY_VERSION || manifest.extractorVersion !== AI_EXTRACTOR_VERSION) {
      await this.store.setIdentity(modelKey, AI_PROMPT_VERSION, AI_POLICY_VERSION, AI_EXTRACTOR_VERSION, nowMs);
    }
  }

  isLoaded(): boolean {
    return this.loaded;
  }

  isEnabled(): boolean {
    return this.prefs.enabled;
  }

  getPrefs(): AiSummaryPrefs {
    return this.prefs;
  }

  async setEnabled(on: boolean): Promise<void> {
    if (this.prefs.enabled === on) {
      return;
    }
    this.prefs.enabled = on;
    await this.prefsPort.save(this.prefs);
    if (on) {
      await this.ensureLoaded();
    } else {
      // 关闭：停队列、卸载模型；保留 AI 索引与模型文件（重开即用）
      this.queue = [];
      this.generating = false;
      this.lastGateReason = '';
      this.backend.unload();
      this.activeResolution = null;
    }
  }

  async updatePrefs(mutator: (p: AiSummaryPrefs) => void): Promise<void> {
    mutator(this.prefs);
    await this.prefsPort.save(this.prefs);
    if (this.loaded) {
      const modelKey: string = this.currentModelKey();
      const manifest = this.store.getManifest();
      if (manifest.modelKey !== modelKey || manifest.promptVersion !== AI_PROMPT_VERSION ||
        manifest.policyVersion !== AI_POLICY_VERSION || manifest.extractorVersion !== AI_EXTRACTOR_VERSION) {
        const nowMs: number = this.now();
        await this.store.markAllStale(modelKey, AI_PROMPT_VERSION, AI_POLICY_VERSION, AI_EXTRACTOR_VERSION, nowMs);
        await this.store.setIdentity(modelKey, AI_PROMPT_VERSION, AI_POLICY_VERSION, AI_EXTRACTOR_VERSION, nowMs);
      }
    }
  }

  /** 关闭功能 / 释放资源（页面退出时调用）：不删除任何持久化数据 */
  shutdown(): void {
    this.queue = [];
    this.generating = false;
    this.backend.unload();
  }

  // ------------------------------------------------------------------
  // 队列与更新
  // ------------------------------------------------------------------

  queueLength(): number {
    return this.queue.length;
  }

  lastGate(): string {
    return this.lastGateReason;
  }

  private enqueue(item: AiQueueItem): void {
    let existing: AiQueueItem | null = null;
    let existingIdx: number = -1;
    for (let i = 0; i < this.queue.length; i++) {
      if (this.queue[i].path === item.path) {
        existing = this.queue[i];
        existingIdx = i;
        break;
      }
    }
    if (existing === null) {
      if (this.queue.length >= AI_MAX_DOCS * 2) {
        return;
      }
      this.queue.push(item);
      return;
    }
    if (item.priority >= existing.priority) {
      // 保留差异计划带来的最新 size/mtime 与重置后的 attempts
      this.queue[existingIdx] = item;
    } else if (item.size !== 0) {
      existing.size = item.size;
      existing.mtimeMs = item.mtimeMs;
    }
  }

  /**
   * 主索引刷新后的只读差异对账：新增 / 变更 / stale 入队，孤儿与排除位置条目删除。
   * 不阻塞主流程；不写主索引。
   */
  async refreshFromMainIndex(roots: IndexRoot[], records: FileRecord[], excludes: string[]): Promise<AiSummaryUpdateReport> {
    const report: AiSummaryUpdateReport = new AiSummaryUpdateReport();
    if (!this.prefs.enabled) {
      return report;
    }
    try {
      await this.ensureLoaded();
      if (!this.loaded) {
        return report;
      }
      const nowMs: number = this.now();
      const all: DiffCandidate[] = collectCandidates(records, roots, excludes);
      const kept: DiffCandidate[] = [];
      this.candidates.clear();
      for (let i = 0; i < all.length; i++) {
        const c: DiffCandidate = all[i];
        if (this.prefs.excludedRootIds.indexOf(c.rootId) >= 0) {
          continue;
        }
        kept.push(c);
        this.candidates.set(c.path, c);
      }
      this.candidateCount = kept.length;
      const docs: AiSummaryDoc[] = await this.store.allMetaDocs();
      // 被逐根排除的已有条目删除
      for (let i = 0; i < docs.length; i++) {
        const d: AiSummaryDoc = docs[i];
        if (this.prefs.excludedRootIds.indexOf(d.rootId) >= 0) {
          if (await this.store.removeByPath(d.path, nowMs)) {
            report.removed += 1;
          }
        }
      }
      const opts: DiffOptions = new DiffOptions();
      opts.modelKey = this.currentModelKey();
      opts.promptVersion = AI_PROMPT_VERSION;
      opts.policyVersion = AI_POLICY_VERSION;
      opts.extractorVersion = AI_EXTRACTOR_VERSION;
      opts.maxDocs = this.prefs.maxDocs;
      opts.nowMs = nowMs;
      const plan = planDiff(docs, kept, opts);
      for (let i = 0; i < plan.toRemove.length; i++) {
        if (await this.store.removeByPath(plan.toRemove[i], nowMs)) {
          report.removed += 1;
        }
      }
      for (let i = 0; i < plan.toGenerate.length; i++) {
        this.enqueue(plan.toGenerate[i]);
        report.queued += 1;
      }
      report.markedStale = plan.staleCount;
      report.skipped = plan.skipped + plan.overLimit;
      await this.maybeCompact(nowMs);
    } catch (err) {
      this.lastError = 'REFRESH_FAILED';
    }
    return report;
  }

  private async maybeCompact(nowMs: number): Promise<void> {
    try {
      if (this.store.shouldCompact() || (this.store.pendingWalOps() > 0 && this.store.isMemoryMode() &&
        this.store.pendingWalOps() >= 50)) {
        await this.store.compact(nowMs);
      }
    } catch (err) {
      this.lastError = 'COMPACT_FAILED';
    }
  }

  /** 取出下一个待处理项（manual > changed > new > retry > model；同优先级取最近修改） */
  private pickNext(): AiQueueItem | null {
    if (this.queue.length === 0) {
      return null;
    }
    let bestIdx: number = 0;
    for (let i = 1; i < this.queue.length; i++) {
      const a: AiQueueItem = this.queue[i];
      const b: AiQueueItem = this.queue[bestIdx];
      if (a.priority > b.priority || (a.priority === b.priority && a.mtimeMs > b.mtimeMs)) {
        bestIdx = i;
      }
    }
    const item: AiQueueItem = this.queue[bestIdx];
    this.queue.splice(bestIdx, 1);
    return item;
  }

  /**
   * 处理队列（后台批处理入口）：最多处理 maxFiles 个文件；门控不通过时立即返回 0。
   * 返回实际处理（含失败）的文件数。
   */
  async processQueue(maxFiles: number = AI_BATCH_MAX_FILES): Promise<number> {
    if (!this.prefs.enabled || this.generating) {
      return 0;
    }
    await this.ensureLoaded();
    if (!this.loaded) {
      return 0;
    }
    this.generating = true;
    let processed: number = 0;
    try {
      while (processed < maxFiles && this.queue.length > 0) {
        const item: AiQueueItem | null = this.pickNext();
        if (item === null) {
          break;
        }
        this.lastGateReason = '';
        const doc: AiSummaryDoc | null = await this.generateItem(item, false);
        if (doc === null && this.lastGateReason.length > 0) {
          // 门控暂停：把条目放回队列并让出
          this.enqueue(item);
          break;
        }
        processed += 1;
        this.generationCount += 1;
      }
    } catch (err) {
      this.lastError = 'PROCESS_FAILED';
    } finally {
      this.generating = false;
    }
    return processed;
  }

  /** 手动按需生成单个文件（详情面板「重新生成」/ 空态「立即生成」）；模型不可用且允许降级时生成规则摘要 */
  async generateNow(path: string): Promise<AiSummaryDoc | null> {
    if (!this.prefs.enabled) {
      this.lastGateReason = GateReason.DISABLED;
      return null;
    }
    if (this.generating) {
      // 已有生成在跑：排到 manual 队列最前，等当前文件边界执行
      const c: DiffCandidate | undefined = this.candidates.get(path);
      const item: AiQueueItem = new AiQueueItem(path, c === undefined ? '' : c.rootId, AiQueueReason.MANUAL,
        this.now(), 0);
      if (c !== undefined) {
        item.size = c.size;
        item.mtimeMs = c.mtimeMs;
      }
      this.enqueue(item);
      return null;
    }
    await this.ensureLoaded();
    let rootId: string = '';
    let size: number = 0;
    let mtimeMs: number = 0;
    const cand: DiffCandidate | undefined = this.candidates.get(path);
    if (cand !== undefined) {
      rootId = cand.rootId;
      size = cand.size;
      mtimeMs = cand.mtimeMs;
    } else {
      const existing: AiSummaryDoc | null = await this.store.findByPathAsync(path);
      if (existing !== null) {
        rootId = existing.rootId;
        size = existing.size;
        mtimeMs = existing.mtimeMs;
      }
    }
    const item: AiQueueItem = new AiQueueItem(path, rootId, AiQueueReason.MANUAL, this.now(), 0);
    item.size = size;
    item.mtimeMs = mtimeMs;
    this.generating = true;
    this.lastGateReason = '';
    try {
      return await this.generateItem(item, true);
    } catch (err) {
      this.lastError = 'GENERATE_FAILED';
      return null;
    } finally {
      this.generating = false;
    }
  }

  /** 重试失败项（重置 attempts 后重新入队）；返回入队数量 */
  async retryFailed(): Promise<number> {
    if (!this.prefs.enabled) {
      return 0;
    }
    await this.ensureLoaded();
    const docs: AiSummaryDoc[] = await this.store.allMetaDocs();
    let count: number = 0;
    for (let i = 0; i < docs.length; i++) {
      const d: AiSummaryDoc = docs[i];
      if (d.status !== AiSummaryStatus.FAILED) {
        continue;
      }
      const c: DiffCandidate | undefined = this.candidates.get(d.path);
      const item: AiQueueItem = new AiQueueItem(d.path, c === undefined ? d.rootId : c.rootId,
        AiQueueReason.RETRY, this.now(), 0);
      item.size = c === undefined ? d.size : c.size;
      item.mtimeMs = c === undefined ? d.mtimeMs : c.mtimeMs;
      this.enqueue(item);
      count += 1;
    }
    return count;
  }

  /**
   * 手动更新（增量：按当前候选集重新差异比对入队；全量：清空后全部重新生成）。
   * 不读取文件内容（生成阶段才读）。
   */
  async updateAll(full: boolean): Promise<AiSummaryUpdateReport> {
    const report: AiSummaryUpdateReport = new AiSummaryUpdateReport();
    if (!this.prefs.enabled) {
      return report;
    }
    await this.ensureLoaded();
    if (!this.loaded) {
      return report;
    }
    try {
      const nowMs: number = this.now();
      if (full) {
        await this.store.clearAll();
        await this.store.setIdentity(this.currentModelKey(), AI_PROMPT_VERSION, AI_POLICY_VERSION,
          AI_EXTRACTOR_VERSION, nowMs);
        this.queue = [];
        this.candidates.forEach((c: DiffCandidate) => {
          const item: AiQueueItem = new AiQueueItem(c.path, c.rootId, AiQueueReason.NEW, nowMs, 0);
          item.size = c.size;
          item.mtimeMs = c.mtimeMs;
          this.enqueue(item);
          report.queued += 1;
        });
        return report;
      }
      const docs: AiSummaryDoc[] = await this.store.allMetaDocs();
      const opts: DiffOptions = new DiffOptions();
      opts.modelKey = this.currentModelKey();
      opts.promptVersion = AI_PROMPT_VERSION;
      opts.policyVersion = AI_POLICY_VERSION;
      opts.extractorVersion = AI_EXTRACTOR_VERSION;
      opts.maxDocs = this.prefs.maxDocs;
      opts.nowMs = nowMs;
      // 增量更新：把所有已有 OK 条目视为需要按最新策略刷新（不改指纹：内容未变时仍走同一摘要）
      const kept: DiffCandidate[] = [];
      this.candidates.forEach((c: DiffCandidate) => {
        kept.push(c);
      });
      const plan = planDiff(docs, kept, opts);
      for (let i = 0; i < plan.toRemove.length; i++) {
        if (await this.store.removeByPath(plan.toRemove[i], nowMs)) {
          report.removed += 1;
        }
      }
      for (let i = 0; i < plan.toGenerate.length; i++) {
        this.enqueue(plan.toGenerate[i]);
        report.queued += 1;
      }
      report.markedStale = plan.staleCount;
      report.skipped = plan.skipped + plan.overLimit;
      await this.maybeCompact(nowMs);
    } catch (err) {
      this.lastError = 'UPDATE_FAILED';
    }
    return report;
  }

  /** 清除 AI 摘要索引（不删除模型文件、不影响主索引与授权） */
  async clear(): Promise<void> {
    this.queue = [];
    this.backend.unload();
    this.activeResolution = null;
    await this.store.clearAll();
    if (this.prefs.enabled) {
      await this.store.setIdentity(this.currentModelKey(), AI_PROMPT_VERSION, AI_POLICY_VERSION,
        AI_EXTRACTOR_VERSION, this.now());
    }
  }

  async compactNow(): Promise<void> {
    if (!this.loaded) {
      return;
    }
    try {
      await this.store.compact(this.now());
    } catch (err) {
      this.lastError = 'COMPACT_FAILED';
    }
  }

  // ------------------------------------------------------------------
  // 生成
  // ------------------------------------------------------------------

  private buildGateContext(manual: boolean, available: boolean, existing: boolean): GateContext {
    const ctx: GateContext = new GateContext();
    ctx.enabled = this.prefs.enabled;
    // 允许规则摘要降级时，无模型也可生成（生成的条目类型为 EXTRACTIVE）
    const ready: boolean = available || this.prefs.degradeToExtractive;
    ctx.modelReady = ready;
    ctx.backendReady = ready;
    ctx.batteryPct = this.runtime.batteryPct();
    ctx.charging = this.runtime.charging();
    ctx.thermalWarning = this.runtime.thermalWarning();
    ctx.foreground = this.runtime.foreground();
    ctx.busy = this.runtime.busy();
    ctx.manual = manual;
    ctx.existingDoc = existing;
    ctx.docCount = this.store.totalCount();
    ctx.maxDocs = this.prefs.maxDocs;
    ctx.quotaExceeded = false;
    return ctx;
  }

  /** 生成单个条目：门控 → 读文本 → 分块 → 模型 → 校验 → 证据 → 写入；失败返回 null（已记 FAILED 或门控原因） */
  private async generateItem(item: AiQueueItem, manual: boolean): Promise<AiSummaryDoc | null> {
    const nowMs: number = this.now();
    const existing: AiSummaryDoc | null = await this.store.findByPathAsync(item.path);
    let resolution: BackendResolution = await this.backend.ensureBackend();
    this.activeResolution = resolution;
    const gateCtx: GateContext = this.buildGateContext(manual, resolution.available,
      existing !== null);
    const gate = canGenerate(gateCtx);
    if (!gate.allowed) {
      this.lastGateReason = gate.reason;
      this.modelError = gateReasonText(gate.reason);
      return null;
    }
    const attempts: number = item.reason === AiQueueReason.RETRY ? item.attempts :
      (existing !== null ? existing.attempts : 0);

    // 读文本（只读、限量）
    let text: string = '';
    let readError: string = '';
    let bytes: number = item.size;
    try {
      const read = await this.source.readText(item.path, AI_MAX_FILE_BYTES);
      bytes = read.bytes;
      if (!read.ok) {
        readError = read.error.length > 0 ? read.error : 'READ_FAILED';
      } else {
        text = read.text;
      }
    } catch (err) {
      readError = 'READ_FAILED';
    }
    if (readError.length > 0) {
      if (readError === 'BINARY') {
        // 二进制 / 非文本内容：标记 UNSUPPORTED（不计失败、不重试）
        return await this.recordNonOk(item, existing, AiSummaryStatus.UNSUPPORTED, nowMs, bytes);
      }
      const code: number = readError === 'DECODE_FAILED' ? AiSummaryError.DECODE_FAILED :
        AiSummaryError.READ_FAILED;
      return await this.recordFailure(item, existing, attempts, code, nowMs);
    }
    if (text.trim().length < AI_MIN_TEXT_CHARS) {
      // 空 / 过短：记录 EMPTY（不调模型、不算失败）
      return await this.recordNonOk(item, existing, AiSummaryStatus.EMPTY, nowMs, bytes);
    }
    if (bytes > AI_MAX_FILE_BYTES) {
      return await this.recordNonOk(item, existing, AiSummaryStatus.TOO_LARGE, nowMs, bytes);
    }

    const chunkRes: ChunkResult = chunkText(text);
    const chunks: TextChunk[] = chunkRes.chunks;
    if (chunks.length === 0) {
      return await this.recordNonOk(item, existing, AiSummaryStatus.EMPTY, nowMs, bytes);
    }
    const ext: string = extOfName(item.path);

    let attempt: AttemptResult = await this.tryModel(item, text, chunks, ext, resolution);
    // 运行期 NPU 失败：命中白名单则降级 CPU 后重试一次
    if (!attempt.ok && resolution.available && attempt.errorName.length > 0) {
      const switched: BackendResolution | null = await this.backend.onGenerateFailed(attempt.errorName);
      if (switched !== null && switched.available) {
        resolution = switched;
        this.activeResolution = switched;
        attempt = await this.tryModel(item, text, chunks, ext, resolution);
      }
    }

    let content: SummaryContent | null = null;
    let generator: AiSummaryGenerator = AiSummaryGenerator.MODEL;
    let evidence: EvidenceItem[] = [];
    let errorCode: number = AiSummaryError.NONE;
    let backendUsed: BackendId = resolution.available ? resolution.backend : BackendId.CPU;
    let artifactId: string = resolution.available ? resolution.artifactId : '';
    let latencyMs: number = 0;
    let tokensIn: number = 0;
    let tokensOut: number = 0;

    if (attempt.ok && attempt.content !== null) {
      content = attempt.content;
      evidence = this.evidenceOf(content, chunks);
      if (this.prefs.saveEvidence && evidence.length === 0) {
        // 模型给出的要点全部找不到原文依据 → 视为校验失败（NO_EVIDENCE）
        attempt.ok = false;
        attempt.errorCode = AiSummaryError.NO_EVIDENCE;
        attempt.errorName = 'NO_EVIDENCE';
        content = null;
      } else {
        latencyMs = attempt.latencyMs;
        tokensIn = attempt.tokensIn;
        tokensOut = attempt.tokensOut;
        backendUsed = attempt.backend;
        artifactId = attempt.artifactId;
      }
    }
    if (content === null) {
      const failCode: number = attempt.errorCode === AiSummaryError.NONE ? AiSummaryError.UNKNOWN :
        attempt.errorCode;
      if (!this.prefs.degradeToExtractive) {
        return await this.recordFailure(item, existing, attempts, failCode, nowMs);
      }
      // 降级：确定性抽取式摘要（界面显示「规则摘要」）
      const extContent: SummaryContent = buildExtractiveSummary(baseNameOf(item.path), text);
      if (extContent.oneLine.length === 0) {
        return await this.recordFailure(item, existing, attempts, AiSummaryError.NO_EVIDENCE, nowMs);
      }
      content = extContent;
      generator = AiSummaryGenerator.EXTRACTIVE;
      errorCode = failCode;
      evidence = this.evidenceOf(content, chunks);
      backendUsed = BackendId.CPU;
      artifactId = '';
    }

    const modelKey: string = this.currentModelKey();
    const doc: AiSummaryDoc = existing !== null ? existing.clone() : new AiSummaryDoc();
    doc.path = item.path;
    doc.rootId = item.rootId.length > 0 ? item.rootId : (existing !== null ? existing.rootId : '');
    doc.docId = existing !== null ? existing.docId : this.store.allocDocId();
    doc.size = item.size > 0 ? item.size : bytes;
    doc.mtimeMs = item.mtimeMs;
    doc.status = AiSummaryStatus.OK;
    doc.generator = generator;
    doc.stale = false;
    doc.truncated = chunkRes.truncated;
    doc.summary = content;
    doc.evidence = this.prefs.saveEvidence ? evidence : [];
    doc.modelKey = modelKey;
    doc.backend = backendUsed;
    doc.artifactId = artifactId;
    doc.promptVersion = AI_PROMPT_VERSION;
    doc.policyVersion = AI_POLICY_VERSION;
    doc.extractorVersion = AI_EXTRACTOR_VERSION;
    doc.fingerprint = fingerprintForFile(doc.size, doc.mtimeMs, modelKey);
    doc.errorCode = errorCode;
    doc.attempts = attempts + 1;
    doc.updatedAt = nowMs;
    doc.latencyMs = latencyMs;
    doc.tokensIn = tokensIn;
    doc.tokensOut = tokensOut;
    try {
      await this.store.upsert(doc, nowMs);
    } catch (err) {
      this.lastError = 'STORE_IO_FAILED';
      return null;
    }
    await this.maybeCompact(nowMs);
    return doc;
  }

  /** 组装证据（模型与抽取式共用）；摘要要点仅保留能找到原文依据的条目 */
  private evidenceOf(content: SummaryContent, chunks: TextChunk[]): EvidenceItem[] {
    const res = assembleEvidence(content.bullets, chunks);
    if (res.keptBullets.length > 0 && res.keptBullets.length !== content.bullets.length) {
      content.bullets = res.keptBullets.slice();
    }
    return res.evidence;
  }

  private async recordFailure(item: AiQueueItem, existing: AiSummaryDoc | null, attempts: number,
    code: number, nowMs: number): Promise<AiSummaryDoc | null> {
    if (attempts + 1 > 6) {
      return null;
    }
    try {
      await this.store.markFailed(item.path, item.rootId, item.size, item.mtimeMs,
        fingerprintForFile(item.size, item.mtimeMs, this.currentModelKey()), code, attempts + 1, nowMs,
        this.currentModelKey(), AI_PROMPT_VERSION, AI_POLICY_VERSION, AI_EXTRACTOR_VERSION);
      await this.maybeCompact(nowMs);
    } catch (err) {
      this.lastError = 'STORE_IO_FAILED';
    }
    this.lastError = aiErrorName(code);
    void existing;
    return null;
  }

  private async recordNonOk(item: AiQueueItem, existing: AiSummaryDoc | null, status: AiSummaryStatus,
    nowMs: number, bytes: number): Promise<AiSummaryDoc> {
    const doc: AiSummaryDoc = existing !== null ? existing.clone() : new AiSummaryDoc();
    doc.path = item.path;
    doc.rootId = item.rootId.length > 0 ? item.rootId : (existing !== null ? existing.rootId : '');
    doc.docId = existing !== null ? existing.docId : this.store.allocDocId();
    doc.size = item.size > 0 ? item.size : bytes;
    doc.mtimeMs = item.mtimeMs;
    doc.status = status;
    doc.generator = AiSummaryGenerator.MODEL;
    doc.stale = false;
    doc.truncated = false;
    doc.summary = new SummaryContent();
    doc.evidence = [];
    doc.modelKey = this.currentModelKey();
    doc.backend = BackendId.CPU;
    doc.artifactId = '';
    doc.promptVersion = AI_PROMPT_VERSION;
    doc.policyVersion = AI_POLICY_VERSION;
    doc.extractorVersion = AI_EXTRACTOR_VERSION;
    doc.fingerprint = fingerprintForFile(doc.size, doc.mtimeMs, this.currentModelKey());
    doc.errorCode = AiSummaryError.NONE;
    doc.attempts = 0;
    doc.updatedAt = nowMs;
    try {
      await this.store.upsert(doc, nowMs);
    } catch (err) {
      this.lastError = 'STORE_IO_FAILED';
    }
    return doc;
  }

  /** 模型生成尝试：逐块生成 → 解析（失败重试 1 次）→ 校验；多块时确定性合并后再次校验 */
  private async tryModel(item: AiQueueItem, text: string, chunks: TextChunk[], ext: string,
    resolution: BackendResolution): Promise<AttemptResult> {
    const out: AttemptResult = new AttemptResult();
    out.backend = resolution.backend;
    const started: number = this.now();
    if (!resolution.available) {
      out.errorCode = AiSummaryError.BACKEND_UNAVAILABLE;
      out.errorName = 'BACKEND_UNAVAILABLE';
      return out;
    }
    const port: SummaryModelPort | null = this.backend.getPort();
    if (port === null) {
      out.errorCode = AiSummaryError.BACKEND_UNAVAILABLE;
      out.errorName = 'BACKEND_UNAVAILABLE';
      return out;
    }
    try {
      await port.load();
    } catch (err) {
      out.errorCode = AiSummaryError.MODEL_LOAD_FAILED;
      out.errorName = backendFailureName(out.errorCode, err, resolution.backend);
      return out;
    }
    out.artifactId = port.info().artifactId;
    const partials: SummaryContent[] = [];
    let lastCode: number = AiSummaryError.NONE;
    let lastErr: Object | null = null;
    for (let i = 0; i < chunks.length; i++) {
      const prompt: string = buildChunkPrompt(ext, baseNameOf(item.path), i, chunks.length, chunks[i].text);
      let parsedContent: SummaryContent | null = null;
      for (let tryIdx = 0; tryIdx < 2 && parsedContent === null; tryIdx++) {
        const opts: GenerateOptions = new GenerateOptions();
        opts.maxTokens = AI_GEN_MAX_TOKENS;
        opts.temperature = 0;
        opts.timeoutMs = genTimeoutFor(resolution.backend, this.currentModelKey() === 'qwen2.5-0.5b-instruct');
        opts.stopAt = ['\n\n'];
        let generated: GeneratedText;
        try {
          generated = await this.generateWithTimeout(port, prompt, opts, () => false);
        } catch (err) {
          lastCode = codeOfError(err);
          lastErr = err;
          const name: string = backendFailureName(lastCode, err, resolution.backend);
          // 运行期 NPU 基础设施类错误：不再重试该块，直接交给上层降级
          if (resolution.backend === BackendId.NPU && name.indexOf('NPU_') === 0) {
            out.errorCode = lastCode;
            out.errorName = name;
            return out;
          }
          continue;
        }
        out.tokensIn += generated.tokensIn;
        out.tokensOut += generated.tokensOut;
        const parsed = parseSummaryOutput(generated.text);
        if (!parsed.ok || parsed.content === null) {
          lastCode = AiSummaryError.PARSE_FAILED;
          continue;
        }
        const validated: ValidationResult = validateSummary(parsed.content, text);
        if (!validated.ok || validated.content === null) {
          lastCode = AiSummaryError.VALIDATE_FAILED;
          continue;
        }
        parsedContent = validated.content;
      }
      if (parsedContent !== null) {
        partials.push(parsedContent);
      }
    }
    if (partials.length === 0) {
      out.errorCode = lastCode === AiSummaryError.NONE ? AiSummaryError.UNKNOWN : lastCode;
      out.errorName = backendFailureName(out.errorCode, lastErr, resolution.backend);
      out.latencyMs = this.now() - started;
      return out;
    }
    let merged: SummaryContent = partials.length === 1 ? partials[0] : mergeSummaries(partials);
    const finalCheck: ValidationResult = validateSummary(merged, text);
    if (!finalCheck.ok || finalCheck.content === null) {
      out.errorCode = AiSummaryError.VALIDATE_FAILED;
      out.errorName = 'VALIDATE_FAILED';
      out.latencyMs = this.now() - started;
      return out;
    }
    merged = finalCheck.content;
    out.ok = true;
    out.content = merged;
    out.latencyMs = this.now() - started;
    return out;
  }

  private generateWithTimeout(port: SummaryModelPort, prompt: string, opts: GenerateOptions,
    shouldCancel: () => boolean): Promise<GeneratedText> {
    return new Promise<GeneratedText>((resolve: (v: GeneratedText) => void,
      reject: (e: Object) => void) => {
      let settled: boolean = false;
      const timer: number = setTimeout(() => {
        if (!settled) {
          settled = true;
          reject(new Error('GENERATE_TIMEOUT'));
        }
      }, opts.timeoutMs > 0 ? opts.timeoutMs : 30000);
      port.generate(prompt, opts, shouldCancel).then((value: GeneratedText) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          resolve(value);
        }
      }).catch((err: Object) => {
        if (!settled) {
          settled = true;
          clearTimeout(timer);
          reject(err instanceof Error ? err : new Error(String(err)));
        }
      });
    });
  }

  // ------------------------------------------------------------------
  // 检索与状态
  // ------------------------------------------------------------------

  /** 检索摘要（不加载模型、不探测后端）；功能关闭时返回 DISABLED 的空结果 */
  async search(query: string, limit: number = AI_SEARCH_LIMIT,
    filter: ((doc: AiSummaryDoc) => boolean) | null = null): Promise<AiSummarySearchResult> {
    if (!this.prefs.enabled) {
      const out: AiSummarySearchResult = new AiSummarySearchResult();
      out.emptyReason = AiEmptyReason.DISABLED;
      return out;
    }
    await this.ensureLoaded();
    if (!this.loaded) {
      const out: AiSummarySearchResult = new AiSummarySearchResult();
      out.emptyReason = AiEmptyReason.NO_SUMMARY;
      return out;
    }
    try {
      const res: AiSummarySearchResult = await this.store.search(query, limit, filter);
      const total: number = this.store.totalCount();
      res.notIndexedCount = this.candidateCount > total ? this.candidateCount - total : 0;
      if (res.hits.length === 0 && res.emptyReason === AiEmptyReason.NO_MATCH && total === 0) {
        res.emptyReason = AiEmptyReason.NO_SUMMARY;
      }
      return res;
    } catch (err) {
      const out: AiSummarySearchResult = new AiSummarySearchResult();
      out.emptyReason = AiEmptyReason.NO_MATCH;
      out.elapsedMs = 0;
      this.lastError = 'SEARCH_FAILED';
      return out;
    }
  }

  getStats(): AiSummaryStats {
    const s: AiSummaryStats = new AiSummaryStats();
    const counts = this.store.getManifest().counts;
    s.total = counts.total;
    s.ok = counts.ok;
    s.failed = counts.failed;
    s.stale = counts.stale;
    s.extractive = counts.extractive;
    s.truncated = counts.truncated;
    s.pending = this.queue.length;
    s.diskBytes = 0;
    s.quotaBytes = AI_STORAGE_QUOTA_BYTES;
    s.maxDocs = this.prefs.maxDocs > 0 ? this.prefs.maxDocs : AI_MAX_DOCS;
    s.modelKey = this.currentModelKey();
    s.modelReady = this.activeResolution !== null && this.activeResolution.available;
    s.activeBackend = this.prefs.activeBackend;
    s.fallbackReason = this.prefs.fallbackReason;
    s.forceCpu = this.prefs.forceCpu;
    s.enabled = this.prefs.enabled;
    s.lastError = this.lastError.length > 0 ? this.lastError : this.modelError;
    s.updatedAt = this.now();
    return s;
  }

  /** 待生成候选数（未生成摘要的文本文件数；用于空态提示） */
  notIndexedCount(): number {
    const total: number = this.store.totalCount();
    return this.candidateCount > total ? this.candidateCount - total : 0;
  }

  isLargeMode(): boolean {
    return this.loaded && !this.store.isMemoryMode();
  }

  /** 后端状态（给模型面板 / 设置分区展示用；不触发探测） */
  currentResolution(): BackendResolution | null {
    return this.activeResolution;
  }

  /** 手动重新探测 NPU（由模型面板按钮触发；解析器不支持时返回 null） */
  async refreshBackend(): Promise<BackendResolution | null> {
    try {
      const res: BackendResolution = await this.backend.ensureBackend(true);
      this.activeResolution = res;
      return res;
    } catch (err) {
      return null;
    }
  }
}

function baseNameOf(path: string): string {
  const idx: number = path.lastIndexOf('/');
  return idx >= 0 ? path.substring(idx + 1) : path;
}

function extOfName(path: string): string {
  const base: string = baseNameOf(path);
  const dot: number = base.lastIndexOf('.');
  if (dot <= 0 || dot === base.length - 1) {
    return '';
  }
  return base.substring(dot + 1).toLowerCase();
}

