/**
 * AI 摘要：后端解析与自动降级（设计方案 §2.5.5，v1.2 核心）
 * ------------------------------------------------------------------
 * 职责：探测 NPU（L0 系统 / L1 框架 / L2 自检）→ 选择后端（NPU 优先）→ 选变体 →
 *       绑定 SummaryModelPort；运行期命中降级白名单时卸载 NPU、切 CPU 并在本次会话固定；
 *       仅在用户「重新检测 NPU」或重探条件满足时重探。
 * 不依赖 Kit：探测端口 / 后端 / 注册表 / 已安装列表全部注入，可在 Node 单测（F11–F15）。
 */
import {
  ArtifactMeta,
  BackendId,
  BackendResolution,
  makeArtifactId,
  ModelEntry,
  ModelVariant,
  NpuFrameworkInfo,
  NpuProbeResult,
  NpuReason,
  NpuSelfTestInfo,
  NpuSystemInfo
} from '../core/AiBackendModels';
import { classifyNpu, needReprobe } from '../core/NpuPolicy';
import { AI_ENGINE_VERSION } from '../core/AiSummaryLimits';
import { COUNTED_FALLBACK_CONSECUTIVE, COUNTED_FALLBACK_WINDOW, resolveVariant, shouldFallback } from '../core/BackendPolicy';
import { GenerateOptions, GeneratedText, ModelRegistryPort, NpuProbePort, SummaryBackend,
  SummaryModelPort } from '../core/SummaryModelPort';
import { AiPrefsPort, AiSummaryPrefs } from './AiSummaryPrefs';

/** 已安装模型变体查询（生产实现读取 filesDir/models/<artifactId>/install.json） */
export interface InstalledVariantsPort {
  list(): Promise<string[]>;

  /** 变体安装目录（绝对路径）；未安装返回空串 */
  dirOf(artifactId: string): string;
}

/** 把一个后端 + 已安装变体包装为上层使用的 SummaryModelPort */
export class BoundModelPort implements SummaryModelPort {
  private backendImpl: SummaryBackend;
  private artifactDir: string;
  private meta: ArtifactMeta;

  constructor(backend: SummaryBackend, artifactDir: string, meta: ArtifactMeta) {
    this.backendImpl = backend;
    this.artifactDir = artifactDir;
    this.meta = meta;
  }

  backend(): BackendId {
    return this.backendImpl.id();
  }

  info(): ArtifactMeta {
    return this.meta;
  }

  async load(): Promise<void> {
    if (this.backendImpl.isLoaded()) {
      return;
    }
    await this.backendImpl.load(this.artifactDir, this.meta);
  }

  unload(): void {
    this.backendImpl.unload();
  }

  isLoaded(): boolean {
    return this.backendImpl.isLoaded();
  }

  generate(prompt: string, opts: GenerateOptions, shouldCancel: () => boolean): Promise<GeneratedText> {
    return this.backendImpl.generate(prompt, opts, shouldCancel);
  }
}

function metaOfVariant(entry: ModelEntry, variant: ModelVariant, engineVersion: string): ArtifactMeta {
  const meta: ArtifactMeta = new ArtifactMeta();
  meta.artifactId = makeArtifactId(entry.modelKey, variant);
  meta.modelKey = entry.modelKey;
  meta.variant = variant.variant;
  meta.soc = variant.soc;
  meta.engineMin = variant.engineMin;
  meta.quant = variant.quant;
  meta.engineVersion = engineVersion;
  meta.installedAt = 0;
  return meta;
}

/** 选择 NPU 候选变体（用于 L1 / L2 探测时取 engineMin 与已安装路径） */
function npuVariantFor(entry: ModelEntry | null, soc: string): ModelVariant | null {
  if (entry === null) {
    return null;
  }
  for (let i = 0; i < entry.variants.length; i++) {
    const v: ModelVariant = entry.variants[i];
    if (v.variant === BackendId.NPU && (soc.length === 0 || v.soc === soc)) {
      return v;
    }
  }
  return null;
}

