/**
 * AI 摘要：候选过滤、资源门控、指纹与 stale 判定（纯函数，设计方案 §3.1 / §4.1 / §6.1）
 */
import { FileRecord, RootStatus } from './Models';
import { ExcludeMatcher } from './ExcludeRules';
import { fnv1a32 } from './AiSummaryCodec';
import {
  AI_BATTERY_MIN_PCT,
  AI_EXTRACTOR_VERSION,
  AI_MAX_DOCS,
  AI_MAX_FILE_BYTES,
  AI_POLICY_VERSION,
  AI_PROMPT_VERSION
} from './AiSummaryLimits';
import { AiSummaryDoc } from './AiSummaryModels';

/** 首版支持的纯文本族扩展名（小写、不含点） */
export const AI_TEXT_EXTENSIONS: string[] = [
  'txt', 'md', 'markdown', 'log', 'csv', 'tsv', 'json', 'jsonl', 'yaml', 'yml', 'xml', 'html', 'htm',
  'ini', 'conf', 'cfg', 'toml', 'rst', 'tex', 'properties', 'gradle', 'sql',
  'js', 'mjs', 'cjs', 'ts', 'tsx', 'jsx', 'ets', 'vue', 'svelte', 'css', 'scss', 'less',
  'java', 'kt', 'kts', 'scala', 'go', 'rs', 'c', 'h', 'cc', 'cpp', 'cxx', 'hpp', 'hh', 'cs',
  'py', 'rb', 'php', 'pl', 'lua', 'r', 'swift', 'dart', 'm', 'mm',
  'sh', 'bash', 'zsh', 'fish', 'bat', 'cmd', 'ps1'
];

export function isTextExtension(ext: string): boolean {
  const e: string = (typeof ext === 'string' ? ext : '').toLowerCase();
  return AI_TEXT_EXTENSIONS.indexOf(e) >= 0;
}

export enum CandidateClass {
  CANDIDATE = 0,
  SKIPPED = 1,
  UNSUPPORTED = 2,
  TOO_LARGE = 3,
  EMPTY = 4,
  EXCLUDED = 5
}

/** 候选分类原因文案（设置统计 / 诊断用） */
export function candidateClassText(cls: CandidateClass): string {
  switch (cls) {
    case CandidateClass.CANDIDATE:
      return '可生成';
    case CandidateClass.SKIPPED:
      return '跳过';
    case CandidateClass.UNSUPPORTED:
      return '不支持的类型';
    case CandidateClass.TOO_LARGE:
      return '文件过大';
    case CandidateClass.EMPTY:
      return '空文件';
    default:
      return '已被排除';
  }
}

/** 隐藏文件 / 常见临时文件：不纳入 AI 摘要 */
export function isHiddenOrTempName(name: string): boolean {
  if (name.length === 0) {
    return true;
  }
  if (name.startsWith('.')) {
    return true;
  }
  if (name.endsWith('~') || name.endsWith('.tmp') || name.endsWith('.swp') || name.endsWith('.part') ||
    name.endsWith('.crdownload')) {
    return true;
  }
  if (name.startsWith('~$') || name.startsWith('#') && name.endsWith('#')) {
    return true;
  }
  return false;
}

/**
 * 判断一条主索引记录是否进入 AI 摘要候选集：
 * 根必须 READY；跳过目录 / 隐藏与临时文件 / 非白名单类型 / 排除项；空文件 EMPTY、超限 TOO_LARGE。
 */
export function classifyCandidate(rec: FileRecord, rootStatus: RootStatus, matcher: ExcludeMatcher): CandidateClass {
  if (rec === null || rec === undefined || rec.isDir) {
    return CandidateClass.SKIPPED;
  }
  if (rootStatus !== RootStatus.READY) {
    return CandidateClass.SKIPPED;
  }
  if (isHiddenOrTempName(rec.name)) {
    return CandidateClass.SKIPPED;
  }
  if (!isTextExtension(rec.ext)) {
    return CandidateClass.UNSUPPORTED;
  }
  if (matcher !== null && matcher !== undefined && matcher.isRecordExcluded(rec.path, rec.name, false)) {
    return CandidateClass.EXCLUDED;
  }
  if (rec.size <= 0) {
    return CandidateClass.EMPTY;
  }
  if (rec.size > AI_MAX_FILE_BYTES) {
    return CandidateClass.TOO_LARGE;
  }
  return CandidateClass.CANDIDATE;
}

// ---------- 资源门控 ----------

export enum GateReason {
  OK = '',
  DISABLED = 'DISABLED',
  MODEL_MISSING = 'MODEL_MISSING',
  BACKEND_UNAVAILABLE = 'BACKEND_UNAVAILABLE',
  LOW_BATTERY = 'LOW_BATTERY',
  THERMAL = 'THERMAL',
  BACKGROUND = 'BACKGROUND',
  BUSY = 'BUSY',
  LIMIT_REACHED = 'LIMIT_REACHED',
  QUOTA_EXCEEDED = 'QUOTA_EXCEEDED'
}

