/**
 * NPU 探测判定纯函数（设计方案 §2.5.4 / §11.1）
 * ------------------------------------------------------------------
 * - parseHiAiVersion：解析 CANN Kit HMS_HiAI_GetVersion 返回串
 *   `hiaiversion A1A2A3.X1X2X3.Y1Y2Y3.Z1Z2Z3`；X1 == 0 表示设备无 NPU。
 * - compareVersion：点分十进制版本比较。
 * - classifyNpu：L0 系统 → L1 框架 → L2 自检 三层结果按固定优先级归并。
 * - needReprobe：缓存是否失效（SoC / 系统版本 / 引擎版本变化，或不可用已超 24h）。
 */
import { NpuFrameworkInfo, NpuProbeResult, NpuReason, NpuSelfTestInfo, NpuSystemInfo } from './AiBackendModels';
import { AI_NPU_PROBE_TTL_MS } from './AiSummaryLimits';

export const MIN_HIAI_API_VERSION: number = 1;

export class HiAiVersionInfo {
  api: number = 0;
  npuCode: number = 0;
  featureCode: number = 0;
  patchCode: number = 0;
  npuSupported: boolean = false;
  raw: string = '';
}

const HIAI_PATTERN: RegExp = /^hiaiversion\s+(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/;

/**
 * 解析 `hiaiversion A1A2A3.X1X2X3.Y1Y2Y3.Z1Z2Z3`。
 * 每段按三位补零后取首位：第二段首位 X1 非 0 即支持 NPU；无法解析返回 null。
 */
export function parseHiAiVersion(text: string): HiAiVersionInfo | null {
  if (typeof text !== 'string') {
    return null;
  }
  const trimmed: string = text.trim();
  const m: RegExpExecArray | null = HIAI_PATTERN.exec(trimmed);
  if (m === null) {
    return null;
  }
  const apiStr: string = m[1].padStart(3, '0');
  const npuStr: string = m[2].padStart(3, '0');
  const info: HiAiVersionInfo = new HiAiVersionInfo();
  info.api = parseInt(apiStr, 10);
  info.npuCode = parseInt(npuStr, 10);
  info.featureCode = parseInt(m[3], 10);
  info.patchCode = parseInt(m[4], 10);
  info.npuSupported = npuStr.charAt(0) !== '0';
  info.raw = trimmed;
  return info;
}

/** 点分十进制版本比较：a < b 返回 -1，相等 0，a > b 返回 1；空串 / 非法段按 0 处理 */
export function compareVersion(a: string, b: string): number {
  const sa: string[] = (typeof a === 'string' ? a : '').trim().split('.');
  const sb: string[] = (typeof b === 'string' ? b : '').trim().split('.');
  const n: number = Math.max(sa.length, sb.length);
  for (let i = 0; i < n; i++) {
    const va: number = i < sa.length ? parseVersionPart(sa[i]) : 0;
    const vb: number = i < sb.length ? parseVersionPart(sb[i]) : 0;
    if (va < vb) {
      return -1;
    }
    if (va > vb) {
      return 1;
    }
  }
  return 0;
}

function parseVersionPart(part: string): number {
  const t: string = part.trim();
  if (!/^\d+$/.test(t)) {
    return 0;
  }
  const v: number = parseInt(t, 10);
  return Number.isFinite(v) && v >= 0 ? v : 0;
}

/** 自检失败时允许原样透传的 NPU 侧原因码（其余统一归为 SELF_TEST_FAILED） */
export function isKnownNpuFailureReason(reason: string): boolean {
  return reason === NpuReason.NPU_INIT_FAILED || reason === NpuReason.NPU_OOM ||
    reason === NpuReason.NPU_ALLOC_FAILED || reason === NpuReason.NPU_DEVICE_LOST ||
    reason === NpuReason.ENGINE_LOAD_FAILED || reason === NpuReason.ENGINE_TOO_OLD ||
    reason === NpuReason.ENGINE_ABI_MISMATCH || reason === NpuReason.SELF_TEST_FAILED;
}

/** 三层探测归并：固定优先级 L0 → L1 → L2，任一不通过立即给出原因与 available=false */
export function classifyNpu(l0: NpuSystemInfo | null, l1: NpuFrameworkInfo | null,
  l2: NpuSelfTestInfo | null): NpuProbeResult {
  const out: NpuProbeResult = new NpuProbeResult();
  if (l0 !== null && l0 !== undefined) {
    out.soc = l0.soc;
    out.cannVersion = l0.cannVersion;
    out.systemVersion = l0.systemVersion;
  }
  if (l1 !== null && l1 !== undefined) {
    out.engineVersion = l1.engineVersion;
  }
  if (l0 === null || l0 === undefined) {
    out.reason = NpuReason.UNKNOWN;
    return out;
  }
  if (l0.isEmulator) {
    out.reason = NpuReason.EMULATOR;
    return out;
  }
  if (l0.soc.length === 0 || l0.soc === 'unknown') {
    out.reason = NpuReason.NO_NPU_SOC;
    return out;
  }
  const hi: HiAiVersionInfo | null = parseHiAiVersion(l0.cannVersion);
  if (hi === null) {
    out.reason = NpuReason.CANN_NO_NPU;
    return out;
  }
  if (!hi.npuSupported) {
    out.reason = NpuReason.CANN_NO_NPU;
    return out;
  }
  if (hi.api < MIN_HIAI_API_VERSION) {
    out.reason = NpuReason.CANN_TOO_OLD;
    return out;
  }
  if (l1 === null || l1 === undefined || !l1.engineLoadable) {
    out.reason = NpuReason.ENGINE_LOAD_FAILED;
    return out;
  }
  if (!l1.abiOk) {
    out.reason = NpuReason.ENGINE_ABI_MISMATCH;
    return out;
  }
  if (l1.engineMin.length > 0 && compareVersion(l1.engineVersion, l1.engineMin) < 0) {
    out.reason = NpuReason.ENGINE_TOO_OLD;
    return out;
  }
  if (l2 === null || l2 === undefined || !l2.ran) {
    out.reason = NpuReason.SELF_TEST_FAILED;
    return out;
  }
  if (!l2.ok) {
    out.reason = isKnownNpuFailureReason(l2.reason) ? (l2.reason as NpuReason) : NpuReason.SELF_TEST_FAILED;
    return out;
  }
  out.available = true;
  out.reason = NpuReason.OK;
  return out;
}

/**
 * 是否需要重新探测：
 * - 无缓存 / 入参非法 → 是；
 * - SoC、系统版本、引擎版本任一变化 → 是；
 * - 上次不可用且已超过 24h TTL → 是；可用结果在环境不变时长期有效。
 */
export function needReprobe(cached: NpuProbeResult | null, nowMs: number, soc: string, systemVersion: string,
  engineVersion: string): boolean {
  if (cached === null || cached === undefined) {
    return true;
  }
  if (!Number.isFinite(nowMs) || nowMs < 0) {
    return true;
  }
  if (cached.soc !== soc || cached.systemVersion !== systemVersion || cached.engineVersion !== engineVersion) {
    return true;
  }
  if (!cached.available) {
    const probedAt: number = Number.isFinite(cached.probedAt) ? cached.probedAt : 0;
    return nowMs - probedAt >= AI_NPU_PROBE_TTL_MS;
  }
  return false;
}

/** 原因码 → 用户可读文案（界面与诊断共用；不暴露内部堆栈） */
export function npuReasonText(reason: NpuReason | string): string {
  switch (reason) {
    case NpuReason.OK:
      return 'NPU 可用';
    case NpuReason.NO_NPU_SOC:
      return '当前设备无 NPU';
    case NpuReason.CANN_NO_NPU:
      return '系统 CANN 不支持 NPU 推理';
    case NpuReason.CANN_TOO_OLD:
      return '系统 CANN 版本过低';
    case NpuReason.EMULATOR:
      return '模拟器不支持 NPU 推理';
    case NpuReason.ENGINE_LOAD_FAILED:
      return '推理引擎加载失败';
    case NpuReason.ENGINE_ABI_MISMATCH:
      return '推理引擎与设备架构不匹配';
    case NpuReason.NO_VARIANT_FOR_SOC:
      return '没有适用于本机芯片的 NPU 模型';
    case NpuReason.ENGINE_TOO_OLD:
      return '推理引擎版本低于模型要求';
    case NpuReason.NPU_INIT_FAILED:
      return 'NPU 初始化失败';
    case NpuReason.NPU_OOM:
      return 'NPU 内存不足';
    case NpuReason.NPU_ALLOC_FAILED:
      return 'NPU 内存分配失败';
    case NpuReason.NPU_DEVICE_LOST:
      return 'NPU 设备不可用';
    case NpuReason.NPU_GENERATE_TIMEOUT:
      return 'NPU 生成超时';
    case NpuReason.NPU_BUSY:
      return 'NPU 忙';
    case NpuReason.NPU_THERMAL:
      return '设备温度过高';
    case NpuReason.SELF_TEST_FAILED:
      return 'NPU 自检失败';
    case NpuReason.BACKEND_UNAVAILABLE:
      return '当前没有可用的推理后端';
    default:
      return '未知原因';
  }
}
