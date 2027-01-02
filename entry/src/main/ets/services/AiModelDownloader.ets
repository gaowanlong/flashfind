/**
 * 模型下载器（全应用唯一联网模块；设计方案 §2.6.2 / §8 / §11.3）
 * ------------------------------------------------------------------
 * 纪律（由 scripts/lint-sources.mjs 的 no-network-outside-downloader / https-only-url 强制）：
 * - 只有本文件可引用 @kit.NetworkKit / @ohos.net.* / @ohos.request / fetch；
 * - 只向注册表登记的 https:// 源发 GET / Range；不发设备标识、不上传任何数据；
 * - 启动时不自动联网：仅用户点击下载 / 重试 / 继续时调用 start()。
 *
 * 结构：
 *   ModelDownloader —— 纯编排（只依赖 DownloadTransport / ModelFileIoPort / ModelInstaller 端口，Node 可测）：
 *       前置校验 → 源顺序回退 → Range 续传 → 字节数核对 → SHA-256 校验 → 安装 → 清理 .part；
 *   HttpDownloadTransport —— 生产传输实现（@kit.NetworkKit http.requestInStream）；
 *   ChunkSink —— 把同步 onChunk 回调转成有序异步追加，避免整包驻留内存。
 */
import { BusinessError } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { ModelEntry, ModelVariant } from '../core/AiBackendModels';
import {
  DownloadProgress,
  DownloadState,
  DL_ERR_BUSY,
  DL_ERR_CANCELLED,
  DL_ERR_NETWORK,
  DL_ERR_PAUSED,
  DL_ERR_SOURCE_FAILED,
  DL_ERR_URL_UNSAFE,
  expectedFinalSize,
  isSafeHttpsUrl,
  ProgressThrottle,
  RANGE_APPEND,
  RANGE_FAIL,
  RANGE_RESTART,
  rangeAction,
  resumeOffset,
  spaceEnough
} from '../core/AiDownloadPolicy';
import {
  checkVariantApplicable,
  findVariantById,
  InstallError
} from '../core/ModelPackage';
import { isSafeArtifactId } from '../core/SafePath';
import {
  DownloadChunk,
  DownloadTransport,
  ModelFileIoPort,
  ModelRegistryPort
} from '../core/SummaryModelPort';
import { ModelInstallContext, ModelInstaller } from './AiModelInstaller';
import { isVariantDownloadable } from './AiModelRegistry';

export class DownloadContext {
  modelsDir: string = '';
  soc: string = '';
  engineVersion: string = '';
  isEmulator: boolean = false;
  now: () => number = () => 0;
}

export class DownloadResult {
  ok: boolean = false;
  artifactId: string = '';
  error: string = '';
}

/** 一次进行中任务的暂停 / 取消标记 */
class ActiveDownload {
  paused: boolean = false;
  cancelled: boolean = false;
}

/** 把同步 onChunk 转成有序异步追加；失败在 flush 时抛出 */
class ChunkSink {
  private io: ModelFileIoPort;
  private path: string;
  private queue: Uint8Array[] = [];
  private flushing: Promise<void> | null = null;
  private failure: Error | null = null;

  constructor(io: ModelFileIoPort, path: string) {
    this.io = io;
    this.path = path;
  }

  push(chunk: Uint8Array): void {
    if (this.failure !== null) {
      return;
    }
    this.queue.push(chunk);
    if (this.flushing === null) {
      this.flushing = this.drain();
    }
  }

  private async drain(): Promise<void> {
    while (this.queue.length > 0) {
      const c: Uint8Array = this.queue.shift() as Uint8Array;
      try {
        await this.io.append(this.path, c);
      } catch (err) {
        this.failure = err instanceof Error ? err : new Error('IO_FAILED');
        this.queue = [];
        break;
      }
    }
    this.flushing = null;
  }

  /** 等待队列全部落盘；若期间写盘失败则抛出 */
  async flush(): Promise<void> {
    while (true) {
      const f: Promise<void> | null = this.flushing;
      if (f !== null) {
        await f;
        continue;
      }
      if (this.queue.length > 0) {
        this.flushing = this.drain();
        continue;
      }
      break;
    }
    if (this.failure !== null) {
      throw this.failure;
    }
  }
}

/**
 * 下载编排器。start() 幂等：已有 .part 自动从断点续传；同一 artifactId 同时只允许一个任务。
 * 监听者经 onProgress 注册（仅回调进度快照，不暴露 URL）。
 */
