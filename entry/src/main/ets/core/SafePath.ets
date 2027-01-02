/**
 * 安全路径判定（纯逻辑，Node 可测）
 * ------------------------------------------------------------------
 * 所有由外部输入（清单 / 注册表 / 压缩包条目 / 调用参数）得到的相对路径，
 * 拼接到固定根目录之前必须经本模块校验：拒绝绝对路径、上跳段、反斜杠、
 * 盘符 / 冒号、控制字符与超长片段，防止路径穿越（设计方案 §8）。
 */

export const SAFE_PATH_MAX_LEN: number = 160;
export const SAFE_PATH_MAX_SEGMENTS: number = 8;
export const SAFE_SEGMENT_MAX_LEN: number = 100;

/** 是否为安全的相对路径（a/b/c 形式，不含空段、`.`、`..`、反斜杠、冒号、控制字符） */
export function isSafeRelPath(rel: string): boolean {
  if (rel.length === 0 || rel.length > SAFE_PATH_MAX_LEN) {
    return false;
  }
  if (rel.startsWith('/') || rel.endsWith('/')) {
    return false;
  }
  if (rel.indexOf('\\') >= 0 || rel.indexOf(':') >= 0) {
    return false;
  }
  for (let i = 0; i < rel.length; i++) {
    const c: number = rel.charCodeAt(i);
    if (c < 0x20 || c === 0x7f) {
      return false;
    }
  }
  const segs: string[] = rel.split('/');
  if (segs.length > SAFE_PATH_MAX_SEGMENTS) {
    return false;
  }
  for (let i = 0; i < segs.length; i++) {
    const seg: string = segs[i];
    if (seg.length === 0 || seg.length > SAFE_SEGMENT_MAX_LEN) {
      return false;
    }
    if (seg === '.' || seg === '..') {
      return false;
    }
    if (seg.endsWith(' ') || seg.endsWith('.')) {
      // 尾部空格 / 点在不同文件系统上解释不一致，统一拒绝
      return false;
    }
  }
  return true;
}

/** 把安全相对路径拼到根目录下；非法路径返回 null */
export function joinUnderRoot(root: string, rel: string): string | null {
  if (!isSafeRelPath(rel)) {
    return null;
  }
  let base: string = root;
  while (base.length > 1 && base.endsWith('/')) {
    base = base.substring(0, base.length - 1);
  }
  if (base.length === 0) {
    return null;
  }
  return base === '/' ? '/' + rel : base + '/' + rel;
}

/** 变体 artifactId（modelKey@variant:sha8）是否安全可用作目录名 */
export function isSafeArtifactId(id: string): boolean {
  if (id.length === 0 || id.length > 120) {
    return false;
  }
  if (id === '.' || id === '..' || id.startsWith('.') || id.endsWith('.')) {
    return false;
  }
  for (let i = 0; i < id.length; i++) {
    const c: number = id.charCodeAt(i);
    const isLetter: boolean = (c >= 48 && c <= 57) || (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
    const isPunct: boolean = c === 45 || c === 46 || c === 64 || c === 95 || c === 58; // - . @ _ :
    if (!isLetter && !isPunct) {
      return false;
    }
  }
  return id.indexOf('..') < 0;
}

/** 去掉路径末尾多余斜杠（保留根 '/'） */
export function trimDirSuffix(dir: string): string {
  let out: string = dir;
  while (out.length > 1 && out.endsWith('/')) {
    out = out.substring(0, out.length - 1);
  }
  return out;
}

/** 取路径最后一段（文件名） */
export function baseNameOf(path: string): string {
  const p: string = trimDirSuffix(path);
  const idx: number = p.lastIndexOf('/');
  return idx >= 0 ? p.substring(idx + 1) : p;
}

/** 取父目录；根目录或无斜杠时返回空串 */
export function parentDirOf(path: string): string {
  const p: string = trimDirSuffix(path);
  const idx: number = p.lastIndexOf('/');
  if (idx <= 0) {
    return idx === 0 ? '/' : '';
  }
  return p.substring(0, idx);
}