export class AiBackendResolver {
  private registry: ModelRegistryPort;
  private installed: InstalledVariantsPort;
  private probePort: NpuProbePort;
  private prefsPort: AiPrefsPort;
  private now: () => number;
  private npuBackend: SummaryBackend | null;
  private cpuBackend: SummaryBackend | null;
  private resolution: BackendResolution | null = null;
  private port: BoundModelPort | null = null;
  private consecutiveNpuFailures: number = 0;
  private npuFailureTimes: number[] = [];
  /** 本会话已降级为 CPU（降级后固定，不再自动尝试 NPU） */
  private sessionFallback: boolean = false;
  private lastFallbackReason: string = '';
  private cachedProbe: NpuProbeResult | null = null;
  private cachedSystem: NpuSystemInfo | null = null;
  private cachedEngineVersion: string = AI_ENGINE_VERSION;

  constructor(registry: ModelRegistryPort, installed: InstalledVariantsPort, probePort: NpuProbePort,
    prefsPort: AiPrefsPort, cpuBackend: SummaryBackend | null, npuBackend: SummaryBackend | null,
    now: () => number) {
    this.registry = registry;
    this.installed = installed;
    this.probePort = probePort;
    this.prefsPort = prefsPort;
    this.cpuBackend = cpuBackend;
    this.npuBackend = npuBackend;
    this.now = now;
  }

  getResolution(): BackendResolution | null {
    return this.resolution;
  }

  getPort(): SummaryModelPort | null {
    if (this.port === null) {
      return null;
    }
    return this.port;
  }

  /** 当前模型键：偏好优先，否则取注册表第一个条目 */
  private resolveModelKey(prefs: AiSummaryPrefs): ModelEntry | null {
    const entries: ModelEntry[] = this.registry.entries();
    if (entries.length === 0) {
      return null;
    }
    if (prefs.modelKey.length > 0) {
      for (let i = 0; i < entries.length; i++) {
        if (entries[i].modelKey === prefs.modelKey) {
          return entries[i];
        }
      }
    }
    return entries[0];
  }

  /**
   * 解析可用后端（带缓存）。只在需要生成时调用；不阻塞 UI / 检索。
   * 任何异常都被吞掉并转为「无可用后端」，绝不上抛到主流程。
   */
  async ensureBackend(force: boolean = false): Promise<BackendResolution> {
    try {
      return await this.ensureBackendInner(force);
    } catch (err) {
      const res: BackendResolution = new BackendResolution();
      res.backend = BackendId.CPU;
      res.available = false;
      res.reason = 'BACKEND_UNAVAILABLE';
      res.fallbackReason = 'BACKEND_UNAVAILABLE';
      this.resolution = res;
      this.port = null;
      return res;
    }
  }

  private async ensureBackendInner(force: boolean): Promise<BackendResolution> {
    const prefs: AiSummaryPrefs = await this.prefsPort.load();
    const entry: ModelEntry | null = this.resolveModelKey(prefs);
    if (this.resolution !== null && !force && this.resolution.available) {
      return this.resolution;
    }
    const nowMs: number = this.now();
    if (entry === null) {
      const res: BackendResolution = new BackendResolution();
      res.reason = 'NO_MODEL';
      res.available = false;
      res.backend = BackendId.CPU;
      this.resolution = res;
      return res;
    }
    const installedIds: string[] = await this.safeInstalledIds();
    // 用户强制 CPU / 本会话已运行期降级：不再探测 NPU，直接解析 CPU 变体
    if (prefs.forceCpu || this.sessionFallback) {
      const fbProbe: NpuProbeResult = prefs.npuProbe !== null ? prefs.npuProbe
        : (this.cachedProbe !== null ? this.cachedProbe : new NpuProbeResult());
      const fbSys: NpuSystemInfo = this.cachedSystem !== null ? this.cachedSystem : new NpuSystemInfo();
      return this.resolveCpu(entry, prefs, fbProbe, fbSys, installedIds);
    }
    let sysInfo: NpuSystemInfo;
    try {
      sysInfo = await this.probePort.systemInfo();
    } catch (err) {
      sysInfo = new NpuSystemInfo();
      sysInfo.soc = 'unknown';
    }
    this.cachedSystem = sysInfo;

    let probe: NpuProbeResult | null = prefs.npuProbe;
    const cachedOk: boolean = probe !== null && !force && !this.sessionFallback &&
      !needReprobe(probe, nowMs, sysInfo.soc, sysInfo.systemVersion, this.cachedEngineVersion);
    if (!cachedOk || probe === null) {
      probe = await this.runProbe(entry, sysInfo, installedIds, nowMs);
      prefs.npuProbe = probe;
      await this.safeSavePrefs(prefs);
    }
    const probeRes: NpuProbeResult = probe;
    this.cachedProbe = probeRes;

    // 解析后端：强制 CPU / 已降级 / 探测不可用 / 无 NPU 后端实现 → CPU
    if (!prefs.forceCpu && !this.sessionFallback && probeRes.available && this.npuBackend !== null) {
      const npuRes = resolveVariant(entry, BackendId.NPU, sysInfo.soc, probeRes.engineVersion, installedIds);
      const npuVariant: ModelVariant | null = npuVariantFor(entry, sysInfo.soc);
      if (npuRes.ok && npuVariant !== null) {
        const meta: ArtifactMeta = metaOfVariant(entry, npuVariant, probeRes.engineVersion);
        this.port = new BoundModelPort(this.npuBackend, this.installed.dirOf(npuRes.artifactId), meta);
        const res: BackendResolution = new BackendResolution();
        res.backend = BackendId.NPU;
        res.artifactId = npuRes.artifactId;
        res.probe = probeRes;
        res.available = true;
        res.reason = '';
        res.fallbackReason = '';
        this.resolution = res;
        return res;
      }
    }
    return this.resolveCpu(entry, prefs, probeRes, sysInfo, installedIds);
  }