export class ModelDownloader {
  private registry: ModelRegistryPort;
  private io: ModelFileIoPort;
  private transport: DownloadTransport;
  private installer: ModelInstaller;
  private ctx: DownloadContext;
  private active: Map<string, ActiveDownload> = new Map<string, ActiveDownload>();
  /** 已进入 start 流程（含尚未加入 active 的前置检查阶段）的变体，防并发重复启动 */
  private pending: Set<string> = new Set<string>();
  private progress: Map<string, DownloadProgress> = new Map<string, DownloadProgress>();
  private listener: ((p: DownloadProgress) => void) | null = null;

  constructor(registry: ModelRegistryPort, io: ModelFileIoPort, transport: DownloadTransport,
    installer: ModelInstaller, ctx: DownloadContext) {
    this.registry = registry;
    this.io = io;
    this.transport = transport;
    this.installer = installer;
    this.ctx = ctx;
  }

  onProgress(cb: (p: DownloadProgress) => void): void {
    this.listener = cb;
  }

  getProgress(artifactId: string): DownloadProgress {
    const p: DownloadProgress | undefined = this.progress.get(artifactId);
    if (p === undefined) {
      return new DownloadProgress();
    }
    return copyProgress(p);
  }

  getAllProgress(): DownloadProgress[] {
    const out: DownloadProgress[] = [];
    this.progress.forEach((p: DownloadProgress) => {
      out.push(copyProgress(p));
    });
    return out;
  }

  isActive(artifactId: string): boolean {
    return this.active.has(artifactId);
  }

  /** 开始（或从 .part 续传）下载并安装某个变体 */
  async start(artifactId: string): Promise<DownloadResult> {
    const res: DownloadResult = new DownloadResult();
    res.artifactId = artifactId;
    if (!isSafeArtifactId(artifactId)) {
      res.error = InstallError.NOT_REGISTERED;
      return res;
    }
    if (this.active.has(artifactId) || this.pending.has(artifactId)) {
      res.error = DL_ERR_BUSY;
      return res;
    }
    // 同步占位（在任何 await 之前），保证同一变体并发调用只有第一个进入
    this.pending.add(artifactId);
    try {
      return await this.startInner(artifactId, res);
    } finally {
      this.pending.delete(artifactId);
    }
  }

