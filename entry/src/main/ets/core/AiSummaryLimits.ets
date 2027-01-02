/**
 * AI 摘要：集中阈值与版本常量（对应设计方案 §4.1 / §5.6 / §9）
 * ------------------------------------------------------------------
 * 所有可调旋钮（批次、超时、容量、compaction 触发、摘要裁剪长度）集中在此，
 * 目标机基准（V3）标定后只改这一处；core/ 保持纯常量，不依赖任何系统 Kit。
 */

// ---- 版本（进入指纹 / manifest，变更即触发 stale 或迁移） ----
export const AI_SUMMARY_FORMAT_VERSION: number = 1;
export const AI_PROMPT_VERSION: number = 3;
export const AI_POLICY_VERSION: number = 1;
export const AI_EXTRACTOR_VERSION: number = 2;
export const AI_ENGINE_ID: string = 'cann-local-lm';
export const AI_ENGINE_VERSION: string = '1.2.0';

// ---- 索引容量与存储 ----
export const AI_BUCKET_COUNT: number = 256;
export const AI_MAX_DOCS: number = 50000;
export const AI_MAX_DOCS_HARD: number = 200000;
export const AI_STORAGE_QUOTA_BYTES: number = 512 * 1024 * 1024;
/** 设计阈值：N 达到该值起倒排落盘。v1 实现统一落盘倒排桶（见 README 说明），常量保留供后续切换 */
export const AI_POSTINGS_PERSIST_MIN: number = 10000;
export const AI_COMPACT_WAL_BYTES: number = 4 * 1024 * 1024;
export const AI_COMPACT_OPS: number = 500;
export const AI_COMPACT_IDLE_MS: number = 30000;
export const AI_LRU_BYTES: number = 16 * 1024 * 1024;
export const AI_RECORD_MAX_BYTES: number = 8 * 1024;
export const AI_WAL_RECORD_MAX_BYTES: number = 2048;

// ---- 候选文件与摘要裁剪 ----
export const AI_MAX_FILE_BYTES: number = 2 * 1024 * 1024;
export const AI_MIN_TEXT_CHARS: number = 20;
export const AI_ONE_LINE_MAX_CHARS: number = 60;
export const AI_BULLET_MAX_CHARS: number = 50;
export const AI_BULLET_MIN_COUNT: number = 1;
export const AI_BULLET_MAX_COUNT: number = 5;
export const AI_KEYWORD_MAX_COUNT: number = 8;
export const AI_KEYWORD_MAX_CHARS: number = 30;
export const AI_EVIDENCE_MAX_COUNT: number = 3;
export const AI_EVIDENCE_MAX_CHARS: number = 120;
export const AI_LANG_MAX_CHARS: number = 8;
export const AI_MODEL_OUTPUT_MAX_CHARS: number = 4000;

// ---- 分块与生成 ----
export const AI_CHUNK_TARGET_TOKENS: number = 768;
export const AI_CHUNK_MAX_COUNT: number = 3;
export const AI_CHUNK_OVERLAP_TOKENS: number = 64;
export const AI_GEN_MAX_TOKENS: number = 220;
export const AI_SELF_TEST_MAX_TOKENS: number = 8;
export const AI_GEN_TIMEOUT_NPU_MS: number = 30000;
export const AI_GEN_TIMEOUT_CPU_MS: number = 60000;
export const AI_GEN_TIMEOUT_LOW_NPU_MS: number = 15000;
export const AI_GEN_TIMEOUT_LOW_CPU_MS: number = 30000;
export const AI_MODEL_IDLE_UNLOAD_MS: number = 120000;

// ---- 调度与重试 ----
export const AI_BATCH_MAX_FILES: number = 5;
export const AI_BATCH_BUDGET_MS: number = 60000;
export const AI_FILE_INTERVAL_MS: number = 300;
export const AI_MAX_ATTEMPTS: number = 3;
export const AI_RETRY_DELAYS_MS: number[] = [60000, 300000, 1800000];
export const AI_BATTERY_MIN_PCT: number = 30;
export const AI_NPU_PROBE_TTL_MS: number = 24 * 3600 * 1000;

// ---- 检索 ----
export const AI_SEARCH_LIMIT: number = 300;
export const AI_SEARCH_MIN_TOKEN_CHARS: number = 2;
export const AI_SEARCH_ASYNC_THRESHOLD: number = 5000;
export const AI_SEARCH_FILTER_OVERFETCH: number = 3;

// ---- 下载 ----
export const AI_DOWNLOAD_SPACE_MARGIN_BYTES: number = 512 * 1024 * 1024;
export const AI_MODEL_TOTAL_QUOTA_BYTES: number = 4 * 1024 * 1024 * 1024;
