/**
 * 模型包清单与安装校验（纯逻辑，Node 可测；设计方案 §2.6.2 / §2.6.4 / §8）
 * ------------------------------------------------------------------
 * .clmpkg（zip 容器）内 `manifest.json` 的解析与一致性校验；下载与本地导入共用同一套规则：
 * - 只接受注册表登记且已核验（verified）的变体；
 * - 包内清单的 modelKey / variant / soc / engineMin / quant 必须与注册表逐项相等；
 * - 清单文件条目必须是安全相对路径、无重复、SHA-256 为 64 位小写十六进制；
 * - 变体适用性：npu 变体要求 SoC 相等且引擎版本 ≥ engineMin；模拟器不可用 NPU。
 */
import { ArtifactMeta, BackendId, ModelEntry, ModelVariant, makeArtifactId } from './AiBackendModels';
import { compareVersion } from './NpuPolicy';
import { isSafeRelPath, isSafeArtifactId } from './SafePath';
import { isSha256Hex } from './Sha256';

export const PACKAGE_MANIFEST_NAME: string = 'manifest.json';
export const PACKAGE_FILE_SUFFIX: string = '.clmpkg';
export const INSTALL_SIDECAR_NAME: string = 'install.json';
export const RAW_MODEL_FILE_NAME: string = 'model.gguf';
export const PACKAGE_MANIFEST_FORMAT: number = 1;

/** 安装 / 校验错误码（下载器与导入器共用；文案见 installErrorText） */
export enum InstallError {
  NONE = '',
  NOT_REGISTERED = 'NOT_REGISTERED',
  NOT_VERIFIED = 'NOT_VERIFIED',
  EMULATOR = 'EMULATOR',
  SOC_MISMATCH = 'SOC_MISMATCH',
  ENGINE_TOO_OLD = 'ENGINE_TOO_OLD',
  SIZE_MISMATCH = 'SIZE_MISMATCH',
  SHA_MISMATCH = 'SHA_MISMATCH',
  MANIFEST_INVALID = 'MANIFEST_INVALID',
  MANIFEST_MISMATCH = 'MANIFEST_MISMATCH',
  PACKAGE_UNSAFE_ENTRY = 'PACKAGE_UNSAFE_ENTRY',
  MISSING_FILE = 'MISSING_FILE',
  FILE_SIZE_MISMATCH = 'FILE_SIZE_MISMATCH',
  FILE_HASH_MISMATCH = 'FILE_HASH_MISMATCH',
  UNZIP_FAILED = 'UNZIP_FAILED',
  SPACE_INSUFFICIENT = 'SPACE_INSUFFICIENT',
  ALREADY_INSTALLED = 'ALREADY_INSTALLED',
  IO_FAILED = 'IO_FAILED',
  UNKNOWN = 'UNKNOWN'
}

export class PackageFileEntry {
  name: string = '';
  bytes: number = 0;
  sha256: string = '';
}

export class PackageManifest {
  formatVersion: number = PACKAGE_MANIFEST_FORMAT;
  modelKey: string = '';
  variant: BackendId = BackendId.CPU;
  soc: string = '';
  engineMin: string = '';
  quant: string = '';
  files: PackageFileEntry[] = [];
}

export class PackageParseResult {
  ok: boolean = false;
  manifest: PackageManifest | null = null;
  error: string = '';
}

interface PkgFileJson {
  name?: string;
  bytes?: number;
  sha256?: string;
}

interface PkgManifestJson {
  formatVersion?: number;
  modelKey?: string;
  variant?: string;
  soc?: string;
  engineMin?: string;
  quant?: string;
  files?: PkgFileJson[];
}

/** 解析包内 manifest.json（任何非法 / 缺字段 → 失败，不猜测） */
export function parsePackageManifest(text: string): PackageParseResult {
  const out: PackageParseResult = new PackageParseResult();
  let raw: PkgManifestJson;
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || parsed === undefined) {
      out.error = InstallError.MANIFEST_INVALID;
      return out;
    }
    raw = parsed as PkgManifestJson;
  } catch (err) {
    void err;
    out.error = InstallError.MANIFEST_INVALID;
    return out;
  }
  if (typeof raw.formatVersion !== 'number' || raw.formatVersion !== PACKAGE_MANIFEST_FORMAT) {
    out.error = InstallError.MANIFEST_INVALID;
    return out;
  }
  if (typeof raw.modelKey !== 'string' || raw.modelKey.length === 0) {
    out.error = InstallError.MANIFEST_INVALID;
    return out;
  }
  const variantStr: string = typeof raw.variant === 'string' ? raw.variant : '';
  if (variantStr !== BackendId.NPU && variantStr !== BackendId.CPU) {
    out.error = InstallError.MANIFEST_INVALID;
    return out;
  }
  if (!Array.isArray(raw.files) || raw.files.length === 0 || raw.files.length > 32) {
    out.error = InstallError.MANIFEST_INVALID;
    return out;
  }
  const m: PackageManifest = new PackageManifest();
  m.formatVersion = raw.formatVersion;
  m.modelKey = raw.modelKey;
  m.variant = variantStr === BackendId.NPU ? BackendId.NPU : BackendId.CPU;
  m.soc = typeof raw.soc === 'string' ? raw.soc : '';
  m.engineMin = typeof raw.engineMin === 'string' ? raw.engineMin : '';
  m.quant = typeof raw.quant === 'string' ? raw.quant : '';
  const arr: PkgFileJson[] = raw.files as PkgFileJson[];
  for (let i = 0; i < arr.length; i++) {
    const f: PkgFileJson = arr[i];
    if (f === null || f === undefined || typeof f.name !== 'string' ||
      typeof f.bytes !== 'number' || !Number.isFinite(f.bytes) || f.bytes <= 0 ||
      typeof f.sha256 !== 'string') {
      out.error = InstallError.MANIFEST_INVALID;
      return out;
    }
    const e: PackageFileEntry = new PackageFileEntry();
    e.name = f.name;
    e.bytes = Math.floor(f.bytes);
    e.sha256 = f.sha256.toLowerCase();
    if (!isSha256Hex(e.sha256)) {
      out.error = InstallError.MANIFEST_INVALID;
      return out;
    }
    m.files.push(e);
  }
  out.ok = true;
  out.manifest = m;
  return out;
}

