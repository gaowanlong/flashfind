/**
 * AI 摘要：索引 manifest 校验 / 序列化 / 创建（设计方案 §5.2 / §5.7）
 * ------------------------------------------------------------------
 * 本实现不把 256×3 的桶目录塞进 manifest（会突破 ≤2 KB 约束）：
 * 桶目录以文件系统实际文件为准，manifest 只保留版本、模型 / 提示词版本、代数、计数与 WAL 状态。
 */
import { ArtifactMeta, BackendId } from './AiBackendModels';
import {
  AI_BUCKET_COUNT,
  AI_ENGINE_ID,
  AI_ENGINE_VERSION,
  AI_EXTRACTOR_VERSION,
  AI_POLICY_VERSION,
  AI_PROMPT_VERSION,
  AI_SUMMARY_FORMAT_VERSION
} from './AiSummaryLimits';

export class ManifestCounts {
  total: number = 0;
  ok: number = 0;
  failed: number = 0;
  stale: number = 0;
  extractive: number = 0;
  truncated: number = 0;
  postingsPersisted: boolean = true;
}

export class ManifestArtifactRef {
  id: string = '';
  variant: BackendId = BackendId.CPU;
  soc: string = '';
}

export class AiSummaryManifest {
  formatVersion: number = AI_SUMMARY_FORMAT_VERSION;
  bucketCount: number = AI_BUCKET_COUNT;
  modelKey: string = '';
  engineId: string = AI_ENGINE_ID;
  engineVersion: string = AI_ENGINE_VERSION;
  artifacts: ManifestArtifactRef[] = [];
  promptVersion: number = AI_PROMPT_VERSION;
  policyVersion: number = AI_POLICY_VERSION;
  extractorVersion: number = AI_EXTRACTOR_VERSION;
  generation: number = 0;
  nextDocId: number = 1;
  counts: ManifestCounts = new ManifestCounts();
  walBytes: number = 0;
  walOps: number = 0;
  lastSeq: number = 0;
  compactedAt: number = 0;
  updatedAt: number = 0;
}

export function createManifest(modelKey: string, engineVersion: string = AI_ENGINE_VERSION,
  promptVersion: number = AI_PROMPT_VERSION, policyVersion: number = AI_POLICY_VERSION,
  extractorVersion: number = AI_EXTRACTOR_VERSION): AiSummaryManifest {
  const m: AiSummaryManifest = new AiSummaryManifest();
  m.modelKey = modelKey;
  m.engineVersion = engineVersion;
  m.promptVersion = promptVersion;
  m.policyVersion = policyVersion;
  m.extractorVersion = extractorVersion;
  return m;
}

export function artifactRefOf(meta: ArtifactMeta): ManifestArtifactRef {
  const ref: ManifestArtifactRef = new ManifestArtifactRef();
  ref.id = meta.artifactId;
  ref.variant = meta.variant;
  ref.soc = meta.soc;
  return ref;
}

export function findOrAddArtifact(manifest: AiSummaryManifest, meta: ArtifactMeta): number {
  for (let i = 0; i < manifest.artifacts.length; i++) {
    if (manifest.artifacts[i].id === meta.artifactId) {
      return i;
    }
  }
  if (manifest.artifacts.length >= 16) {
    return 0;
  }
  manifest.artifacts.push(artifactRefOf(meta));
  return manifest.artifacts.length - 1;
}

export function artifactAt(manifest: AiSummaryManifest, idx: number): ManifestArtifactRef | null {
  if (idx < 0 || idx >= manifest.artifacts.length) {
    return null;
  }
  return manifest.artifacts[idx];
}

interface ManifestCountsJson {
  total?: number;
  ok?: number;
  failed?: number;
  stale?: number;
  extractive?: number;
  truncated?: number;
  postingsPersisted?: boolean;
}

interface ManifestArtifactJson {
  id?: string;
  variant?: string;
  soc?: string;
}

interface ManifestJson {
  formatVersion?: number;
  bucketCount?: number;
  modelKey?: string;
  engineId?: string;
  engineVersion?: string;
  artifacts?: ManifestArtifactJson[];
  promptVersion?: number;
  policyVersion?: number;
  extractorVersion?: number;
  generation?: number;
  nextDocId?: number;
  counts?: ManifestCountsJson;
  walBytes?: number;
  walOps?: number;
  lastSeq?: number;
  compactedAt?: number;
  updatedAt?: number;
}

export class ManifestParseResult {
  ok: boolean = false;
  error: string = '';
  manifest: AiSummaryManifest = new AiSummaryManifest();
}

function intOr(value: number | undefined, fallback: number): number {
  if (typeof value !== 'number' || !Number.isFinite(value) || value < 0) {
    return fallback;
  }
  return Math.floor(value);
}

/** 是否合法的桶数：2 的幂且在 [1, 1024] */
export function isSupportedBucketCount(n: number): boolean {
  if (!Number.isInteger(n) || n < 1 || n > 1024) {
    return false;
  }
  return (n & (n - 1)) === 0;
}

/**
 * 解析并校验 manifest：
 * - 非对象 / JSON 解析失败 → MALFORMED；
 * - formatVersion 不符 → VERSION（调用方按损坏隔离处理，不猜测迁移）；
 * - 必填字段类型异常 → MALFORMED；计数等可选字段非法时回落默认值。
 */
