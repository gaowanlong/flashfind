/**
 * AI 摘要索引的真实存储端口（StoreIoPort → @kit.CoreFileKit fileIo）
 * ------------------------------------------------------------------
 * 路径规则：对外只接受相对 AI 索引根目录的安全相对路径（core/SafePath 校验），
 * 统一拼到 rootDir（沙箱 filesDir/ai-summary）之下，杜绝 `..` 穿越。
 * 失败语义：
 * - read：不存在 / 非普通文件 → null；其余 IO 错误抛出；
 * - remove：不存在不报错；
 * - list：目录不存在返回空数组；
 * - stat：不存在返回 -1（目录返回 0）。
 */
import { StoreIoPort } from '../core/SummaryModelPort';
import { joinUnderRoot, parentDirOf } from '../core/SafePath';
import {
  appendBytes,
  ensureDir,
  existsPath,
  listNames,
  readAllBytes,
  removeTree,
  renamePath,
  statSize,
  writeBytes
} from './FileIoSupport';

export class FileStoreIo implements StoreIoPort {
  private rootDir: string;

  constructor(rootDir: string) {
    let r: string = rootDir;
    while (r.length > 1 && r.endsWith('/')) {
      r = r.substring(0, r.length - 1);
    }
    this.rootDir = r;
  }

  root(): string {
    return this.rootDir;
  }

  private resolve(rel: string): string {
    const p: string | null = joinUnderRoot(this.rootDir, rel);
    if (p === null) {
      throw new Error('UNSAFE_PATH');
    }
    return p;
  }

  private ensureParent(abs: string): void {
    const parent: string = parentDirOf(abs);
    if (parent.length > 0 && parent !== abs) {
      ensureDir(parent);
    }
  }

  async read(path: string): Promise<Uint8Array | null> {
    return readAllBytes(this.resolve(path));
  }

  async write(path: string, data: Uint8Array): Promise<void> {
    const abs: string = this.resolve(path);
    this.ensureParent(abs);
    writeBytes(abs, data);
  }

  async append(path: string, data: Uint8Array): Promise<void> {
    const abs: string = this.resolve(path);
    this.ensureParent(abs);
    appendBytes(abs, data);
  }

  async rename(from: string, to: string): Promise<void> {
    const src: string = this.resolve(from);
    const dst: string = this.resolve(to);
    this.ensureParent(dst);
    renamePath(src, dst);
  }

  async remove(path: string): Promise<void> {
    removeTree(this.resolve(path));
  }

  async list(dir: string): Promise<string[]> {
    // 空串表示索引根目录本身（与 StoreIoPort 的单测内存实现一致）
    const abs: string | null = dir.length === 0 ? this.rootDir : joinUnderRoot(this.rootDir, dir);
    if (abs === null) {
      return [];
    }
    if (!existsPath(abs)) {
      return [];
    }
    return listNames(abs);
  }

  async stat(path: string): Promise<number> {
    if (path.length === 0) {
      return statSize(this.rootDir);
    }
    const abs: string | null = joinUnderRoot(this.rootDir, path);
    if (abs === null) {
      return -1;
    }
    return statSize(abs);
  }
}
