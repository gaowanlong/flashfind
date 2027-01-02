/**
 * 模型仓库的真实文件端口（ModelFileIoPort → @kit.CoreFileKit fileIo）
 * ------------------------------------------------------------------
 * 路径语义：全部为沙箱内绝对路径（如 filesDir/models/...），由调用方拼接；
 * 目录创建 / 递归删除 / 剩余空间（statfs）/ 流式 SHA-256 / 大文件复制。
 * 错误直接抛出 BusinessError，由 ModelInstaller / ModelDownloader 映射为错误码。
 */
import { fileIo as fs, statfs } from '@kit.CoreFileKit';
import { parentDirOf } from '../core/SafePath';
import { Sha256Stream } from '../core/Sha256';
import { ModelFileIoPort } from '../core/SummaryModelPort';
import {
  appendBytes,
  copyPath,
  ensureDir,
  existsPath,
  listNames,
  readAllBytes,
  removeTree,
  renamePath,
  statSize,
  writeBytes
} from './FileIoSupport';

export class ModelFileIo implements ModelFileIoPort {
  async read(path: string): Promise<Uint8Array | null> {
    return readAllBytes(path);
  }

  async write(path: string, data: Uint8Array): Promise<void> {
    this.ensureParent(path);
    writeBytes(path, data);
  }

  async append(path: string, data: Uint8Array): Promise<void> {
    this.ensureParent(path);
    appendBytes(path, data);
  }

  async rename(from: string, to: string): Promise<void> {
    this.ensureParent(to);
    renamePath(from, to);
  }

  async remove(path: string): Promise<void> {
    removeTree(path);
  }

  async mkdir(path: string): Promise<void> {
    ensureDir(path);
  }

  async list(dir: string): Promise<string[]> {
    if (!existsPath(dir)) {
      return [];
    }
    return listNames(dir);
  }

  async stat(path: string): Promise<number> {
    return statSize(path);
  }

  async freeBytes(dir: string): Promise<number> {
    let probe: string = dir;
    while (probe.length > 1 && !existsPath(probe)) {
      const p: string = parentDirOf(probe);
      if (p.length === 0 || p === probe) {
        break;
      }
      probe = p;
    }
    try {
      return statfs.getFreeSizeSync(probe);
    } catch (err) {
      void err;
      return -1;
    }
  }

  async copyFile(from: string, to: string): Promise<void> {
    this.ensureParent(to);
    copyPath(from, to);
  }

  /** 流式 SHA-256（64 KiB 分块读取，不整文件进内存） */
  async sha256File(path: string): Promise<string> {
    const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
    try {
      const stream: Sha256Stream = new Sha256Stream();
      const CHUNK: number = 65536;
      const buf: ArrayBuffer = new ArrayBuffer(CHUNK);
      while (true) {
        const n: number = fs.readSync(file.fd, buf, { length: CHUNK });
        if (n <= 0) {
          break;
        }
        stream.update(new Uint8Array(buf, 0, n));
        if (n < CHUNK) {
          break;
        }
      }
      return stream.digestHex();
    } finally {
      fs.closeSync(file);
    }
  }

  private ensureParent(abs: string): void {
    const parent: string = parentDirOf(abs);
    if (parent.length > 0 && parent !== abs) {
      ensureDir(parent);
    }
  }
}
