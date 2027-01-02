/**
 * AI 摘要：后端与模型变体数据模型（设计方案 §2.5.3 / §2.5.4 / §10.3）
 * ------------------------------------------------------------------
 * 纯数据结构与枚举，不依赖 ArkTS 运行时与系统 Kit，Node 可测。
 */

/** 推理后端：NPU（内置 cann-local-lm）或 CPU（自动降级路径） */
export enum BackendId {
  NPU = 'npu',
  CPU = 'cpu'
}

/** NPU 不可用 / 降级原因码（与设计方案 §2.5.4 / §2.5.5 一一对应） */
export enum NpuReason {
  OK = 'OK',
  NO_NPU_SOC = 'NO_NPU_SOC',
  CANN_NO_NPU = 'CANN_NO_NPU',
  CANN_TOO_OLD = 'CANN_TOO_OLD',
  EMULATOR = 'EMULATOR',
  ENGINE_LOAD_FAILED = 'ENGINE_LOAD_FAILED',
  ENGINE_ABI_MISMATCH = 'ENGINE_ABI_MISMATCH',
  NO_VARIANT_FOR_SOC = 'NO_VARIANT_FOR_SOC',
  ENGINE_TOO_OLD = 'ENGINE_TOO_OLD',
  NPU_INIT_FAILED = 'NPU_INIT_FAILED',
  NPU_OOM = 'NPU_OOM',
  NPU_ALLOC_FAILED = 'NPU_ALLOC_FAILED',
  NPU_DEVICE_LOST = 'NPU_DEVICE_LOST',
  NPU_GENERATE_TIMEOUT = 'NPU_GENERATE_TIMEOUT',
  NPU_BUSY = 'NPU_BUSY',
  NPU_THERMAL = 'NPU_THERMAL',
  SELF_TEST_FAILED = 'SELF_TEST_FAILED',
  BACKEND_UNAVAILABLE = 'BACKEND_UNAVAILABLE',
  UNKNOWN = 'UNKNOWN'
}

/** L0 系统侧探测原始结果（不加载引擎 .so） */
export class NpuSystemInfo {
  soc: string = '';
  cannVersion: string = '';
  systemVersion: string = '';
  isEmulator: boolean = false;
}

/** L1 框架侧探测原始结果 */
export class NpuFrameworkInfo {
  engineLoadable: boolean = false;
  abiOk: boolean = true;
  engineVersion: string = '';
  engineMin: string = '';
}

/** L2 运行自检原始结果（加载 NPU 变体并生成 ≤ 8 token） */
export class NpuSelfTestInfo {
  ran: boolean = false;
  ok: boolean = false;
  reason: string = '';
}

/** 三层探测汇总结果，缓存到 AI 偏好 */
export class NpuProbeResult {
  available: boolean = false;
  reason: NpuReason = NpuReason.UNKNOWN;
  soc: string = '';
  systemVersion: string = '';
  cannVersion: string = '';
  engineVersion: string = '';
  probedAt: number = 0;
}

/** 模型变体（同一 modelKey 下按 SoC / 引擎版本登记） */
export class ModelVariant {
  variant: BackendId = BackendId.CPU;
  /** npu 变体必填：目标 SoC，如 kirin_x90 */
  soc: string = '';
  /** npu 变体必填：要求的最低引擎版本 */
  engineMin: string = '';
  quant: string = '';
  bytes: number = 0;
  sha256: string = '';
  /** 仅 https:// */
  sources: string[] = [];
  /** 下载包内预期文件数（解包校验的清单放在包内 manifest.json，此处仅作展示与前置检查） */
  fileCount: number = 1;
  /** 产物是否已在注册表完成核验（未核验的变体不可下载、不可加载） */
  verified: boolean = false;
}

/** 逻辑模型条目 */
export class ModelEntry {
  modelKey: string = '';
  displayName: string = '';
  params: number = 0;
  license: string = '';
  recommendNote: string = '';
  variants: ModelVariant[] = [];
}

/** 安装后的变体元信息（install.json 与 manifest.artifacts 共用） */
export class ArtifactMeta {
  artifactId: string = '';
  modelKey: string = '';
  variant: BackendId = BackendId.CPU;
  soc: string = '';
  engineMin: string = '';
  quant: string = '';
  engineVersion: string = '';
  installedAt: number = 0;
}

/** 变体解析结果（BackendPolicy.resolveVariant） */
export class VariantResolution {
  ok: boolean = false;
  artifactId: string = '';
  reason: string = '';
}

/** 后端解析结果（AiBackendResolver 产出，UI 与生成队列共用） */
export class BackendResolution {
  backend: BackendId = BackendId.CPU;
  artifactId: string = '';
  probe: NpuProbeResult | null = null;
  fallbackReason: string = '';
  available: boolean = false;
  /** 解析失败原因：NO_VARIANT / ENGINE_TOO_OLD / NOT_INSTALLED 等 */
  reason: string = '';
}

/** 由模型键 + 变体计算稳定 artifactId（sha256 前 8 位；未核验时用 00000000 占位） */
export function makeArtifactId(modelKey: string, variant: ModelVariant): string {
  const shortHash: string = variant.sha256.length >= 8 ? variant.sha256.substring(0, 8).toLowerCase() : '00000000';
  return modelKey + '@' + variant.variant + ':' + shortHash;
}

/** 模型展示名（modelKey → 可读名称），未知键原样返回 */
export function modelDisplayName(modelKey: string): string {
  if (modelKey === 'qwen2.5-1.5b-instruct') {
    return 'Qwen2.5-1.5B-Instruct';
  }
  if (modelKey === 'qwen2.5-0.5b-instruct') {
    return 'Qwen2.5-0.5B-Instruct';
  }
  return modelKey;
}
