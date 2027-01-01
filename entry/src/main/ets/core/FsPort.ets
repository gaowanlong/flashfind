/**
 * 文件系统只读端口（纯接口，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * FileSystemScanner 只依赖两个只读能力：`lstat`（条目属性）与 `listFile`（目录枚举）。
 * - 生产实现：services/SystemFs.ets（包装 @kit.CoreFileKit 的 fileIo，mtime 统一换算为毫秒）；
 * - 单测实现：scripts/run-core-tests.mjs 中的内存 FakeFs，可注入枚举 / 属性读取失败、
 *   动态修改目录 mtime 与条目，从而在无鸿蒙设备的环境下覆盖增量扫描的各条分支。
 * lstat / listFile 失败时抛出与系统一致的对象（含 code / message），由 core/FileErrors 统一映射。
 */

/** 条目属性（只读）：lstat 结果中扫描器需要的字段，mtimeMs 为毫秒 */
export class FsStatInfo {
  isDirectory: boolean = false;
  isSymbolicLink: boolean = false;
  size: number = 0;
  mtimeMs: number = 0;

  constructor(isDirectory: boolean = false, isSymbolicLink: boolean = false, size: number = 0, mtimeMs: number = 0) {
    this.isDirectory = isDirectory;
    this.isSymbolicLink = isSymbolicLink;
    this.size = size;
    this.mtimeMs = mtimeMs;
  }
}

/** 文件系统只读端口：扫描器只通过它访问文件系统 */
export interface FsPort {
  /** 读取路径自身属性（不跟随符号链接）；不存在或不可访问时抛出含 code / message 的错误对象 */
  lstat(path: string): Promise<FsStatInfo>;

  /** 列出目录直接子项名称（不保证排序）；目录不可读时抛出含 code / message 的错误对象 */
  listFile(path: string): Promise<string[]>;
}
