/**
 * 端口接口（设计方案 §10.3 / §11）
 * ------------------------------------------------------------------
 * core 只声明接口与轻量数据对象；生产实现放在 services/（真实 Kit / 原生），
 * Node 单测注入内存实现（内存 StoreIoPort、FakeSummaryBackend、FakeNpuProbePort）。
 */
import { ArtifactMeta, BackendId, ModelEntry, NpuFrameworkInfo, NpuSelfTestInfo, NpuSystemInfo } from './AiBackendModels';

/** 存储 IO 端口：AI 索引目录内的全部文件操作（路径均为相对 AI 根目录的逻辑路径） */
export interface StoreIoPort {
  read(path: string): Promise<Uint8Array | null>;

  write(path: string, data: Uint8Array): Promise<void>;

  append(path: string, data: Uint8Array): Promise<void>;

  rename(from: string, to: string): Promise<void>;

  remove(path: string): Promise<void>;

  list(dir: string): Promise<string[]>;

  /** 字节数；不存在返回 -1 */
  stat(path: string): Promise<number>;
}

export class GenerateOptions {
  maxTokens: number = 220;
  temperature: number = 0;
  topP: number = 1;
  timeoutMs: number = 30000;
  stopAt: string[] = [];
}

export class GeneratedText {
  text: string = '';
  tokensIn: number = 0;
  tokensOut: number = 0;
  latencyMs: number = 0;
}

/** 单个推理后端（NPU 或 CPU） */
export interface SummaryBackend {
  id(): BackendId;

  /** L1 框架探测（引擎是否可加载、版本、ABI） */
  probeFramework(): Promise<NpuFrameworkInfo>;

  /** L2 自检：加载指定变体并生成固定短提示 */
  selfTest(artifactDir: string, meta: ArtifactMeta): Promise<NpuSelfTestInfo>;

  load(artifactDir: string, meta: ArtifactMeta): Promise<void>;

  unload(): void;

  isLoaded(): boolean;

  generate(prompt: string, opts: GenerateOptions, shouldCancel: () => boolean): Promise<GeneratedText>;
}

/** 上层使用的模型端口：已绑定某个后端与变体 */
export interface SummaryModelPort {
  backend(): BackendId;

  info(): ArtifactMeta;

  load(): Promise<void>;

  unload(): void;

  isLoaded(): boolean;

  generate(prompt: string, opts: GenerateOptions, shouldCancel: () => boolean): Promise<GeneratedText>;
}

/** 原生 / 系统探测端口（L0 系统能力由实现方注入，便于单测） */
export interface NpuProbePort {
  systemInfo(): Promise<NpuSystemInfo>;
}

/** 待生成文件内容读取端口（只读前 maxBytes 字节并做文本解码） */
export class TextReadResult {
  ok: boolean = false;
  text: string = '';
  bytes: number = 0;
  error: string = '';
}

export interface ContentSourcePort {
  readText(path: string, maxBytes: number): Promise<TextReadResult>;
}

/** 模型下载传输端口（唯一联网实现见 services/AiModelDownloader.ets；单测注入假传输） */
export class DownloadChunk {
  data: Uint8Array = new Uint8Array(0);
  totalBytes: number = 0;
  status: number = 0;
}

export interface DownloadTransport {
  /**
   * Range 续传：offset 为已下载字节数；返回状态码 200/206 或 416 等。
   * shouldCancel 为 true 时应尽快中止请求并返回（由调用方按暂停 / 取消处理），
   * 不应在取消后继续回调 onChunk。
   */
  fetchRange(url: string, offset: number, onChunk: (chunk: Uint8Array) => void,
    shouldCancel: () => boolean): Promise<DownloadChunk>;
}

/** 解包端口（.clmpkg 为 zip 容器；生产由 @kit.BasicServicesKit zlib 实现，单测用内存实现） */
export interface ArchivePort {
  extract(zipPath: string, destDir: string): Promise<void>;
}

/**
 * 下载 / 导入共用的模型校验依赖：文件读写与解包（生产由 services 实现，单测可用内存实现）
 * - sha256File：按块读取计算文件 SHA-256（64 位小写十六进制），大文件不整读进内存；
 * - copyFile：大文件复制（不整读进内存）；
 * - stat：文件返回字节数，目录返回 0，不存在返回 -1；
 * - remove：文件或目录（递归）都可删除，不存在不报错；
 * - freeBytes：目录所在分区可用空间（字节）；目录不存在时按最近存在上级判断，无法获取返回 -1。
 */
export interface ModelFileIoPort {
  read(path: string): Promise<Uint8Array | null>;

  write(path: string, data: Uint8Array): Promise<void>;

  append(path: string, data: Uint8Array): Promise<void>;

  rename(from: string, to: string): Promise<void>;

  remove(path: string): Promise<void>;

  mkdir(path: string): Promise<void>;

  list(dir: string): Promise<string[]>;

  stat(path: string): Promise<number>;

  /** 可用磁盘空间（字节）；无法获取时返回 -1 */
  freeBytes(dir: string): Promise<number>;

  sha256File(path: string): Promise<string>;

  copyFile(from: string, to: string): Promise<void>;
}

/** 模型仓库只读视图（Registry） */
export interface ModelRegistryPort {
  entries(): ModelEntry[];

  findVariant(artifactId: string): ModelEntry | null;

  findVariantByKey(modelKey: string, variant: ModalVariantKey): ModelEntry | null;
}

/** 变体键（用于按 modelKey + 变体类型 + SoC 查找） */
export class ModalVariantKey {
  variant: BackendId = BackendId.CPU;
  soc: string = '';
}