/** 按 artifactId 在模型条目内定位变体（找不到返回 null） */
export function findVariantById(entry: ModelEntry | null, artifactId: string): ModelVariant | null {
  if (entry === null || entry === undefined || !isSafeArtifactId(artifactId)) {
    return null;
  }
  for (let i = 0; i < entry.variants.length; i++) {
    const v: ModelVariant = entry.variants[i];
    if (makeArtifactId(entry.modelKey, v) === artifactId) {
      return v;
    }
  }
  return null;
}

/**
 * 包内清单与注册表登记的一致性（逐项相等，安全路径、无重复、条数匹配）。
 * 返回 '' 表示通过；否则为 InstallError 字符串。
 */
export function validatePackageManifest(m: PackageManifest, entry: ModelEntry,
  variant: ModelVariant): string {
  if (m.modelKey !== entry.modelKey) {
    return InstallError.MANIFEST_MISMATCH;
  }
  if (m.variant !== variant.variant) {
    return InstallError.MANIFEST_MISMATCH;
  }
  if (m.soc !== variant.soc) {
    return InstallError.MANIFEST_MISMATCH;
  }
  if (m.engineMin !== variant.engineMin) {
    return InstallError.MANIFEST_MISMATCH;
  }
  if (m.quant !== variant.quant) {
    return InstallError.MANIFEST_MISMATCH;
  }
  if (variant.fileCount > 0 && m.files.length !== variant.fileCount) {
    return InstallError.MANIFEST_MISMATCH;
  }
  const seen: Set<string> = new Set<string>();
  for (let i = 0; i < m.files.length; i++) {
    const f: PackageFileEntry = m.files[i];
    if (!isSafeRelPath(f.name)) {
      return InstallError.PACKAGE_UNSAFE_ENTRY;
    }
    if (f.name === PACKAGE_MANIFEST_NAME) {
      return InstallError.MANIFEST_MISMATCH;
    }
    if (seen.has(f.name)) {
      return InstallError.MANIFEST_MISMATCH;
    }
    seen.add(f.name);
  }
  return InstallError.NONE;
}

/** 变体是否适用于当前设备（'' 通过；否则为 InstallError 字符串） */
export function checkVariantApplicable(variant: ModelVariant, soc: string, engineVersion: string,
  isEmulator: boolean): string {
  if (variant.variant === BackendId.NPU) {
    if (isEmulator) {
      return InstallError.EMULATOR;
    }
    if (variant.soc.length === 0 || variant.soc.toLowerCase() !== soc.toLowerCase()) {
      return InstallError.SOC_MISMATCH;
    }
    if (variant.engineMin.length > 0 && compareVersion(engineVersion, variant.engineMin) < 0) {
      return InstallError.ENGINE_TOO_OLD;
    }
  }
  return InstallError.NONE;
}

/** 文件名是否按容器包处理（.clmpkg）；否则为单文件模型（GGUF 等） */
export function isPackageArchive(fileName: string): boolean {
  return fileName.toLowerCase().endsWith(PACKAGE_FILE_SUFFIX);
}

/**
 * 结合变体登记判断落盘包是否为容器包：
 * - 文件名以 .clmpkg 结尾 → 容器；
 * - 下载中的临时文件名为 .part，需按变体判断：npu 变体恒为 .clmpkg（.omc 双图 + 外置权重 + tokenizer），
 *   cpu 变体默认单文件 GGUF（fileCount = 1）；登记了多个文件（fileCount > 1）也按容器处理。
 */
export function isVariantArchive(variant: ModelVariant, fileName: string): boolean {
  if (isPackageArchive(fileName)) {
    return true;
  }
  if (variant.variant === BackendId.NPU) {
    return true;
  }
  return variant.fileCount > 1;
}

