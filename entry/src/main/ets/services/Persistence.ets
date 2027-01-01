import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { taskpool, util } from '@kit.ArkTS';
import { ChunkWriteResult, writeAllChunks } from '../core/ChunkWrite';
import { DirCacheEntry, FileRecord, IndexIssue, IndexRoot, SaveStatus } from '../core/Models';
import {
  SNAPSHOT_VERSION,
  SnapshotData,
  SnapshotDecodeResult,
  decodeSnapshotText
} from '../core/SnapshotSchema';
import { QUARANTINE_PREFIX, QuarantineFile, pickQuarantineToDelete } from '../core/SnapshotRetention';
import { logError, logWarn } from '../common/Log';
import { writeSnapshotTask } from './SnapshotWriter';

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
  /** 解码时剔除的无效或重复条目数；>0 表示快照已被自动修复，调用方应提示用户 */
  droppedEntries: number = 0;
  /** 快照由旧版本迁移而来时的原版本号（>0）；调用方应安排写回新格式 */
  migratedFrom: number = 0;
}

/**
 * 索引快照持久化
 * ------------------------------------------------------------------
 * 位置：应用沙箱 filesDir/flashfind-index.json（卸载应用时随沙箱一起清除）。
 * 写入（写入可靠性）：
 *   - 序列化为 UTF-8 字节后按 1 MiB 分块写入临时文件，逐次检查 writeSync 返回值，
 *     短写继续写剩余字节，返回 0/负数/越界/非整数均判失败（见 core/ChunkWrite）；
 *   - fsync 后校验临时文件大小必须等于编码后的字节数，再 rename 原子替换目标快照；
 *   - 每次写入使用独立临时文件名（*.tmp-<时间戳>-<序号>），失败时清理，避免并发写入互相覆盖；
 *   - saveAsync 把编码与写盘放到 TaskPool 工作线程执行，不阻塞 UI 线程；
 *     TaskPool 提交/执行异常时退回当前线程按同一套流程同步写入。
 * 读取：JSON 解析与逐条结构校验都在 core/SnapshotSchema 中完成（可单测）：
 *       - 顶层损坏（无法解析 / 版本不符 / 核心数组缺失）：坏文件改名 *.corrupt-<时间戳> 留存，
 *         返回 corrupted=true，由上层给出「缓存损坏，已安全忽略」的提示并回退为空索引；
 *       - 单条条目非法或重复：剔除该条目并继续加载其余数据，droppedEntries 记录剔除数量。
 * 说明：当前使用 JSON，便于调试与迁移；数十万条以上记录建议演进为列式/二进制快照。
 */
export class IndexPersistence {
  private filePath: string;
  private tempPrefix: string;
  private dirPath: string;
  private tempSeq: number = 0;

  constructor(context: common.UIAbilityContext) {
    this.dirPath = context.filesDir;
    this.filePath = context.filesDir + '/flashfind-index.json';
    this.tempPrefix = context.filesDir + '/flashfind-index.json.tmp';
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
    let text: string = '';
    try {
      text = fs.readTextSync(this.filePath);
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      result.ok = false;
      result.corrupted = true;
      result.message = err.message ? err.message : '索引缓存无法读取';
      logWarn('persist', 'load unreadable: ' + result.message);
      this.quarantine();
      return result;
    }
    const decoded: SnapshotDecodeResult = decodeSnapshotText(text);
    if (!decoded.ok || decoded.data === null) {
      result.ok = false;
      result.corrupted = true;
      result.message = decoded.message.length > 0 ? decoded.message : '索引缓存无法解析';
      logWarn('persist', 'load corrupt: ' + result.message);
      this.quarantine();
      return result;
    }
    const data: SnapshotData = decoded.data;
    const snapshot: PersistedSnapshot = new PersistedSnapshot();
    snapshot.version = data.version;
    snapshot.savedAt = data.savedAt;
    snapshot.roots = data.roots;
    snapshot.excludes = data.excludes;
    snapshot.records = data.records;
    snapshot.dirCaches = data.dirCaches;
    snapshot.issues = data.issues;
    result.ok = true;
    result.snapshot = snapshot;
    result.droppedEntries = data.droppedTotal();
    result.migratedFrom = decoded.migratedFrom;
    return result;
  }

  /** 把损坏的缓存文件改名为 *.corrupt-<时间戳> 留存；留存失败不阻塞启动 */
  quarantine(): void {
    try {
      const badPath: string = this.filePath + '.corrupt-' + Date.now().toString();
      fs.renameSync(this.filePath, badPath);
    } catch (error) {
      // 留存失败不阻塞启动；下一次保存会覆盖损坏文件
    }
  }

