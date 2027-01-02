/**
 * AI 摘要：偏好模型与编解码（纯逻辑，无 Kit 依赖）
 * ------------------------------------------------------------------
 * 持久化由 services/AiPrefsStore.ets 用 Preferences 完成；本文件只定义数据结构、
 * 端口接口、内存实现（测试用）与 JSON 编解码（容错：任何非法字段回落默认值）。
 */
import { BackendId, NpuProbeResult, NpuReason } from '../core/AiBackendModels';
import { AI_EXTRACTOR_VERSION, AI_POLICY_VERSION, AI_PROMPT_VERSION, AI_MAX_DOCS } from '../core/AiSummaryLimits';

export const AI_PREFS_FILE: string = 'flashfind-ai-prefs';

export class AiSummaryPrefs {
  /** AI 摘要功能总开关（默认关闭） */
  enabled: boolean = false;
  /** 独占：只使用 CPU 推理（省电 / 排查） */
  forceCpu: boolean = false;
  /** 保存原文依据（evidence）；关闭后新条目不带证据，compact 时清空旧证据 */
  saveEvidence: boolean = true;
  /** 模型失败时是否允许降级为确定性抽取式摘要（界面显示「规则摘要」） */
  degradeToExtractive: boolean = true;
  /** 不参与 AI 摘要的索引位置（逐根排除） */
  excludedRootIds: string[] = [];
  /** 当前使用的模型键（空表示未选择） */
  modelKey: string = '';
  /** 上次解析出的后端 */
  activeBackend: BackendId = BackendId.CPU;
  /** 最近一次降级原因（回切成功后清空） */
  fallbackReason: string = '';
  /** NPU 探测缓存 */
  npuProbe: NpuProbeResult | null = null;
  /** 条数上限（默认 AI_MAX_DOCS；用户可显式提高至 AI_MAX_DOCS_HARD） */
  maxDocs: number = AI_MAX_DOCS;
}

export interface AiPrefsPort {
  load(): Promise<AiSummaryPrefs>;

  save(prefs: AiSummaryPrefs): Promise<void>;
}

/** 内存实现（单测 / 降级用） */
export class MemoryAiPrefs implements AiPrefsPort {
  private data: AiSummaryPrefs = new AiSummaryPrefs();

  async load(): Promise<AiSummaryPrefs> {
    return clonePrefs(this.data);
  }

  async save(prefs: AiSummaryPrefs): Promise<void> {
    this.data = clonePrefs(prefs);
  }
}

export function clonePrefs(p: AiSummaryPrefs): AiSummaryPrefs {
  const out: AiSummaryPrefs = new AiSummaryPrefs();
  out.enabled = p.enabled === true;
  out.forceCpu = p.forceCpu === true;
  out.saveEvidence = p.saveEvidence !== false;
  out.degradeToExtractive = p.degradeToExtractive !== false;
  out.excludedRootIds = Array.isArray(p.excludedRootIds) ? p.excludedRootIds.slice() : [];
  out.modelKey = typeof p.modelKey === 'string' ? p.modelKey : '';
  out.activeBackend = p.activeBackend === BackendId.NPU ? BackendId.NPU : BackendId.CPU;
  out.fallbackReason = typeof p.fallbackReason === 'string' ? p.fallbackReason : '';
  out.npuProbe = p.npuProbe === null || p.npuProbe === undefined ? null : cloneProbe(p.npuProbe);
  const md: number = typeof p.maxDocs === 'number' && p.maxDocs > 0 ? Math.floor(p.maxDocs) : AI_MAX_DOCS;
  out.maxDocs = md;
  return out;
}

function cloneProbe(probe: NpuProbeResult): NpuProbeResult {
  const out: NpuProbeResult = new NpuProbeResult();
  out.available = probe.available === true;
  out.reason = probe.reason;
  out.soc = probe.soc;
  out.systemVersion = probe.systemVersion;
  out.cannVersion = probe.cannVersion;
  out.engineVersion = probe.engineVersion;
  out.probedAt = probe.probedAt;
  return out;
}

interface PrefsJson {
  enabled?: boolean;
  forceCpu?: boolean;
  saveEvidence?: boolean;
  degradeToExtractive?: boolean;
  excludedRootIds?: string[];
  modelKey?: string;
  activeBackend?: string;
  fallbackReason?: string;
  npuProbe?: ProbeJson | null;
  maxDocs?: number;
}

interface ProbeJson {
  available?: boolean;
  reason?: string;
  soc?: string;
  systemVersion?: string;
  cannVersion?: string;
  engineVersion?: string;
  probedAt?: number;
}

export function serializePrefs(p: AiSummaryPrefs): string {
  const probe: ProbeJson | null = p.npuProbe === null ? null : {
    available: p.npuProbe.available,
    reason: p.npuProbe.reason as string,
    soc: p.npuProbe.soc,
    systemVersion: p.npuProbe.systemVersion,
    cannVersion: p.npuProbe.cannVersion,
    engineVersion: p.npuProbe.engineVersion,
    probedAt: p.npuProbe.probedAt
  };
  const raw: PrefsJson = {
    enabled: p.enabled,
    forceCpu: p.forceCpu,
    saveEvidence: p.saveEvidence,
    degradeToExtractive: p.degradeToExtractive,
    excludedRootIds: p.excludedRootIds,
    modelKey: p.modelKey,
    activeBackend: p.activeBackend as string,
    fallbackReason: p.fallbackReason,
    npuProbe: probe,
    maxDocs: p.maxDocs
  };
  return JSON.stringify(raw);
}