  private async startInner(artifactId: string, res: DownloadResult): Promise<DownloadResult> {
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
    if (!isVariantDownloadable(variant) || variant.sha256.length !== 64) {
      res.error = InstallError.NOT_VERIFIED;
      return res;
    }
    const applicable: string = checkVariantApplicable(variant, this.ctx.soc, this.ctx.engineVersion,
      this.ctx.isEmulator);
    if (applicable.length > 0) {
      res.error = applicable;
      return res;
    }
    if (await this.installer.isInstalled(artifactId, this.ctx.modelsDir)) {
      this.emit(artifactId, DownloadState.DONE, variant.bytes, variant.bytes, 0, 0, '');
      res.error = InstallError.ALREADY_INSTALLED;
      return res;
    }
    const partDir: string = this.installer.partDirOf(this.ctx.modelsDir);
    const partPath: string = this.installer.partPathOf(artifactId, this.ctx.modelsDir);
    let partBytes: number = 0;
    try {
      await this.io.mkdir(this.ctx.modelsDir);
      await this.io.mkdir(partDir);
      partBytes = await this.io.stat(partPath);
      if (partBytes < 0) {
        partBytes = 0;
      }
    } catch (err) {
      void err;
      this.emit(artifactId, DownloadState.FAILED, 0, variant.bytes, 0, 0, InstallError.IO_FAILED);
      res.error = InstallError.IO_FAILED;
      return res;
    }
    // 已有 .part：达到或超过登记大小按损坏处理（删掉从头下），否则作为续传起点
    let startOffset: number = resumeOffset(partBytes, variant.bytes);
    if (startOffset === 0 && partBytes > 0) {
      await this.removeQuietly(partPath);
      partBytes = 0;
    }
    try {
      const free: number = await this.io.freeBytes(this.ctx.modelsDir);
      if (!spaceEnough(free, variant.bytes - partBytes)) {
        this.emit(artifactId, DownloadState.FAILED, partBytes, variant.bytes, 0, 0,
          InstallError.SPACE_INSUFFICIENT);
        res.error = InstallError.SPACE_INSUFFICIENT;
        return res;
      }
    } catch (err) {
      void err;
      // 空间无法获取时放行（由写入失败兜底）
    }
    if (variant.sources.length === 0) {
      this.emit(artifactId, DownloadState.FAILED, partBytes, variant.bytes, 0, 0, InstallError.NOT_VERIFIED);
      res.error = InstallError.NOT_VERIFIED;
      return res;
    }

    const token: ActiveDownload = new ActiveDownload();
    this.active.set(artifactId, token);
    this.emit(artifactId, DownloadState.DOWNLOADING, partBytes, variant.bytes, 0, 0, '');
    let lastError: string = DL_ERR_SOURCE_FAILED;
    try {
      for (let si = 0; si < variant.sources.length; si++) {
        if (token.paused || token.cancelled) {
          break;
        }
        const url: string = variant.sources[si];
        if (!isSafeHttpsUrl(url)) {
          lastError = DL_ERR_URL_UNSAFE;
          continue;
        }
        const attempt: number = si + 1;
        // 单源最多两轮：服务端忽略 Range（200）/ 416 时从头重下一次
        for (let round = 0; round < 2; round++) {
          if (token.paused || token.cancelled) {
            break;
          }
          let curSize: number = await this.io.stat(partPath);
          if (curSize < 0) {
            curSize = 0;
          }
          const offset: number = resumeOffset(curSize, variant.bytes);
          if (offset === 0 && curSize > 0) {
            await this.removeQuietly(partPath);
          }
          this.emit(artifactId, DownloadState.DOWNLOADING, offset, variant.bytes, attempt, 0, '');
          const sink: ChunkSink = new ChunkSink(this.io, partPath);
          const throttle: ProgressThrottle = new ProgressThrottle();
          const attemptStart: number = this.ctx.now();
          let received: number = 0;
          let resp: DownloadChunk | null = null;
          let netFailed: boolean = false;
          try {
            resp = await this.transport.fetchRange(url, offset, (chunk: Uint8Array) => {
              if (token.paused || token.cancelled) {
                return;
              }
              sink.push(chunk);
              received += chunk.length;
              const nowMs: number = this.ctx.now();
              if (throttle.shouldEmit(nowMs)) {
                const elapsed: number = nowMs - attemptStart;
                const speed: number = elapsed > 0 ? Math.floor(received * 1000 / elapsed) : 0;
                this.emit(artifactId, DownloadState.DOWNLOADING, offset + received, variant.bytes,
                  attempt, speed, '');
              }
            }, () => token.paused || token.cancelled);
          } catch (err) {
            void err;
            netFailed = true;
            lastError = DL_ERR_SOURCE_FAILED;
          }
          // 等已入队的块落盘（失败时保留已写入的 .part 供下次续传）
          try {
            await sink.flush();
          } catch (err2) {
            void err2;
            lastError = InstallError.IO_FAILED;
            break;
          }
          if (token.paused || token.cancelled) {
            break;
          }
          if (netFailed || resp === null) {
            break;
          }
          const action: string = rangeAction(resp.status, offset);
          if (action === RANGE_RESTART) {
            await this.removeQuietly(partPath);
            continue;
          }
          if (action !== RANGE_APPEND) {
            lastError = DL_ERR_SOURCE_FAILED;
            break;
          }
          let finalSize: number = await this.io.stat(partPath);
          if (finalSize < 0) {
            finalSize = 0;
          }
          const expected: number = expectedFinalSize(variant.bytes, resp.totalBytes, offset, received);
          if (expected > 0 && finalSize !== expected) {
            if (finalSize > expected) {
              await this.removeQuietly(partPath);
            }
            lastError = finalSize > expected ? InstallError.SIZE_MISMATCH : DL_ERR_SOURCE_FAILED;
            break;
          }
          // 整包 SHA-256 校验
          this.emit(artifactId, DownloadState.VERIFYING, finalSize, expected, attempt, 0, '');
          let hash: string = '';
          try {
            hash = (await this.io.sha256File(partPath)).toLowerCase();
          } catch (err) {
            void err;
            lastError = InstallError.IO_FAILED;
            break;
          }
          if (hash !== variant.sha256.toLowerCase()) {
            await this.removeQuietly(partPath);
            lastError = InstallError.SHA_MISMATCH;
            break;
          }
          // 安装（校验通过前不会出现在 models/ 正常目录下）
          this.emit(artifactId, DownloadState.INSTALLING, finalSize, expected, attempt, 0, '');
          const ictx: ModelInstallContext = new ModelInstallContext();
          ictx.modelsDir = this.ctx.modelsDir;
          ictx.soc = this.ctx.soc;
          ictx.engineVersion = this.ctx.engineVersion;
          ictx.isEmulator = this.ctx.isEmulator;
          ictx.nowMs = this.ctx.now();
          ictx.force = false;
          const ires = await this.installer.install(partPath, artifactId, ictx);
          if (ires.ok) {
            await this.removeQuietly(partPath);
            this.emit(artifactId, DownloadState.DONE, finalSize, expected, attempt, 0, '');
            res.ok = true;
            res.error = '';
            return res;
          }
          // 安装失败属于包内容问题（换源无意义）：清掉 .part 直接失败
          await this.removeQuietly(partPath);
          this.emit(artifactId, DownloadState.FAILED, 0, variant.bytes, attempt, 0, ires.error);
          res.error = ires.error;
          return res;
        }
      }
      if (token.cancelled) {
        await this.removeQuietly(partPath);
        this.emit(artifactId, DownloadState.CANCELLED, 0, variant.bytes, 0, 0, DL_ERR_CANCELLED);
        res.error = DL_ERR_CANCELLED;
        return res;
      }
      if (token.paused) {
        const kept: number = await this.sizeOfQuietly(partPath);
        this.emit(artifactId, DownloadState.PAUSED, kept, variant.bytes, 0, 0, DL_ERR_PAUSED);
        res.error = DL_ERR_PAUSED;
        return res;
      }
      const kept: number = await this.sizeOfQuietly(partPath);
      this.emit(artifactId, DownloadState.FAILED, kept, variant.bytes, 0, 0, lastError);
      res.error = lastError;
      return res;
    } catch (err) {
      void err;
      const kept: number = await this.sizeOfQuietly(partPath);
      this.emit(artifactId, DownloadState.FAILED, kept, variant.bytes, 0, 0, InstallError.IO_FAILED);
      res.error = InstallError.IO_FAILED;
      return res;
    } finally {
      this.active.delete(artifactId);
    }
  }