  private async resolveCpu(entry: ModelEntry, prefs: AiSummaryPrefs, probeRes: NpuProbeResult,
    sysInfo: NpuSystemInfo, installedIds: string[]): Promise<BackendResolution> {
    const cpuRes = resolveVariant(entry, BackendId.CPU, sysInfo.soc, probeRes.engineVersion, installedIds);
    const res: BackendResolution = new BackendResolution();
    res.backend = BackendId.CPU;
    res.probe = probeRes;
    if (cpuRes.ok && this.cpuBackend !== null) {
      const cpuVariant: ModelVariant = this.cpuVariantOf(entry, cpuRes.artifactId);
      const meta: ArtifactMeta = metaOfVariant(entry, cpuVariant, probeRes.engineVersion);
      this.port = new BoundModelPort(this.cpuBackend, this.installed.dirOf(cpuRes.artifactId), meta);
      res.artifactId = cpuRes.artifactId;
      res.available = true;
      res.reason = '';
      res.fallbackReason = prefs.forceCpu ? 'FORCE_CPU' :
        (this.sessionFallback ? this.lastFallbackReason : (probeRes.available ? '' : probeRes.reason));
      if (res.fallbackReason.length > 0 &&
        (prefs.activeBackend !== BackendId.CPU || prefs.fallbackReason !== res.fallbackReason)) {
        prefs.activeBackend = BackendId.CPU;
        prefs.fallbackReason = res.fallbackReason;
        await this.safeSavePrefs(prefs);
      }
      this.resolution = res;
      return res;
    }
    res.available = false;
    res.artifactId = '';
    res.reason = cpuRes.reason;
    res.fallbackReason = probeRes.available ? cpuRes.reason : probeRes.reason;
    this.port = null;
    this.resolution = res;
    return res;
  }

  private cpuVariantOf(entry: ModelEntry, artifactId: string): ModelVariant {
    for (let i = 0; i < entry.variants.length; i++) {
      const v: ModelVariant = entry.variants[i];
      if (v.variant === BackendId.CPU && makeArtifactId(entry.modelKey, v) === artifactId) {
        return v;
      }
    }
    return entry.variants[0];
  }

  private async runProbe(entry: ModelEntry, sysInfo: NpuSystemInfo, installedIds: string[],
    nowMs: number): Promise<NpuProbeResult> {
    let l1: NpuFrameworkInfo | null = null;
    let l2: NpuSelfTestInfo | null = null;
    const npuVariant: ModelVariant | null = npuVariantFor(entry, sysInfo.soc);
    if (this.npuBackend !== null && !sysInfo.isEmulator && sysInfo.soc.length > 0 &&
      sysInfo.soc !== 'unknown') {
      try {
        l1 = await this.npuBackend.probeFramework();
        if (npuVariant !== null && npuVariant.engineMin.length > 0 && l1.engineMin.length === 0) {
          l1.engineMin = npuVariant.engineMin;
        }
      } catch (err) {
        l1 = new NpuFrameworkInfo();
        l1.engineLoadable = false;
        l1.abiOk = false;
      }
    }
    if (l1 !== null && l1.engineLoadable && l1.abiOk && npuVariant !== null) {
      const artifactId: string = makeArtifactId(entry.modelKey, npuVariant);
      const npuImpl: SummaryBackend | null = this.npuBackend;
      if (installedIds.indexOf(artifactId) >= 0 && npuImpl !== null) {
        try {
          const meta: ArtifactMeta = metaOfVariant(entry, npuVariant,
            l1.engineVersion.length > 0 ? l1.engineVersion : AI_ENGINE_VERSION);
          l2 = await npuImpl.selfTest(this.installed.dirOf(artifactId), meta);
        } catch (err) {
          l2 = new NpuSelfTestInfo();
          l2.ran = true;
          l2.ok = false;
          l2.reason = 'SELF_TEST_FAILED';
        }
      }
    }
    if (l1 !== null && l1.engineVersion.length > 0) {
      this.cachedEngineVersion = l1.engineVersion;
    }
    const res: NpuProbeResult = classifyNpu(sysInfo, l1, l2);
    res.probedAt = nowMs;
    return res;
  }

