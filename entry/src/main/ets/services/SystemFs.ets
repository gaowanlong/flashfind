import { fileIo as fs } from '@kit.CoreFileKit';
import { FsPort, FsStatInfo } from '../core/FsPort';

/**
 * 生产环境的文件系统只读端口实现
 * ------------------------------------------------------------------
 * 包装 @kit.CoreFileKit 的 fileIo：`lstat` 的 mtime 为秒，统一换算为毫秒后交给扫描器；
 * 其余字段原样转交。错误对象（BusinessError，含 code / message）直接向上抛出，
 * 由扫描器经 core/FileErrors 统一映射为权限 / 不存在 / IO 等分类。
 */
export class SystemFs implements FsPort {
  async lstat(path: string): Promise<FsStatInfo> {
    const st: fs.Stat = await fs.lstat(path);
    return new FsStatInfo(st.isDirectory(), st.isSymbolicLink(), st.size, st.mtime * 1000);
  }

  async listFile(path: string): Promise<string[]> {
    const names: string[] = await fs.listFile(path);
    return names;
  }
}
