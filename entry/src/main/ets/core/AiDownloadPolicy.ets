/**
 * 模型下载策略（纯逻辑，Node 可测；设计方案 §2.6.2 / §11.3）
 * ------------------------------------------------------------------
 * 下载器（services/AiModelDownloader.ets，唯一联网模块）与测试共用：
 * - 进度回调节流（≤ 4 次/秒）；
 * - 断点续传偏移计算（.part 已完整 / 超过预期 → 从头重下）；
 * - HTTP 状态与 Range 语义（200/206 追加，200 带偏移 → 重下，416 → 重下）；
 * - 下载源只接受 https://（注册表之外的二次防线）；
 * - 剩余空间检查（变体大小 + 512 MB 余量；未知空间放行）；
 * - 最终字节数核对与错误码文案。
 */
import { AI_DOWNLOAD_SPACE_MARGIN_BYTES } from './AiSummaryLimits';
import { installErrorText } from './ModelPackage';

export enum DownloadState {
  IDLE = 'idle',
  DOWNLOADING = 'downloading',
  PAUSED = 'paused',
  VERIFYING = 'verifying',
  INSTALLING = 'installing',
  DONE = 'done',
  FAILED = 'failed',
  CANCELLED = 'cancelled'
}

/** 下载进度快照（传给 UI 监听者；不包含 URL 等细节） */
export class DownloadProgress {
  artifactId: string = '';
  state: DownloadState = DownloadState.IDLE;
  downloadedBytes: number = 0;
  totalBytes: number = 0;
  /** 当前尝试的源序号（1-based；0 表示未开始） */
  attempt: number = 0;
  speedBps: number = 0;
  error: string = '';
}

export const DL_ERR_URL_UNSAFE: string = 'URL_UNSAFE';
export const DL_ERR_SOURCE_FAILED: string = 'SOURCE_FAILED';
export const DL_ERR_NETWORK: string = 'NETWORK';
export const DL_ERR_CANCELLED: string = 'CANCELLED';
export const DL_ERR_PAUSED: string = 'PAUSED';
export const DL_ERR_INSTALL_FAILED: string = 'INSTALL_FAILED';
export const DL_ERR_BUSY: string = 'BUSY';

/** 进度回调节流：首条立即放行，之后同一间隔内最多一次（默认 250ms → ≤ 4 次/秒） */
export class ProgressThrottle {
  private intervalMs: number;
  private lastEmit: number = -1;

  constructor(intervalMs: number = 250) {
    this.intervalMs = intervalMs > 0 ? intervalMs : 250;
  }

  shouldEmit(nowMs: number): boolean {
    if (this.lastEmit < 0 || nowMs < this.lastEmit || nowMs - this.lastEmit >= this.intervalMs) {
      this.lastEmit = nowMs;
      return true;
    }
    return false;
  }

  reset(): void {
    this.lastEmit = -1;
  }
}

/** 断点续传偏移：已有 .part 字节数；已完整 / 超过预期 → 0（重新下载） */
export function resumeOffset(partBytes: number, expectedTotal: number): number {
  if (partBytes <= 0) {
    return 0;
  }
  if (expectedTotal > 0 && partBytes >= expectedTotal) {
    return 0;
  }
  return Math.floor(partBytes);
}

export const RANGE_APPEND: string = 'APPEND';
export const RANGE_RESTART: string = 'RESTART';
export const RANGE_FAIL: string = 'FAIL';

/**
 * 根据响应状态与本次请求的续传偏移决定如何处理已收字节：
 * - 206 Partial Content → 追加到已有 .part；
 * - 200 OK 且未带偏移 → 从头写入；带偏移 → 服务端忽略了 Range，删除 .part 重新写入；
 * - 416 Range Not Satisfiable → 带偏移时从头重下（.part 可能损坏），否则失败；
 * - 其他（4xx/5xx/0）→ 失败，换下一个源。
 */
export function rangeAction(status: number, offset: number): string {
  if (status === 206) {
    return RANGE_APPEND;
  }
  if (status === 200) {
    return offset > 0 ? RANGE_RESTART : RANGE_APPEND;
  }
  if (status === 416) {
    return offset > 0 ? RANGE_RESTART : RANGE_FAIL;
  }
  return RANGE_FAIL;
}

/** 下载完成后的预期总字节数：优先注册表登记值；否则按响应推算（0 表示未知，不校验大小） */
export function expectedFinalSize(registryBytes: number, responseTotal: number, offset: number,
  receivedInThisResponse: number): number {
  if (registryBytes > 0) {
    return registryBytes;
  }
  if (responseTotal > 0) {
    return responseTotal;
  }
  if (offset > 0) {
    return offset + receivedInThisResponse;
  }
  return receivedInThisResponse;
}

/** 剩余空间是否足够（freeBytes < 0 表示无法获取，放行）：需覆盖剩余待下载字节 + 512 MB 余量 */
export function spaceEnough(freeBytes: number, remainingBytes: number): boolean {
  if (freeBytes < 0) {
    return true;
  }
  const need: number = (remainingBytes > 0 ? remainingBytes : 0) + AI_DOWNLOAD_SPACE_MARGIN_BYTES;
  return freeBytes >= need;
}

/** 下载源 URL 二次校验：仅 https://，无空白 / 控制字符，限长，主机非空 */
export function isSafeHttpsUrl(url: string): boolean {
  if (url.length < 9 || url.length > 512) {
    return false;
  }
  if (url.indexOf('https://') !== 0) {
    return false;
  }
  const rest: string = url.substring(8);
  if (rest.length === 0 || rest.startsWith('/')) {
    return false;
  }
  for (let i = 0; i < url.length; i++) {
    const c: number = url.charCodeAt(i);
    if (c <= 0x20 || c === 0x7f) {
      return false;
    }
  }
  const slash: number = rest.indexOf('/');
  const host: string = slash >= 0 ? rest.substring(0, slash) : rest;
  return host.length > 0 && host.indexOf('@') < 0;
}

/** 下载 / 安装统一错误文案 */
export function downloadErrorText(code: string): string {
  if (code === DL_ERR_URL_UNSAFE) {
    return '下载源地址不安全，已拒绝';
  }
  if (code === DL_ERR_SOURCE_FAILED) {
    return '所有下载源均失败，请检查网络后重试';
  }
  if (code === DL_ERR_NETWORK) {
    return '网络不可用';
  }
  if (code === DL_ERR_CANCELLED) {
    return '已取消下载';
  }
  if (code === DL_ERR_PAUSED) {
    return '已暂停，可继续下载';
  }
  if (code === DL_ERR_INSTALL_FAILED) {
    return '模型安装失败';
  }
  if (code === DL_ERR_BUSY) {
    return '已有下载任务进行中';
  }
  if (code.length === 0) {
    return '';
  }
  return installErrorText(code);
}