/** 由注册表条目 + 变体构造安装元信息（写入 install.json 与摘要 manifest） */
export function artifactMetaFrom(entry: ModelEntry, variant: ModelVariant, artifactId: string,
  engineVersion: string, installedAt: number): ArtifactMeta {
  const meta: ArtifactMeta = new ArtifactMeta();
  meta.artifactId = artifactId;
  meta.modelKey = entry.modelKey;
  meta.variant = variant.variant;
  meta.soc = variant.soc;
  meta.engineMin = variant.engineMin;
  meta.quant = variant.quant;
  meta.engineVersion = engineVersion;
  meta.installedAt = installedAt;
  return meta;
}

interface ArtifactMetaJson {
  artifactId?: string;
  modelKey?: string;
  variant?: string;
  soc?: string;
  engineMin?: string;
  quant?: string;
  engineVersion?: string;
  installedAt?: number;
}

export function serializeArtifactMeta(meta: ArtifactMeta): string {
  const obj: ArtifactMetaJson = {
    artifactId: meta.artifactId,
    modelKey: meta.modelKey,
    variant: meta.variant,
    soc: meta.soc,
    engineMin: meta.engineMin,
    quant: meta.quant,
    engineVersion: meta.engineVersion,
    installedAt: meta.installedAt
  };
  return JSON.stringify(obj);
}

export function parseArtifactMeta(text: string): ArtifactMeta | null {
  let raw: ArtifactMetaJson;
  try {
    const parsed: Object = JSON.parse(text) as Object;
    if (parsed === null || parsed === undefined) {
      return null;
    }
    raw = parsed as ArtifactMetaJson;
  } catch (err) {
    void err;
    return null;
  }
  if (typeof raw.artifactId !== 'string' || !isSafeArtifactId(raw.artifactId)) {
    return null;
  }
  if (typeof raw.modelKey !== 'string' || raw.modelKey.length === 0) {
    return null;
  }
  const variantStr: string = typeof raw.variant === 'string' ? raw.variant : '';
  if (variantStr !== BackendId.NPU && variantStr !== BackendId.CPU) {
    return null;
  }
  const meta: ArtifactMeta = new ArtifactMeta();
  meta.artifactId = raw.artifactId;
  meta.modelKey = raw.modelKey;
  meta.variant = variantStr === BackendId.NPU ? BackendId.NPU : BackendId.CPU;
  meta.soc = typeof raw.soc === 'string' ? raw.soc : '';
  meta.engineMin = typeof raw.engineMin === 'string' ? raw.engineMin : '';
  meta.quant = typeof raw.quant === 'string' ? raw.quant : '';
  meta.engineVersion = typeof raw.engineVersion === 'string' ? raw.engineVersion : '';
  meta.installedAt = typeof raw.installedAt === 'number' && Number.isFinite(raw.installedAt) ?
    Math.floor(raw.installedAt) : 0;
  return meta;
}

/** 安装 / 校验 / 下载共用的错误码文案（面向用户） */
export function installErrorText(code: string): string {
  if (code === InstallError.NOT_REGISTERED) {
    return '未登记的模型包：仅接受应用登记的模型变体';
  }
  if (code === InstallError.NOT_VERIFIED) {
    return '该模型变体尚未发布或未通过核验，暂不可下载';
  }
  if (code === InstallError.EMULATOR) {
    return '模拟器不支持 NPU 变体';
  }
  if (code === InstallError.SOC_MISMATCH) {
    return '该 NPU 变体不适用于当前设备芯片';
  }
  if (code === InstallError.ENGINE_TOO_OLD) {
    return '内置推理引擎版本过低，需要更新应用';
  }
  if (code === InstallError.SIZE_MISMATCH) {
    return '模型文件大小与登记不一致';
  }
  if (code === InstallError.SHA_MISMATCH) {
    return '模型文件校验失败（SHA-256 不一致）';
  }
  if (code === InstallError.MANIFEST_INVALID) {
    return '模型包内清单缺失或格式不正确';
  }
  if (code === InstallError.MANIFEST_MISMATCH) {
    return '模型包内容与登记的模型变体不一致';
  }
  if (code === InstallError.PACKAGE_UNSAFE_ENTRY) {
    return '模型包内含非法路径或未声明的文件';
  }
  if (code === InstallError.MISSING_FILE) {
    return '模型包缺少清单声明的文件';
  }
  if (code === InstallError.FILE_SIZE_MISMATCH) {
    return '模型包内文件大小不符';
  }
  if (code === InstallError.FILE_HASH_MISMATCH) {
    return '模型包内文件校验失败';
  }
  if (code === InstallError.UNZIP_FAILED) {
    return '模型包解压失败';
  }
  if (code === InstallError.SPACE_INSUFFICIENT) {
    return '存储空间不足';
  }
  if (code === InstallError.ALREADY_INSTALLED) {
    return '该模型变体已安装';
  }
  if (code === InstallError.IO_FAILED) {
    return '模型文件读写失败';
  }
  return '模型安装失败';
}