  /** 手动「重新检测 NPU」：强制重探并清空会话降级状态 */
  async reprobeNpu(): Promise<NpuProbeResult> {
    this.sessionFallback = false;
    this.lastFallbackReason = '';
    this.consecutiveNpuFailures = 0;
    this.npuFailureTimes = [];
    this.resolution = null;
    this.port = null;
    const res: BackendResolution = await this.ensureBackend(true);
    if (res.probe !== null) {
      return res.probe;
    }
    const fallback: NpuProbeResult = new NpuProbeResult();
    fallback.available = false;
    fallback.reason = NpuReason.UNKNOWN;
    fallback.probedAt = this.now();
    return fallback;
  }

  /**
   * 运行期生成失败时调用：若错误码命中降级白名单（立即 / 计次）则切换到 CPU 后端并返回新解析结果；
   * 否则返回 null（按普通失败处理，不切后端）。CPU 后端失败不再降级。
   */
  async onGenerateFailed(code: string): Promise<BackendResolution | null> {
    if (this.resolution === null || this.resolution.backend !== BackendId.NPU) {
      return null;
    }
    // 不在降级白名单的内容 / 业务类错误：按普通失败处理，不计入 NPU 故障计数
    if (!shouldFallback(code, COUNTED_FALLBACK_CONSECUTIVE, COUNTED_FALLBACK_WINDOW)) {
      return null;
    }
    const nowMs: number = this.now();
    this.consecutiveNpuFailures += 1;
    this.npuFailureTimes.push(nowMs);
    // 只保留 24h 窗口内的失败
    const cutoff: number = nowMs - 24 * 3600 * 1000;
    const recent: number[] = [];
    for (let i = 0; i < this.npuFailureTimes.length; i++) {
      if (this.npuFailureTimes[i] >= cutoff) {
        recent.push(this.npuFailureTimes[i]);
      }
    }
    this.npuFailureTimes = recent;
    if (!shouldFallback(code, this.consecutiveNpuFailures, recent.length)) {
      return null;
    }
    if (this.npuBackend !== null) {
      try {
        this.npuBackend.unload();
      } catch (err) {
        void err;
      }
    }
    this.sessionFallback = true;
    this.lastFallbackReason = code;
    this.resolution = null;
    this.port = null;
    const prefs: AiSummaryPrefs = await this.prefsPort.load();
    prefs.activeBackend = BackendId.CPU;
    prefs.fallbackReason = code;
    await this.safeSavePrefs(prefs);
    return await this.ensureBackend(false);
  }

  /** 卸载当前后端（释放内存；用于空闲卸载 / 关闭功能 / 清除索引） */
  unload(): void {
    if (this.port !== null) {
      try {
        this.port.unload();
      } catch (err) {
        void err;
      }
    }
    this.port = null;
  }

  /** 强制下一次 ensureBackend 重新解析（例如换了模型 / 删了变体） */
  invalidate(): void {
    this.resolution = null;
    this.port = null;
  }

  private async safeInstalledIds(): Promise<string[]> {
    try {
      const ids: string[] = await this.installed.list();
      if (!Array.isArray(ids)) {
        return [];
      }
      return ids;
    } catch (err) {
      return [];
    }
  }

  private async safeSavePrefs(prefs: AiSummaryPrefs): Promise<void> {
    try {
      await this.prefsPort.save(prefs);
    } catch (err) {
      void err;
    }
  }
}