  /** 从断点续传（等同 start：已有 .part 自动续传） */
  async resume(artifactId: string): Promise<DownloadResult> {
    return await this.start(artifactId);
  }

  /** 暂停：中止当前请求并保留 .part；返回是否命中进行中的任务 */
  pause(artifactId: string): boolean {
    const token: ActiveDownload | undefined = this.active.get(artifactId);
    if (token === undefined) {
      return false;
    }
    token.paused = true;
    return true;
  }

  /** 取消：中止当前请求并删除 .part；未在下载时清理残留 .part */
  async cancel(artifactId: string): Promise<void> {
    const token: ActiveDownload | undefined = this.active.get(artifactId);
    if (token !== undefined) {
      token.cancelled = true;
      return;
    }
    const partPath: string = this.installer.partPathOf(artifactId, this.ctx.modelsDir);
    const existed: number = await this.sizeOfQuietly(partPath);
    await this.removeQuietly(partPath);
    if (existed > 0) {
      const total: number = this.getProgress(artifactId).totalBytes;
      this.emit(artifactId, DownloadState.CANCELLED, 0, total, 0, 0, DL_ERR_CANCELLED);
    }
  }

  /** 删除已安装变体（进行中的任务需先 cancel） */
  async removeInstalled(artifactId: string): Promise<boolean> {
    if (this.active.has(artifactId)) {
      return false;
    }
    const ok: boolean = await this.installer.uninstall(artifactId, this.ctx.modelsDir);
    if (ok) {
      const total: number = this.getProgress(artifactId).totalBytes;
      this.emit(artifactId, DownloadState.IDLE, 0, total, 0, 0, '');
    }
    return ok;
  }

  private async removeQuietly(path: string): Promise<void> {
    try {
      await this.io.remove(path);
    } catch (err) {
      // 清理失败不改变主流程结果
      void err;
    }
  }

  private async sizeOfQuietly(path: string): Promise<number> {
    try {
      const s: number = await this.io.stat(path);
      return s > 0 ? s : 0;
    } catch (err) {
      void err;
      return 0;
    }
  }

  private emit(artifactId: string, state: DownloadState, downloaded: number, total: number,
    attempt: number, speed: number, error: string): void {
    const p: DownloadProgress = new DownloadProgress();
    p.artifactId = artifactId;
    p.state = state;
    p.downloadedBytes = downloaded > 0 ? downloaded : 0;
    p.totalBytes = total > 0 ? total : 0;
    p.attempt = attempt;
    p.speedBps = speed;
    p.error = error;
    this.progress.set(artifactId, p);
    if (this.listener !== null) {
      try {
        this.listener(copyProgress(p));
      } catch (err) {
        // 监听者异常不影响下载流程
        void err;
      }
    }
  }
}

