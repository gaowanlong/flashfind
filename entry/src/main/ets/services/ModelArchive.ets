/**
 * 模型包解包端口（ArchivePort → @kit.BasicServicesKit zlib）
 * ------------------------------------------------------------------
 * .clmpkg 为 zip 容器；zlib.decompressFile 解压到指定临时目录。
 * 路径穿越条目由 ModelInstaller 的解包后扫描兜底（只接受清单声明文件），
 * 不使用任何网络能力。
 */
import { zlib } from '@kit.BasicServicesKit';
import { ArchivePort } from '../core/SummaryModelPort';

export class ZlibArchivePort implements ArchivePort {
  async extract(zipPath: string, destDir: string): Promise<void> {
    const options: zlib.Options = {
      level: zlib.CompressLevel.COMPRESS_LEVEL_DEFAULT_COMPRESSION,
      memLevel: zlib.MemLevel.MEM_LEVEL_DEFAULT,
      strategy: zlib.CompressStrategy.COMPRESS_STRATEGY_DEFAULT_STRATEGY
    };
    await zlib.decompressFile(zipPath, destDir, options);
  }
}
