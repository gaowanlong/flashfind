import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { DirCacheEntry, FileRecord, IndexIssue, IndexRoot, SaveStatus } from '../core/Models';

export const SNAPSHOT_VERSION: number = 1;

export class PersistedSnapshot {
  version: number = SNAPSHOT_VERSION;
  savedAt: number = 0;
  roots: IndexRoot[] = [];
  excludes: string[] = [];
  records: FileRecord[] = [];
  dirCaches: DirCacheEntry[] = [];
  issues: IndexIssue[] = [];
}

export class LoadResult {
  ok: boolean = false;
  existed: boolean = false;
  corrupted: boolean = false;
  message: string = '';
  snapshot: PersistedSnapshot | null = null;
}

/**
 * 索引快照持久化
 * ------------------------------------------------------------------
 * 位置：应用沙箱 filesDir/flashfind-index.json（卸载应用时随沙箱一起清除）。
 * 写入：临时文件 -> fsync -> rename 原子替换，避免进程被杀时留下半个 JSON。
 * 读取：版本或结构不合法时，将坏文件改名为 *.corrupt-<时间戳> 留存，并返回 corrupted=true，
 *      由上层给出「缓存损坏，已安全忽略」的提示并回退为空索引。
 * 说明：当前使用 JSON，便于调试与迁移；数十万条以上记录建议演进为列式/二进制快照。
 */
export class IndexPersistence {
  private filePath: string;
  private tempPath: string;

  constructor(context: common.UIAbilityContext) {
    this.filePath = context.filesDir + '/flashfind-index.json';
    this.tempPath = context.filesDir + '/flashfind-index.json.tmp';
  }

  getPath(): string {
    return this.filePath;
  }

  load(): LoadResult {
    const result: LoadResult = new LoadResult();
    let exists: boolean = false;
    try {
      exists = fs.accessSync(this.filePath);
    } catch (error) {
      exists = false;
    }
    if (!exists) {
      result.ok = true;
      result.existed = false;
      result.snapshot = null;
      return result;
    }
    result.existed = true;
    try {
      const text: string = fs.readTextSync(this.filePath);
      const raw: PersistedSnapshot = JSON.parse(text) as PersistedSnapshot;
      if (raw === null || raw === undefined || raw.version !== SNAPSHOT_VERSION) {
        result.ok = false;
        result.corrupted = true;
        result.message = '索引缓存版本不兼容';
        this.quarantine();
        return result;
      }
      if (!Array.isArray(raw.roots) || !Array.isArray(raw.excludes) || !Array.isArray(raw.records) ||
        !Array.isArray(raw.dirCaches)) {
        result.ok = false;
        result.corrupted = true;
        result.message = '索引缓存结构不完整';
        this.quarantine();
        return result;
      }
      if (!Array.isArray(raw.issues)) {
        raw.issues = [];
      }
      raw.savedAt = raw.savedAt > 0 ? raw.savedAt : 0;
      result.ok = true;
      result.snapshot = raw;
      return result;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      result.ok = false;
      result.corrupted = true;
      result.message = err.message ? err.message : '索引缓存无法解析';
      this.quarantine();
      return result;
    }
  }

  private quarantine(): void {
    try {
      const badPath: string = this.filePath + '.corrupt-' + Date.now().toString();
      fs.renameSync(this.filePath, badPath);
    } catch (error) {
      // 留存失败不阻塞启动；下一次保存会覆盖损坏文件
    }
  }

  save(snapshot: PersistedSnapshot): SaveStatus {
    const status: SaveStatus = new SaveStatus();
    snapshot.version = SNAPSHOT_VERSION;
    snapshot.savedAt = Date.now();
    let file: fs.File | null = null;
    try {
      const text: string = JSON.stringify(snapshot);
      if (text === undefined) {
        status.ok = false;
        status.message = '索引序列化失败';
        return status;
      }
      try {
        if (fs.accessSync(this.tempPath)) {
          fs.unlinkSync(this.tempPath);
        }
      } catch (error) {
        // 临时文件不存在
      }
      file = fs.openSync(this.tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fs.writeSync(file.fd, text);
      fs.fsyncSync(file.fd);
      fs.closeSync(file);
      file = null;
      fs.renameSync(this.tempPath, this.filePath);
      status.ok = true;
      return status;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      if (file !== null) {
        try {
          fs.closeSync(file);
        } catch (closeError) {
          // 忽略关闭异常
        }
      }
      status.ok = false;
      status.message = err.message ? err.message : '写入索引缓存失败';
      return status;
    }
  }

  /** 测试/重置：删除索引缓存（不回滚权限） */
  remove(): void {
    try {
      if (fs.accessSync(this.filePath)) {
        fs.unlinkSync(this.filePath);
      }
    } catch (error) {
      // 忽略
    }
  }
}
