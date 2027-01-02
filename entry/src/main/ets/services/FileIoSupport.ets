/**
 * fileIo 同步辅助（仅供生产服务复用；Node 单测不加载本文件）
 * ------------------------------------------------------------------
 * 统一处理：按块读取、追加 / 覆盖写入、递归删除、目录创建与存在性判断。
 * 全部为同步调用（沙箱内小文件 / 顺序读写），出错直接抛 BusinessError 交由调用方映射。
 */
import { fileIo as fs } from '@kit.CoreFileKit';

/** 读取文件全部字节；不存在返回 null */
export function readAllBytes(path: string): Uint8Array | null {
  let st: fs.Stat;
  try {
    st = fs.statSync(path);
  } catch (err) {
    void err;
    return null;
  }
  if (!st.isFile()) {
    return null;
  }
  const size: number = st.size;
  if (size <= 0) {
    return new Uint8Array(0);
  }
  const out: Uint8Array = new Uint8Array(size);
  const file: fs.File = fs.openSync(path, fs.OpenMode.READ_ONLY);
  try {
    const CHUNK: number = 65536;
    const buf: ArrayBuffer = new ArrayBuffer(Math.min(CHUNK, size));
    let pos: number = 0;
    while (pos < size) {
      const want: number = Math.min(buf.byteLength, size - pos);
      const n: number = fs.readSync(file.fd, buf, { offset: pos, length: want });
      if (n <= 0) {
        break;
      }
      out.set(new Uint8Array(buf, 0, n), pos);
      pos += n;
    }
    return pos === size ? out : out.slice(0, pos);
  } finally {
    fs.closeSync(file);
  }
}

function toArrayBuffer(data: Uint8Array): ArrayBuffer {
  if (data.byteOffset === 0 && data.byteLength === data.buffer.byteLength) {
    return data.buffer as ArrayBuffer;
  }
  const copy: Uint8Array = new Uint8Array(data.byteLength);
  copy.set(data);
  return copy.buffer;
}

/** 覆盖写入（父目录需已存在） */
export function writeBytes(path: string, data: Uint8Array): void {
  const file: fs.File = fs.openSync(path,
    fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY);
  try {
    if (data.byteLength === 0) {
      return;
    }
    const buf: ArrayBuffer = toArrayBuffer(data);
    let written: number = 0;
    while (written < data.byteLength) {
      // 文件指针随写入推进：每次写剩余部分（不传 offset，避免不同版本对 offset 语义差异）
      const piece: ArrayBuffer = written === 0 ? buf : buf.slice(written);
      const n: number = fs.writeSync(file.fd, piece);
      if (n <= 0) {
        break;
      }
      written += n;
    }
  } finally {
    fs.closeSync(file);
  }
}

/** 追加写入（不存在则创建，父目录需已存在） */
export function appendBytes(path: string, data: Uint8Array): void {
  if (data.byteLength === 0) {
    // 空追加：确保文件存在即可
    const f: fs.File = fs.openSync(path, fs.OpenMode.CREATE | fs.OpenMode.WRITE_ONLY);
    fs.closeSync(f);
    return;
  }
  const file: fs.File = fs.openSync(path,
    fs.OpenMode.CREATE | fs.OpenMode.APPEND | fs.OpenMode.WRITE_ONLY);
  try {
    const buf: ArrayBuffer = toArrayBuffer(data);
    let written: number = 0;
    while (written < data.byteLength) {
      const piece: ArrayBuffer = written === 0 ? buf : buf.slice(written);
      const n: number = fs.writeSync(file.fd, piece);
      if (n <= 0) {
        break;
      }
      written += n;
    }
  } finally {
    fs.closeSync(file);
  }
}

/** 重命名 / 移动（同分区原子；目标已存在时覆盖） */
export function renamePath(from: string, to: string): void {
  fs.renameSync(from, to);
}

/** 路径是否存在 */
export function existsPath(path: string): boolean {
  try {
    return fs.accessSync(path);
  } catch (err) {
    void err;
    return false;
  }
}

/** 递归创建目录（已存在不报错） */
export function ensureDir(path: string): void {
  if (path.length === 0 || existsPath(path)) {
    return;
  }
  fs.mkdirSync(path, true);
}

/** 复制文件（覆盖目标） */
export function copyPath(from: string, to: string): void {
  fs.copyFileSync(from, to);
}

/** 字节数；文件返回大小，目录返回 0，不存在返回 -1 */
export function statSize(path: string): number {
  try {
    const st: fs.Stat = fs.statSync(path);
    return st.isDirectory() ? 0 : st.size;
  } catch (err) {
    void err;
    return -1;
  }
}

/** 列出目录下的直接子项名称（不含 . 与 ..）；目录不存在返回空数组 */
export function listNames(dir: string): string[] {
  try {
    return fs.listFileSync(dir);
  } catch (err) {
    void err;
    return [];
  }
}

/** 递归删除文件或目录；不存在不报错 */
export function removeTree(path: string): void {
  let st: fs.Stat;
  try {
    st = fs.statSync(path);
  } catch (err) {
    void err;
    return;
  }
  if (st.isDirectory()) {
    const names: string[] = listNames(path);
    for (let i = 0; i < names.length; i++) {
      removeTree(path + '/' + names[i]);
    }
    try {
      fs.rmdirSync(path);
    } catch (err) {
      void err;
    }
    return;
  }
  try {
    fs.unlinkSync(path);
  } catch (err) {
    void err;
  }
}
