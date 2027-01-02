/**
 * 模型安装器（下载与本地导入共用；设计方案 §2.6.2 / §2.6.4）
 * ------------------------------------------------------------------
 * 只依赖端口（ModelFileIoPort / ArchivePort / ModelRegistryPort），Node 单测用内存实现覆盖：
 *   校验登记与适用性 → 整包字节数与 SHA-256 → 解包到 models/.<artifactId>.tmp/
 *   → 包内清单逐项校验（安全路径 / 内容大小 / SHA-256 / 无多余文件）
 *   → 写 install.json → 原子改名为 models/<artifactId>/
 * 任何失败都清掉临时目录，已有安装保持原状；校验通过前不会出现在 models/ 正常目录下。
 */
import {
  ArtifactMeta,
  ModelEntry,
  ModelVariant
} from '../core/AiBackendModels';
import {
  artifactMetaFrom,
  checkVariantApplicable,
  findVariantById,
  InstallError,
  INSTALL_SIDECAR_NAME,
  isVariantArchive,
  PackageFileEntry,
  PackageManifest,
  parseArtifactMeta,
  parsePackageManifest,
  RAW_MODEL_FILE_NAME,
  serializeArtifactMeta,
  validatePackageManifest
} from '../core/ModelPackage';
import { isSafeArtifactId } from '../core/SafePath';
import { isSha256Hex } from '../core/Sha256';
import { spaceEnough } from '../core/AiDownloadPolicy';
import { utf8Decode, utf8Encode } from '../core/AiSummaryCodec';
import { ArchivePort, ModelFileIoPort, ModelRegistryPort } from '../core/SummaryModelPort';

/** 安装上下文：目标目录、设备信息与时间（测试可注入） */
export class ModelInstallContext {
  modelsDir: string = '';
  soc: string = '';
  engineVersion: string = '';
  isEmulator: boolean = false;
  nowMs: number = 0;
  /** 已安装时是否覆盖重装 */
  force: boolean = false;
}

export class InstallResult {
  ok: boolean = false;
  artifactId: string = '';
  error: string = '';
}

const MAX_EXTRACT_DEPTH: number = 5;

export class ModelInstaller {
  private io: ModelFileIoPort;
  private archive: ArchivePort;
  private registry: ModelRegistryPort;

  constructor(io: ModelFileIoPort, archive: ArchivePort, registry: ModelRegistryPort) {
    this.io = io;
    this.archive = archive;
    this.registry = registry;
  }

  artifactDirOf(artifactId: string, modelsDir: string): string {
    return modelsDir + '/' + artifactId;
  }

  tmpDirOf(artifactId: string, modelsDir: string): string {
    return modelsDir + '/.' + artifactId + '.tmp';
  }

  partDirOf(modelsDir: string): string {
    return modelsDir + '/.downloading';
  }

  partPathOf(artifactId: string, modelsDir: string): string {
    return modelsDir + '/.downloading/' + artifactId + '.part';
  }

  async isInstalled(artifactId: string, modelsDir: string): Promise<boolean> {
    if (!isSafeArtifactId(artifactId)) {
      return false;
    }
    const size: number = await this.io.stat(this.artifactDirOf(artifactId, modelsDir));
    return size >= 0;
  }