export function parseManifest(text: string): ManifestParseResult {
  const out: ManifestParseResult = new ManifestParseResult();
  let raw: ManifestJson;
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || parsed === undefined) {
      out.error = 'MALFORMED';
      return out;
    }
    raw = parsed as ManifestJson;
  } catch (err) {
    out.error = 'MALFORMED';
    return out;
  }
  if (typeof raw.formatVersion !== 'number') {
    out.error = 'MALFORMED';
    return out;
  }
  if (raw.formatVersion !== AI_SUMMARY_FORMAT_VERSION) {
    out.error = 'VERSION';
    return out;
  }
  const m: AiSummaryManifest = new AiSummaryManifest();
  if (typeof raw.bucketCount !== 'number' || !isSupportedBucketCount(raw.bucketCount)) {
    out.error = 'MALFORMED';
    return out;
  }
  m.bucketCount = raw.bucketCount;
  if (typeof raw.modelKey !== 'string') {
    out.error = 'MALFORMED';
    return out;
  }
  m.modelKey = raw.modelKey;
  m.engineId = typeof raw.engineId === 'string' ? raw.engineId : AI_ENGINE_ID;
  m.engineVersion = typeof raw.engineVersion === 'string' ? raw.engineVersion : '';
  m.promptVersion = intOr(raw.promptVersion, AI_PROMPT_VERSION);
  m.policyVersion = intOr(raw.policyVersion, AI_POLICY_VERSION);
  m.extractorVersion = intOr(raw.extractorVersion, AI_EXTRACTOR_VERSION);
  m.generation = intOr(raw.generation, 0);
  m.nextDocId = Math.max(1, intOr(raw.nextDocId, 1));
  m.walBytes = intOr(raw.walBytes, 0);
  m.walOps = intOr(raw.walOps, 0);
  m.lastSeq = intOr(raw.lastSeq, 0);
  m.compactedAt = intOr(raw.compactedAt, 0);
  m.updatedAt = intOr(raw.updatedAt, 0);
  if (Array.isArray(raw.artifacts)) {
    const arr: ManifestArtifactJson[] = raw.artifacts as ManifestArtifactJson[];
    for (let i = 0; i < arr.length && m.artifacts.length < 16; i++) {
      const a: ManifestArtifactJson = arr[i];
      if (a === null || a === undefined || typeof a.id !== 'string') {
        out.error = 'MALFORMED';
        return out;
      }
      const ref: ManifestArtifactRef = new ManifestArtifactRef();
      ref.id = a.id;
      ref.variant = a.variant === 'npu' ? BackendId.NPU : BackendId.CPU;
      ref.soc = typeof a.soc === 'string' ? a.soc : '';
      m.artifacts.push(ref);
    }
  } else {
    out.error = 'MALFORMED';
    return out;
  }
  const c: ManifestCountsJson | undefined = raw.counts;
  if (c !== undefined && c !== null) {
    m.counts.total = intOr(c.total, 0);
    m.counts.ok = intOr(c.ok, 0);
    m.counts.failed = intOr(c.failed, 0);
    m.counts.stale = intOr(c.stale, 0);
    m.counts.extractive = intOr(c.extractive, 0);
    m.counts.truncated = intOr(c.truncated, 0);
    m.counts.postingsPersisted = c.postingsPersisted !== false;
  }
  out.ok = true;
  out.manifest = m;
  return out;
}

interface ManifestOutJson {
  formatVersion: number;
  bucketCount: number;
  modelKey: string;
  engineId: string;
  engineVersion: string;
  artifacts: ManifestArtifactJson[];
  promptVersion: number;
  policyVersion: number;
  extractorVersion: number;
  generation: number;
  nextDocId: number;
  counts: ManifestCountsJson;
  walBytes: number;
  walOps: number;
  lastSeq: number;
  compactedAt: number;
  updatedAt: number;
}

/** 固定字段顺序序列化（便于 diff 与体积稳定） */
export function serializeManifest(m: AiSummaryManifest): string {
  const artifacts: ManifestArtifactJson[] = [];
  for (let i = 0; i < m.artifacts.length; i++) {
    artifacts.push({ id: m.artifacts[i].id, variant: m.artifacts[i].variant, soc: m.artifacts[i].soc });
  }
  const counts: ManifestCountsJson = {
    total: m.counts.total,
    ok: m.counts.ok,
    failed: m.counts.failed,
    stale: m.counts.stale,
    extractive: m.counts.extractive,
    truncated: m.counts.truncated,
    postingsPersisted: m.counts.postingsPersisted
  };
  const out: ManifestOutJson = {
    formatVersion: m.formatVersion,
    bucketCount: m.bucketCount,
    modelKey: m.modelKey,
    engineId: m.engineId,
    engineVersion: m.engineVersion,
    artifacts: artifacts,
    promptVersion: m.promptVersion,
    policyVersion: m.policyVersion,
    extractorVersion: m.extractorVersion,
    generation: m.generation,
    nextDocId: m.nextDocId,
    counts: counts,
    walBytes: m.walBytes,
    walOps: m.walOps,
    lastSeq: m.lastSeq,
    compactedAt: m.compactedAt,
    updatedAt: m.updatedAt
  };
  return JSON.stringify(out);
}