function reasonFromString(value: string): NpuReason {
  switch (value) {
    case 'OK':
      return NpuReason.OK;
    case 'NO_NPU_SOC':
      return NpuReason.NO_NPU_SOC;
    case 'CANN_NO_NPU':
      return NpuReason.CANN_NO_NPU;
    case 'CANN_TOO_OLD':
      return NpuReason.CANN_TOO_OLD;
    case 'EMULATOR':
      return NpuReason.EMULATOR;
    case 'ENGINE_LOAD_FAILED':
      return NpuReason.ENGINE_LOAD_FAILED;
    case 'ENGINE_ABI_MISMATCH':
      return NpuReason.ENGINE_ABI_MISMATCH;
    case 'NO_VARIANT_FOR_SOC':
      return NpuReason.NO_VARIANT_FOR_SOC;
    case 'NPU_ALLOC_FAILED':
      return NpuReason.NPU_ALLOC_FAILED;
    case 'NPU_DEVICE_LOST':
      return NpuReason.NPU_DEVICE_LOST;
    case 'NPU_GENERATE_TIMEOUT':
      return NpuReason.NPU_GENERATE_TIMEOUT;
    case 'NPU_BUSY':
      return NpuReason.NPU_BUSY;
    case 'NPU_THERMAL':
      return NpuReason.NPU_THERMAL;
    case 'BACKEND_UNAVAILABLE':
      return NpuReason.BACKEND_UNAVAILABLE;
    case 'ENGINE_TOO_OLD':
      return NpuReason.ENGINE_TOO_OLD;
    case 'NPU_INIT_FAILED':
      return NpuReason.NPU_INIT_FAILED;
    case 'NPU_OOM':
      return NpuReason.NPU_OOM;
    case 'SELF_TEST_FAILED':
      return NpuReason.SELF_TEST_FAILED;
    default:
      return NpuReason.UNKNOWN;
  }
}

/** 容错解析：任何字段缺失 / 类型不符回落默认值；整体损坏时返回全新默认偏好 */
export function parsePrefs(text: string): AiSummaryPrefs {
  const out: AiSummaryPrefs = new AiSummaryPrefs();
  if (typeof text !== 'string' || text.trim().length === 0) {
    return out;
  }
  let raw: PrefsJson;
  try {
    raw = JSON.parse(text) as PrefsJson;
  } catch (err) {
    return out;
  }
  if (raw === null || typeof raw !== 'object' || Array.isArray(raw)) {
    return out;
  }
  out.enabled = raw.enabled === true;
  out.forceCpu = raw.forceCpu === true;
  out.saveEvidence = raw.saveEvidence !== false;
  out.degradeToExtractive = raw.degradeToExtractive !== false;
  if (Array.isArray(raw.excludedRootIds)) {
    const ids: string[] = [];
    for (let i = 0; i < raw.excludedRootIds.length; i++) {
      const id: string = raw.excludedRootIds[i];
      if (typeof id === 'string' && id.length > 0 && ids.indexOf(id) < 0) {
        ids.push(id);
      }
    }
    out.excludedRootIds = ids;
  }
  out.modelKey = typeof raw.modelKey === 'string' ? raw.modelKey : '';
  out.activeBackend = raw.activeBackend === 'npu' ? BackendId.NPU : BackendId.CPU;
  out.fallbackReason = typeof raw.fallbackReason === 'string' ? raw.fallbackReason : '';
  if (typeof raw.maxDocs === 'number' && Number.isFinite(raw.maxDocs) && raw.maxDocs > 0) {
    out.maxDocs = Math.floor(Math.min(raw.maxDocs, AI_MAX_DOCS * 4));
  }
  if (raw.npuProbe !== null && raw.npuProbe !== undefined && typeof raw.npuProbe === 'object') {
    const p: ProbeJson = raw.npuProbe;
    const res: NpuProbeResult = new NpuProbeResult();
    res.available = p.available === true;
    res.reason = reasonFromString(typeof p.reason === 'string' ? p.reason : '');
    res.soc = typeof p.soc === 'string' ? p.soc : '';
    res.systemVersion = typeof p.systemVersion === 'string' ? p.systemVersion : '';
    res.cannVersion = typeof p.cannVersion === 'string' ? p.cannVersion : '';
    res.engineVersion = typeof p.engineVersion === 'string' ? p.engineVersion : '';
    res.probedAt = typeof p.probedAt === 'number' && Number.isFinite(p.probedAt) ? Math.floor(p.probedAt) : 0;
    out.npuProbe = res;
  }
  return out;
}

/** 版本三元组（与 manifest 比对，判断是否需要全量 stale） */
export class VersionIdentity {
  modelKey: string = '';
  promptVersion: number = AI_PROMPT_VERSION;
  policyVersion: number = AI_POLICY_VERSION;
  extractorVersion: number = AI_EXTRACTOR_VERSION;
}