  /**
   * 安装一个已下载 / 已导入的模型包（packagePath 为 .part 或本地模型包文件的逻辑路径）。
   * 成功后 packagePath 原文件保留，由调用方决定是否删除；失败时方会清理临时目录。
   */
  async install(packagePath: string, artifactId: string, ctx: ModelInstallContext): Promise<InstallResult> {
    const res: InstallResult = new InstallResult();
    res.artifactId = artifactId;
    res.error = InstallError.NONE;
    if (!isSafeArtifactId(artifactId)) {
      res.error = InstallError.NOT_REGISTERED;
      return res;
    }
    const entry: ModelEntry | null = this.registry.findVariant(artifactId);
    if (entry === null) {
      res.error = InstallError.NOT_REGISTERED;
      return res;
    }
    const variant: ModelVariant | null = findVariantById(entry, artifactId);
    if (variant === null) {
      res.error = InstallError.NOT_REGISTERED;
      return res;
    }
    const shaExpected: string = variant.sha256.toLowerCase();
    if (!variant.verified || !isSha256Hex(shaExpected)) {
      res.error = InstallError.NOT_VERIFIED;
      return res;
    }
    const applicable: string = checkVariantApplicable(variant, ctx.soc, ctx.engineVersion, ctx.isEmulator);
    if (applicable.length > 0) {
      res.error = applicable;
      return res;
    }

    const artifactDir: string = this.artifactDirOf(artifactId, ctx.modelsDir);
    const tmpDir: string = this.tmpDirOf(artifactId, ctx.modelsDir);
    try {
      const pkgSize: number = await this.io.stat(packagePath);
      if (pkgSize < 0) {
        res.error = InstallError.IO_FAILED;
        return res;
      }
      if (variant.bytes > 0 && pkgSize !== variant.bytes) {
        res.error = InstallError.SIZE_MISMATCH;
        return res;
      }
      const pkgHash: string = (await this.io.sha256File(packagePath)).toLowerCase();
      if (pkgHash !== shaExpected) {
        res.error = InstallError.SHA_MISMATCH;
        return res;
      }
      const existingSize: number = await this.io.stat(artifactDir);
      if (existingSize >= 0 && !ctx.force) {
        res.error = InstallError.ALREADY_INSTALLED;
        return res;
      }
      const free: number = await this.io.freeBytes(ctx.modelsDir);
      if (!spaceEnough(free, variant.bytes)) {
        res.error = InstallError.SPACE_INSUFFICIENT;
        return res;
      }
      await this.io.mkdir(ctx.modelsDir);
      await this.io.remove(tmpDir);
      await this.io.mkdir(tmpDir);
    } catch (err) {
      void err;
      res.error = InstallError.IO_FAILED;
      return res;
    }

    const meta: ArtifactMeta = artifactMetaFrom(entry, variant, artifactId, ctx.engineVersion, ctx.nowMs);
    let failure: string = InstallError.NONE;
    if (isVariantArchive(variant, packagePath)) {
      failure = await this.installArchive(packagePath, tmpDir, entry, variant);
    } else {
      failure = await this.installRaw(packagePath, tmpDir, variant);
    }
    if (failure.length > 0) {
      await this.cleanup(tmpDir);
      res.error = failure;
      return res;
    }
    // 写 install.json 侧车与原子切换目录
    try {
      await this.io.write(tmpDir + '/' + INSTALL_SIDECAR_NAME, utf8Encode(serializeArtifactMeta(meta)));
      if (await this.io.stat(artifactDir) >= 0) {
        await this.io.remove(artifactDir);
      }
      await this.io.rename(tmpDir, artifactDir);
    } catch (err) {
      void err;
      await this.cleanup(tmpDir);
      res.error = InstallError.IO_FAILED;
      return res;
    }
    res.ok = true;
    return res;
  }

  /** 解包 .clmpkg 并按包内清单逐项校验 */
  private async installArchive(packagePath: string, tmpDir: string, entry: ModelEntry,
    variant: ModelVariant): Promise<string> {
    try {
      await this.archive.extract(packagePath, tmpDir);
    } catch (err) {
      void err;
      return InstallError.UNZIP_FAILED;
    }
    let manifestText: string = '';
    try {
      const raw: Uint8Array | null = await this.io.read(tmpDir + '/manifest.json');
      if (raw === null) {
        return InstallError.MANIFEST_INVALID;
      }
      manifestText = utf8Decode(raw, 0, raw.length);
    } catch (err) {
      void err;
      return InstallError.IO_FAILED;
    }
    const parsed = parsePackageManifest(manifestText);
    if (!parsed.ok || parsed.manifest === null) {
      return parsed.error.length > 0 ? parsed.error : InstallError.MANIFEST_INVALID;
    }
    const m: PackageManifest = parsed.manifest;
    const mismatch: string = validatePackageManifest(m, entry, variant);
    if (mismatch.length > 0) {
      return mismatch;
    }
    // 逐文件核对：存在、大小、SHA-256
    for (let i = 0; i < m.files.length; i++) {
      const f: PackageFileEntry = m.files[i];
      const p: string = tmpDir + '/' + f.name;
      const size: number = await this.io.stat(p);
      if (size < 0) {
        return InstallError.MISSING_FILE;
      }
      if (size !== f.bytes) {
        return InstallError.FILE_SIZE_MISMATCH;
      }
      const hash: string = (await this.io.sha256File(p)).toLowerCase();
      if (hash !== f.sha256) {
        return InstallError.FILE_HASH_MISMATCH;
      }
    }
    // 不允许多余文件 / 目录（防解包夹带）
    const allowed: Set<string> = new Set<string>();
    allowed.add('manifest.json');
    for (let i = 0; i < m.files.length; i++) {
      allowed.add(m.files[i].name);
    }
    const extra: string = await this.findUnexpected(tmpDir, '', allowed, 0);
    if (extra.length > 0) {
      return InstallError.PACKAGE_UNSAFE_ENTRY;
    }
    return InstallError.NONE;
  }

