/**
 * 统一的可调参数（纯常量，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * 扫描、索引、检索、重命名日志的上限与批大小集中在此定义，
 * 服务层、检索层与页面统一引用，避免同一数值散落在多处各自维护。
 * 修改这里即可同时影响实现与单测中的期望值（单测应引用常量而非硬编码数字）。
 */

/** 每次检索默认最多返回的行数（total 仍为精确值） */
export const SEARCH_LIMIT: number = 300;

/** 索引服务内存中最多保留的异常记录条数（超出后丢弃最早的） */
export const MAX_STORED_ISSUES: number = 80;

/** 单次扫描最多登记的异常条数（超出的只计数，最后汇总为一条 SCAN_LIMIT） */
export const MAX_SCAN_ISSUES: number = 40;

/** 扫描允许的最大目录深度（超过的分支记录 SCAN_LIMIT 并跳过） */
export const MAX_SCAN_DEPTH: number = 40;

/** 单次扫描默认最多收录的条目数（超出后登记 SCAN_LIMIT 并停止收录） */
export const MAX_SCAN_RECORDS: number = 300000;

/** 扫描结果分批写入索引时每批的条数（每批之间让出事件循环，保持界面可响应） */
export const APPLY_BATCH_RECORDS: number = 2000;

/** 空闲时协作式重建索引结构每批的条数 */
export const COMPACT_BATCH_RECORDS: number = 4000;

/** 重命名回退日志最长保留时间：超过后若仍无法判定则放弃该条日志（不改动任何文件） */
export const RENAME_JOURNAL_MAX_AGE_MS: number = 7 * 24 * 3600 * 1000;

/** 距上次完整校验超过该时长，增量刷新会自动升级为完整校验（兜底目录 mtime 不变的原地修改） */
export const AUTO_FULL_INTERVAL_MS: number = 24 * 3600 * 1000;

/** 最近该时长内修改过的文件所在目录，增量扫描时强制重新列举（捕获目录 mtime 不变的原地改写） */
export const RECENT_DIR_WINDOW_MS: number = 7 * 24 * 3600 * 1000;
