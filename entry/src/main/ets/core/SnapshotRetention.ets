/**
 * 索引快照留存清理（纯逻辑，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * 顶层损坏 / 版本不符的索引缓存会被改名为 `flashfind-index.json.corrupt-<时间戳>` 留存，
 * 其中包含全部文件名与路径。每次损坏都会新留一份，长期占用磁盘并扩大敏感元数据留存面，
 * 因此启动加载结束后只保留最新 keep 份（默认 1），其余按修改时间从旧到新删除。
 */

/** 隔离文件前缀：只清理这一前缀开头的文件，绝不触碰快照本体、临时文件或重命名日志 */
export const QUARANTINE_PREFIX: string = 'flashfind-index.json.corrupt-';

export class QuarantineFile {
  name: string = '';
  mtimeMs: number = 0;

  constructor(name: string = '', mtimeMs: number = 0) {
    this.name = name;
    this.mtimeMs = mtimeMs;
  }
}

/** 文件名是否为损坏隔离文件（前缀之后必须还有时间戳内容） */
export function isQuarantineName(name: string): boolean {
  return name.length > QUARANTINE_PREFIX.length && name.startsWith(QUARANTINE_PREFIX);
}

/**
 * 返回应删除的隔离文件名列表（从旧到新）：
 * - 只考虑 isQuarantineName 为真的项，其他文件名即使更旧也不会出现在结果中；
 * - 保留最新的 keep 份（keep <= 0 时按 1 处理，最新一份永不被删）；
 * - 修改时间非法（NaN）按 0（最旧）处理；时间相同按名称升序兜底，保证结果确定。
 * 不修改入参数组。
 */
export function pickQuarantineToDelete(files: QuarantineFile[], keep: number = 1): string[] {
  const items: QuarantineFile[] = [];
  for (let i = 0; i < files.length; i++) {
    if (isQuarantineName(files[i].name)) {
      items.push(new QuarantineFile(files[i].name, files[i].mtimeMs));
    }
  }
  const keepCount: number = keep > 0 ? Math.floor(keep) : 1;
  if (items.length <= keepCount) {
    return [];
  }
  items.sort((a: QuarantineFile, b: QuarantineFile): number => {
    const am: number = isFinite(a.mtimeMs) ? a.mtimeMs : 0;
    const bm: number = isFinite(b.mtimeMs) ? b.mtimeMs : 0;
    if (am !== bm) {
      return am - bm;
    }
    if (a.name === b.name) {
      return 0;
    }
    return a.name < b.name ? -1 : 1;
  });
  const dropCount: number = items.length - keepCount;
  const drop: string[] = [];
  for (let i = 0; i < dropCount; i++) {
    drop.push(items[i].name);
  }
  return drop;
}