export class GateContext {
  enabled: boolean = false;
  modelReady: boolean = false;
  backendReady: boolean = false;
  batteryPct: number = 100;
  charging: boolean = false;
  thermalWarning: boolean = false;
  foreground: boolean = true;
  /** 主扫描 / 重命名 / 搜索输入等忙状态（由页面门控汇总） */
  busy: boolean = false;
  /** 手动按需生成（单文件）：跳过电量 / 温度 / 前后台 / 忙闲限制 */
  manual: boolean = false;
  /** 该文件是否已有摘要条目（已有条目刷新不受条数上限限制） */
  existingDoc: boolean = false;
  docCount: number = 0;
  maxDocs: number = AI_MAX_DOCS;
  quotaExceeded: boolean = false;
}

export class GateResult {
  allowed: boolean = false;
  reason: GateReason = GateReason.OK;
}

/** 生成门控真值表（设计方案 §4.1）：先开关，再模型 / 后端，然后按是否手动进入资源与容量条件 */
export function canGenerate(ctx: GateContext): GateResult {
  const res: GateResult = new GateResult();
  if (!ctx.enabled) {
    res.reason = GateReason.DISABLED;
    return res;
  }
  if (!ctx.modelReady) {
    res.reason = GateReason.MODEL_MISSING;
    return res;
  }
  if (!ctx.backendReady) {
    res.reason = GateReason.BACKEND_UNAVAILABLE;
    return res;
  }
  if (ctx.manual) {
    res.allowed = true;
    return res;
  }
  if (!ctx.charging && !(ctx.batteryPct >= AI_BATTERY_MIN_PCT)) {
    res.reason = GateReason.LOW_BATTERY;
    return res;
  }
  if (ctx.thermalWarning) {
    res.reason = GateReason.THERMAL;
    return res;
  }
  if (!ctx.foreground) {
    res.reason = GateReason.BACKGROUND;
    return res;
  }
  if (ctx.busy) {
    res.reason = GateReason.BUSY;
    return res;
  }
  if (!ctx.existingDoc && ctx.docCount >= ctx.maxDocs) {
    res.reason = GateReason.LIMIT_REACHED;
    return res;
  }
  if (ctx.quotaExceeded) {
    res.reason = GateReason.QUOTA_EXCEEDED;
    return res;
  }
  res.allowed = true;
  return res;
}

/** 门控原因 → 用户可读文案 */
export function gateReasonText(reason: GateReason | string): string {
  switch (reason) {
    case GateReason.DISABLED:
      return 'AI 摘要未开启';
    case GateReason.MODEL_MISSING:
      return '尚未下载模型';
    case GateReason.BACKEND_UNAVAILABLE:
      return '当前没有可用的推理后端';
    case GateReason.LOW_BATTERY:
      return '电量较低，已暂停后台生成';
    case GateReason.THERMAL:
      return '设备温度较高，稍后再继续';
    case GateReason.BACKGROUND:
      return '应用不在前台，已暂停';
    case GateReason.BUSY:
      return '主索引正在更新或正在搜索';
    case GateReason.LIMIT_REACHED:
      return '已达摘要条数上限，仅更新已有条目';
    case GateReason.QUOTA_EXCEEDED:
      return '已达 AI 摘要存储配额';
    default:
      return '';
  }
}

// ---------- 指纹与 stale ----------

function hex8(v: number): string {
  let s: string = (v >>> 0).toString(16);
  while (s.length < 8) {
    s = '0' + s;
  }
  return s;
}

/**
 * 摘要指纹：size | mtimeMs | extractorVersion | modelKey | promptVersion | policyVersion。
 * 64 位由两条不同种子 FNV-1a 32 拼接（确定性、跨运行稳定、纯 JS 实现）。
 */
export function computeFingerprint(size: number, mtimeMs: number, extractorVersion: number, modelKey: string,
  promptVersion: number, policyVersion: number): string {
  const key: string = size + '|' + mtimeMs + '|' + extractorVersion + '|' + modelKey + '|' + promptVersion + '|' +
    policyVersion;
  return hex8(fnv1a32('A:' + key)) + hex8(fnv1a32('B:' + key));
}

/** 文件当前应有指纹（给定当前版本三元组） */
export function fingerprintForFile(size: number, mtimeMs: number, modelKey: string,
  promptVersion: number = AI_PROMPT_VERSION, policyVersion: number = AI_POLICY_VERSION,
  extractorVersion: number = AI_EXTRACTOR_VERSION): string {
  return computeFingerprint(size, mtimeMs, extractorVersion, modelKey, promptVersion, policyVersion);
}

/**
 * 条目是否已 stale：模型键 / 提示词 / 策略 / 抽取器版本任一变化即 stale；
 * 同一 modelKey 下的 NPU ↔ CPU 变体切换不在此列（doc.backend 不参与判定）。
 */
export function isStaleDoc(doc: AiSummaryDoc, modelKey: string, promptVersion: number, policyVersion: number,
  extractorVersion: number): boolean {
  if (doc.status !== 0) {
    return false;
  }
  return doc.modelKey !== modelKey || doc.promptVersion !== promptVersion || doc.policyVersion !== policyVersion ||
    doc.extractorVersion !== extractorVersion;
}

/** 模型版本三元组变化检测（加载 manifest 时比对，用于触发全量 MARK_STALE） */
export function versionsChanged(manifestModelKey: string, manifestPromptVersion: number, manifestPolicyVersion: number,
  manifestExtractorVersion: number, modelKey: string, promptVersion: number, policyVersion: number,
  extractorVersion: number): boolean {
  return manifestModelKey !== modelKey || manifestPromptVersion !== promptVersion ||
    manifestPolicyVersion !== policyVersion || manifestExtractorVersion !== extractorVersion;
}