  /** 单文件模型（GGUF 等）：整包哈希已在 install 校验，复制到临时目录的规范文件名 */
  private async installRaw(packagePath: string, tmpDir: string, variant: ModelVariant): Promise<string> {
    const dest: string = tmpDir + '/' + RAW_MODEL_FILE_NAME;
    try {
      await this.io.copyFile(packagePath, dest);
      const size: number = await this.io.stat(dest);
      if (variant.bytes > 0 && size !== variant.bytes) {
        return InstallError.FILE_SIZE_MISMATCH;
      }
    } catch (err) {
      void err;
      return InstallError.IO_FAILED;
    }
    return InstallError.NONE;
  }

  /**
   * 扫描解包目录：只允许声明过的文件；目录必须是某个声明文件的前缀目录。
   * 返回非空字符串表示发现未声明条目（含越界 / 多余文件）。
   */
  private async findUnexpected(root: string, rel: string, allowed: Set<string>, depth: number): Promise<string> {
    if (depth > MAX_EXTRACT_DEPTH) {
      return 'DEPTH';
    }
    let names: string[] = [];
    const dir: string = rel.length === 0 ? root : root + '/' + rel;
    try {
      names = await this.io.list(dir);
    } catch (err) {
      void err;
      return '';
    }
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      const childRel: string = rel.length === 0 ? name : rel + '/' + name;
      if (allowed.has(childRel)) {
        continue;
      }
      // 不是声明文件：可能是声明文件的上级目录，或多余条目
      let hasAllowedChild: boolean = false;
      allowed.forEach((a: string) => {
        if (a.startsWith(childRel + '/')) {
          hasAllowedChild = true;
        }
      });
      if (!hasAllowedChild) {
        return childRel;
      }
      const inner: string = await this.findUnexpected(root, childRel, allowed, depth + 1);
      if (inner.length > 0) {
        return inner;
      }
    }
    return '';
  }

  private async cleanup(tmpDir: string): Promise<void> {
    try {
      await this.io.remove(tmpDir);
    } catch (err) {
      // 清理失败不覆盖原始错误码，仅忽略
      void err;
    }
  }

  /** 卸载（删除整个变体目录）；幂等 */
  async uninstall(artifactId: string, modelsDir: string): Promise<boolean> {
    if (!isSafeArtifactId(artifactId)) {
      return false;
    }
    try {
      await this.io.remove(this.artifactDirOf(artifactId, modelsDir));
      return true;
    } catch (err) {
      void err;
      return false;
    }
  }

  /** 列出已安装变体（扫描 modelsDir 下带 install.json 的目录；隐藏目录与临时目录跳过） */
  async listInstalled(modelsDir: string): Promise<ArtifactMeta[]> {
    const out: ArtifactMeta[] = [];
    let names: string[] = [];
    try {
      names = await this.io.list(modelsDir);
    } catch (err) {
      void err;
      return out;
    }
    for (let i = 0; i < names.length; i++) {
      const name: string = names[i];
      if (name.startsWith('.') || !isSafeArtifactId(name)) {
        continue;
      }
      const dir: string = modelsDir + '/' + name;
      try {
        const raw: Uint8Array | null = await this.io.read(dir + '/' + INSTALL_SIDECAR_NAME);
        if (raw === null) {
          continue;
        }
        const meta: ArtifactMeta | null = parseArtifactMeta(utf8Decode(raw, 0, raw.length));
        if (meta !== null && meta.artifactId === name) {
          out.push(meta);
        }
      } catch (err) {
        void err;
      }
    }
    return out;
  }
}
