/**
 * 后端选择与自动降级策略（纯函数，设计方案 §2.5.3 / §2.5.5）
 * ------------------------------------------------------------------
 * - shouldFallback：错误码白名单（立即降级 / 计次降级 / 不降级）。
 * - resolveVariant：按 modelKey 的变体表 + 目标后端 + SoC + 引擎版本 + 已安装集合选出可用变体。
 */
import { BackendId, makeArtifactId, ModelEntry, ModelVariant, VariantResolution } from './AiBackendModels';
import { compareVersion } from './NpuPolicy';

/** 立即降级并记住（命中任一即切 CPU 并固定本会话） */
export const IMMEDIATE_FALLBACK_CODES: string[] = [
  'NO_NPU_SOC', 'CANN_NO_NPU', 'CANN_TOO_OLD', 'EMULATOR', 'ENGINE_LOAD_FAILED', 'ENGINE_ABI_MISMATCH',
  'NO_VARIANT_FOR_SOC', 'ENGINE_TOO_OLD', 'NPU_INIT_FAILED', 'NPU_OOM', 'NPU_ALLOC_FAILED', 'NPU_DEVICE_LOST',
  'SELF_TEST_FAILED'
];

/** 计次降级：同一会话连续 2 次，或 24h 内累计 3 次 */
export const COUNTED_FALLBACK_CODES: string[] = ['NPU_GENERATE_TIMEOUT', 'NPU_BUSY', 'NPU_THERMAL'];
export const COUNTED_FALLBACK_CONSECUTIVE: number = 2;
export const COUNTED_FALLBACK_WINDOW: number = 3;

/** 明确不降级的内容 / 业务错误（CPU 侧同名错误也不降级） */
export const NEVER_FALLBACK_CODES: string[] = [
  'CANCELLED', 'PARSE_FAILED', 'VALIDATE_FAILED', 'NO_EVIDENCE', 'READ_FAILED', 'DECODE_FAILED',
  'GENERATE_TIMEOUT', 'DISK_FULL', 'QUOTA_EXCEEDED'
];

/** 降级判定：返回 true 表示应切换到 CPU 后端 */
export function shouldFallback(code: string, consecutiveInSession: number = 0, failuresInWindow24h: number = 0): boolean {
  if (typeof code !== 'string' || code.length === 0) {
    return false;
  }
  if (IMMEDIATE_FALLBACK_CODES.indexOf(code) >= 0) {
    return true;
  }
  if (COUNTED_FALLBACK_CODES.indexOf(code) >= 0) {
    const consecutive: number = Number.isFinite(consecutiveInSession) ? consecutiveInSession : 0;
    const windowCount: number = Number.isFinite(failuresInWindow24h) ? failuresInWindow24h : 0;
    return consecutive >= COUNTED_FALLBACK_CONSECUTIVE || windowCount >= COUNTED_FALLBACK_WINDOW;
  }
  return false;
}

/**
 * 选出可加载的模型变体：
 * - NPU：先按 variant + soc 过滤（无 → NO_VARIANT_FOR_SOC），再按 engineMin（无 → ENGINE_TOO_OLD），
 *   再检查已安装（否 → NOT_INSTALLED）；
 * - CPU：任意 cpu 变体（无 → NO_VARIANT），再检查已安装（否 → NOT_INSTALLED）。
 */
export function resolveVariant(entry: ModelEntry, backend: BackendId, soc: string, engineVersion: string,
  installedIds: string[]): VariantResolution {
  const res: VariantResolution = new VariantResolution();
  if (entry === null || entry === undefined || entry.variants.length === 0) {
    res.reason = 'NO_VARIANT';
    return res;
  }
  const installed: string[] = installedIds === null || installedIds === undefined ? [] : installedIds;
  if (backend === BackendId.NPU) {
    const socMatched: ModelVariant[] = [];
    for (let i = 0; i < entry.variants.length; i++) {
      const v: ModelVariant = entry.variants[i];
      if (v.variant === BackendId.NPU && v.soc === soc && soc.length > 0) {
        socMatched.push(v);
      }
    }
    if (socMatched.length === 0) {
      res.reason = 'NO_VARIANT_FOR_SOC';
      return res;
    }
    const engineMatched: ModelVariant[] = [];
    for (let i = 0; i < socMatched.length; i++) {
      const v: ModelVariant = socMatched[i];
      if (v.engineMin.length === 0 || compareVersion(engineVersion, v.engineMin) >= 0) {
        engineMatched.push(v);
      }
    }
    if (engineMatched.length === 0) {
      res.reason = 'ENGINE_TOO_OLD';
      return res;
    }
    for (let i = 0; i < engineMatched.length; i++) {
      const id: string = makeArtifactId(entry.modelKey, engineMatched[i]);
      if (installed.indexOf(id) >= 0) {
        res.ok = true;
        res.artifactId = id;
        res.reason = '';
        return res;
      }
    }
    res.reason = 'NOT_INSTALLED';
    return res;
  }
  // CPU 变体与 SoC / 引擎版本无关
  const cpuVariants: ModelVariant[] = [];
  for (let i = 0; i < entry.variants.length; i++) {
    if (entry.variants[i].variant === BackendId.CPU) {
      cpuVariants.push(entry.variants[i]);
    }
  }
  if (cpuVariants.length === 0) {
    res.reason = 'NO_VARIANT';
    return res;
  }
  for (let i = 0; i < cpuVariants.length; i++) {
    const id: string = makeArtifactId(entry.modelKey, cpuVariants[i]);
    if (installed.indexOf(id) >= 0) {
      res.ok = true;
      res.artifactId = id;
      res.reason = '';
      return res;
    }
  }
  res.reason = 'NOT_INSTALLED';
  return res;
}

/** 按后端返回生成超时（毫秒） */
export function genTimeoutFor(backend: BackendId, lowTier: boolean = false): number {
  if (backend === BackendId.NPU) {
    return lowTier ? 15000 : 30000;
  }
  return lowTier ? 30000 : 60000;
}

/** 变体解析失败原因 → 用户可读文案 */
export function variantReasonText(reason: string): string {
  switch (reason) {
    case 'NO_VARIANT_FOR_SOC':
      return '没有适用于本机芯片的 NPU 模型';
    case 'ENGINE_TOO_OLD':
      return '推理引擎版本低于模型要求';
    case 'NO_VARIANT':
      return '该模型没有对应后端的变体';
    case 'NOT_INSTALLED':
      return '尚未下载该变体';
    default:
      return reason;
  }
}