  /**
   * 清理历史遗留的损坏隔离文件，仅保留最新 keep 份（默认 1）。
   * 只处理 `flashfind-index.json.corrupt-*` 前缀的文件，不触碰快照本体与临时文件；任何失败均静默忽略。
   * 返回实际删除数量。
   */
  async cleanupQuarantine(keep: number = 1): Promise<number> {
    let removed: number = 0;
    try {
      const names: string[] = await fs.listFile(this.dirPath);
      const files: QuarantineFile[] = [];
      for (let i = 0; i < names.length; i++) {
        if (names[i].length > QUARANTINE_PREFIX.length && names[i].startsWith(QUARANTINE_PREFIX)) {
          let mtimeMs: number = 0;
          try {
            mtimeMs = fs.statSync(this.dirPath + '/' + names[i]).mtime * 1000;
          } catch (statError) {
            mtimeMs = 0;
          }
          files.push(new QuarantineFile(names[i], mtimeMs));
        }
      }
      const drop: string[] = pickQuarantineToDelete(files, keep);
      for (let i = 0; i < drop.length; i++) {
        try {
          fs.unlinkSync(this.dirPath + '/' + drop[i]);
          removed++;
        } catch (unlinkError) {
          // 单个文件删除失败不影响其余清理
        }
      }
    } catch (error) {
      // 目录不可读等：跳过清理，不阻塞启动
    }
    return removed;
  }

  /**
   * 异步保存：序列化仍在调用线程（JSON.stringify 为同步 CPU 操作），
   * 编码、分块写入、fsync、大小校验与 rename 在 TaskPool 工作线程完成。
   * TaskPool 不可用或序列化/执行失败（如任务参数传输异常）时回退为当前线程同步写入。
   */
  async saveAsync(snapshot: PersistedSnapshot): Promise<SaveStatus> {
    const status: SaveStatus = new SaveStatus();
    const text: string = this.serialize(snapshot);
    if (text.length === 0) {
      status.ok = false;
      status.message = '索引序列化失败';
      return status;
    }
    const tempPath: string = this.nextTempPath();
    try {
      const raw: Object = await taskpool.execute(writeSnapshotTask, tempPath, this.filePath, text);
      const message: string = raw as string;
      if (message !== undefined && message !== null && message.length > 0) {
        this.removeQuietly(tempPath);
        status.ok = false;
        status.message = message;
        return status;
      }
      status.ok = true;
      return status;
    } catch (error) {
      // TaskPool 提交/执行异常：退回调用线程同步写入，仍保证数据落盘与校验
      return this.saveTextSync(text, tempPath);
    }
  }

  /** 当前线程同步保存（saveAsync 的回退路径，也可独立使用） */
  save(snapshot: PersistedSnapshot): SaveStatus {
    const text: string = this.serialize(snapshot);
    if (text.length === 0) {
      const status: SaveStatus = new SaveStatus();
      status.ok = false;
      status.message = '索引序列化失败';
      return status;
    }
    return this.saveTextSync(text, this.nextTempPath());
  }

  /** 更新版本与保存时间后序列化；序列化失败返回空串 */
  private serialize(snapshot: PersistedSnapshot): string {
    snapshot.version = SNAPSHOT_VERSION;
    snapshot.savedAt = Date.now();
    try {
      const text: string = JSON.stringify(snapshot);
      if (text === undefined || text === null || text.length === 0) {
        return '';
      }
      return text;
    } catch (error) {
      return '';
    }
  }

  private saveTextSync(text: string, tempPath: string): SaveStatus {
    const status: SaveStatus = new SaveStatus();
    let fd: number = -1;
    try {
      const encoder: util.TextEncoder = new util.TextEncoder();
      const bytes: Uint8Array = encoder.encodeInto(text);
      const total: number = bytes.length;
      const buffer: ArrayBuffer = bytes.buffer as ArrayBuffer;
      this.removeQuietly(tempPath);
      const file: fs.File = fs.openSync(tempPath, fs.OpenMode.CREATE | fs.OpenMode.READ_WRITE | fs.OpenMode.TRUNC);
      fd = file.fd;
      const outcome: ChunkWriteResult = writeAllChunks(total, (offset: number, length: number): number => {
        return fs.writeSync(fd, buffer.slice(offset, offset + length));
      });
      if (!outcome.ok) {
        throw new Error(outcome.message);
      }
      fs.fsyncSync(fd);
      const stat: fs.Stat = fs.statSync(tempPath);
      if (stat.size !== total) {
        throw new Error('临时文件大小校验失败（期望 ' + total.toString() + ' 字节，实际 ' +
          stat.size.toString() + ' 字节）');
      }
      fs.closeSync(fd);
      fd = -1;
      fs.renameSync(tempPath, this.filePath);
      status.ok = true;
      return status;
    } catch (error) {
      if (fd >= 0) {
        try {
          fs.closeSync(fd);
        } catch (closeError) {
          // 忽略关闭异常
        }
      }
      this.removeQuietly(tempPath);
      const err: BusinessError = error as BusinessError;
      status.ok = false;
      status.message = (err !== undefined && err !== null && err.message !== undefined && err.message.length > 0) ?
        err.message : '写入索引缓存失败';
      logError('persist', 'sync save failed: ' + status.message);
      return status;
    }
  }

  private removeQuietly(path: string): void {
    try {
      if (fs.accessSync(path)) {
        fs.unlinkSync(path);
      }
    } catch (error) {
      // 文件不存在或无法删除：不影响结果判断
    }
  }

  private nextTempPath(): string {
    this.tempSeq++;
    return this.tempPrefix + '-' + Date.now().toString(36) + '-' + this.tempSeq.toString(36);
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