function copyProgress(p: DownloadProgress): DownloadProgress {
  const out: DownloadProgress = new DownloadProgress();
  out.artifactId = p.artifactId;
  out.state = p.state;
  out.downloadedBytes = p.downloadedBytes;
  out.totalBytes = p.totalBytes;
  out.attempt = p.attempt;
  out.speedBps = p.speedBps;
  out.error = p.error;
  return out;
}

/**
 * 生产传输：@kit.NetworkKit http 流式 GET（Range 续传）。
 * 仅在用户主动下载时由 ModelDownloader.start 调用；不发任何自定义标识头。
 */
export class HttpDownloadTransport implements DownloadTransport {
  fetchRange(url: string, offset: number, onChunk: (chunk: Uint8Array) => void,
    shouldCancel: () => boolean): Promise<DownloadChunk> {
    return new Promise<DownloadChunk>((resolve: (value: DownloadChunk) => void,
      reject: (reason: Error) => void) => {
      const out: DownloadChunk = new DownloadChunk();
      const req: http.HttpRequest = http.createHttp();
      let settled: boolean = false;
      let callbackDone: boolean = false;
      let endFired: boolean = false;
      let received: number = 0;
      let contentTotal: number = 0;
      const finish = (err: Error | null): void => {
        if (settled) {
          return;
        }
        settled = true;
        try {
          req.off('dataReceive');
          req.off('headersReceive');
          req.off('dataEnd');
        } catch (e) {
          // 请求已销毁时取消订阅可能抛错，忽略
          void e;
        }
        try {
          req.destroy();
        } catch (e) {
          // 重复销毁忽略
          void e;
        }
        if (err === null) {
          resolve(out);
        } else {
          reject(err);
        }
      };
      const tryComplete = (): void => {
        if (!settled && callbackDone && endFired) {
          out.totalBytes = contentTotal > 0 ? contentTotal :
            (out.status === 200 ? received : offset + received);
          finish(null);
        }
      };
      req.on('headersReceive', (headers: Object) => {
        const rec: Record<string, string> = headers as Record<string, string>;
        const rangeVal: string | undefined = rec['content-range'] !== undefined ? rec['content-range'] :
          rec['Content-Range'];
        if (rangeVal !== undefined && rangeVal.length > 0) {
          const slash: number = rangeVal.lastIndexOf('/');
          if (slash >= 0) {
            const total: number = parseInt(rangeVal.substring(slash + 1), 10);
            if (!Number.isNaN(total) && total > 0) {
              contentTotal = total;
            }
          }
        }
        const lenVal: string | undefined = rec['content-length'] !== undefined ? rec['content-length'] :
          rec['Content-Length'];
        if (lenVal !== undefined && lenVal.length > 0 && contentTotal === 0) {
          const n: number = parseInt(lenVal, 10);
          if (!Number.isNaN(n) && n > 0) {
            contentTotal = n + offset;
          }
        }
      });
      req.on('dataReceive', (data: ArrayBuffer) => {
        if (settled) {
          return;
        }
        if (shouldCancel()) {
          finish(new Error(DL_ERR_CANCELLED));
          return;
        }
        const chunk: Uint8Array = new Uint8Array(data);
        received += chunk.length;
        onChunk(chunk);
      });
      req.on('dataEnd', () => {
        endFired = true;
        tryComplete();
      });
      const headers: Record<string, string> = {};
      if (offset > 0) {
        headers['Range'] = 'bytes=' + offset + '-';
      }
      const options: http.HttpRequestOptions = {
        method: http.RequestMethod.GET,
        header: headers,
        expectDataType: http.HttpDataType.ARRAY_BUFFER,
        connectTimeout: 15000,
        readTimeout: 120000,
        usingCache: false
      };
      req.requestInStream(url, options, (err: BusinessError, status: number) => {
        callbackDone = true;
        if (err !== null && err !== undefined && err) {
          finish(new Error(DL_ERR_NETWORK));
          return;
        }
        out.status = status;
        if (status < 200 || status >= 300) {
          finish(new Error('HTTP_' + status));
          return;
        }
        tryComplete();
      });
    });
  }
}
