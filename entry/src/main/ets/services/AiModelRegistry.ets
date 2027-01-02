/**
 * AI 模型注册表（设计方案 §2.2 / §2.6）：模型、变体、许可与下载源唯一来源
 * ------------------------------------------------------------------
 * 纪律：
 * - 只有宽松许可（Apache-2.0 / MIT）且完成产物核验（verified=true）的变体才允许下载与加载；
 * - 下载 URL 字面量只允许出现在本文件，且必须是 https://（静态检查规则 https-only-url 强制）；
 * - `variant` 为 npu 的变体必须登记 soc 与 engineMin（.omc 与 SoC / 引擎版本绑定）。
 * 当前状态（v1.2 实施期）：模型产物（NPU `.omc` 包 / CPU GGUF）尚未发布，变体 `verified=false`
 * —— 下载入口给出明确提示而不放行未核验文件；待 V1/V2 在 Linux 构建机导出并通过评估后，
 * 在下方补登记 `bytes / sha256 / sources` 并把 `verified` 置 true 即可，无需改任何代码逻辑。
 */
import {
  BackendId,
  makeArtifactId,
  ModelEntry,
  ModelVariant
} from '../core/AiBackendModels';
import { ModalVariantKey, ModelRegistryPort } from '../core/SummaryModelPort';

function makeVariant(variant: BackendId, quant: string, bytes: number, sha256: string, soc: string,
  engineMin: string, sources: string[], fileCount: number, verified: boolean): ModelVariant {
  const v: ModelVariant = new ModelVariant();
  v.variant = variant;
  v.quant = quant;
  v.bytes = bytes;
  v.sha256 = sha256;
  v.soc = soc;
  v.engineMin = engineMin;
  v.sources = sources;
  v.fileCount = fileCount;
  v.verified = verified;
  return v;
}

export class AiModelRegistry implements ModelRegistryPort {
  private modelEntries: ModelEntry[] = [];

  constructor() {
    this.modelEntries = buildDefaultRegistry();
  }

  entries(): ModelEntry[] {
    return this.modelEntries;
  }

  findVariant(artifactId: string): ModelEntry | null {
    for (let i = 0; i < this.modelEntries.length; i++) {
      const e: ModelEntry = this.modelEntries[i];
      for (let j = 0; j < e.variants.length; j++) {
        if (makeArtifactId(e.modelKey, e.variants[j]) === artifactId) {
          return e;
        }
      }
    }
    return null;
  }

  findVariantByKey(modelKey: string, key: ModalVariantKey): ModelEntry | null {
    for (let i = 0; i < this.modelEntries.length; i++) {
      const e: ModelEntry = this.modelEntries[i];
      if (e.modelKey !== modelKey) {
        continue;
      }
      for (let j = 0; j < e.variants.length; j++) {
        const v: ModelVariant = e.variants[j];
        if (v.variant === key.variant && (key.soc.length === 0 || v.soc === key.soc)) {
          return e;
        }
      }
    }
    return null;
  }
}

/**
 * 注册表内容（主选 Qwen2.5-1.5B-Instruct，低配候选 Qwen2.5-0.5B-Instruct；均 Apache-2.0）。
 * 体积为估算值，须在产物导出后按实测回填；sources 仅 https://，且当前无已发布产物，故留空。
 */
export function buildDefaultRegistry(): ModelEntry[] {
  const main: ModelEntry = new ModelEntry();
  main.modelKey = 'qwen2.5-1.5b-instruct';
  main.displayName = 'Qwen2.5-1.5B-Instruct';
  main.params = 1500000000;
  main.license = 'Apache-2.0';
  main.recommendNote = '中文摘要质量与体积的平衡点；有 NPU 时优先 W4A8 变体';
  main.variants = [
    makeVariant(BackendId.NPU, 'W4A8', 1100000000, '', 'kirin_x90', '1.2.0', [], 4, false),
    makeVariant(BackendId.CPU, 'Q4_K_M', 1000000000, '', '', '', [], 1, false)
  ];

  const low: ModelEntry = new ModelEntry();
  low.modelKey = 'qwen2.5-0.5b-instruct';
  low.displayName = 'Qwen2.5-0.5B-Instruct';
  low.params = 500000000;
  low.license = 'Apache-2.0';
  low.recommendNote = '低内存设备候选；评估达线后才推荐';
  low.variants = [
    makeVariant(BackendId.NPU, 'W4A8', 500000000, '', 'kirin_x90', '1.2.0', [], 4, false),
    makeVariant(BackendId.CPU, 'Q4_K_M', 400000000, '', '', '', [], 1, false)
  ];
  return [main, low];
}

/** 变体是否允许下载：已核验且登记了 https 源 */
export function isVariantDownloadable(v: ModelVariant): boolean {
  if (v === null || v === undefined || !v.verified || v.sources.length === 0) {
    return false;
  }
  for (let i = 0; i < v.sources.length; i++) {
    if (v.sources[i].indexOf('https://') !== 0) {
      return false;
    }
  }
  return true;
}
