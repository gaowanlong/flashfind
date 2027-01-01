import { FileKind, FileRecord } from './Models';

const DOCUMENT_EXTS: string[] = [
  'pdf', 'doc', 'docx', 'xls', 'xlsx', 'xlsm', 'ppt', 'pptx', 'csv', 'tsv', 'txt', 'md', 'markdown',
  'rtf', 'odt', 'ods', 'odp', 'epub', 'mobi', 'azw3', 'ofd', 'wps', 'et', 'dps', 'pages', 'numbers', 'key', 'tex'
];
const IMAGE_EXTS: string[] = [
  'jpg', 'jpeg', 'png', 'gif', 'webp', 'bmp', 'svg', 'heic', 'heif', 'tif', 'tiff', 'ico', 'raw',
  'cr2', 'nef', 'arw', 'dng', 'psd', 'ai', 'sketch', 'fig', 'xd'
];
const VIDEO_EXTS: string[] = [
  'mp4', 'mov', 'mkv', 'avi', 'wmv', 'flv', 'webm', 'm4v', 'mpg', 'mpeg', '3gp', 'ts', 'rmvb', 'mts', 'm2ts'
];
const AUDIO_EXTS: string[] = [
  'mp3', 'wav', 'flac', 'aac', 'm4a', 'ogg', 'wma', 'ape', 'opus', 'aiff', 'mid', 'midi'
];
const ARCHIVE_EXTS: string[] = [
  'zip', 'rar', '7z', 'tar', 'gz', 'tgz', 'bz2', 'xz', 'zst', 'iso', 'jar', 'cab'
];
const CODE_EXTS: string[] = [
  'ts', 'tsx', 'js', 'jsx', 'mjs', 'cjs', 'ets', 'json', 'json5', 'jsonc', 'html', 'htm', 'css', 'scss',
  'sass', 'less', 'py', 'java', 'kt', 'kts', 'c', 'cc', 'cpp', 'cxx', 'h', 'hpp', 'rs', 'go', 'rb', 'php',
  'swift', 'm', 'mm', 'sh', 'bash', 'zsh', 'fish', 'ps1', 'bat', 'cmd', 'sql', 'yml', 'yaml', 'xml',
  'toml', 'ini', 'conf', 'env', 'vue', 'svelte', 'dart', 'lua', 'r', 'scala', 'gradle', 'proto', 'graphql'
];
const APP_EXTS: string[] = [
  'app', 'hap', 'exe', 'msi', 'dmg', 'pkg', 'deb', 'rpm', 'apk', 'ipa', 'appimage', 'msix'
];

let registry: Map<string, FileKind> | null = null;

function buildRegistry(): Map<string, FileKind> {
  const map: Map<string, FileKind> = new Map();
  DOCUMENT_EXTS.forEach((ext: string) => map.set(ext, FileKind.DOCUMENT));
  IMAGE_EXTS.forEach((ext: string) => map.set(ext, FileKind.IMAGE));
  VIDEO_EXTS.forEach((ext: string) => map.set(ext, FileKind.VIDEO));
  AUDIO_EXTS.forEach((ext: string) => map.set(ext, FileKind.AUDIO));
  ARCHIVE_EXTS.forEach((ext: string) => map.set(ext, FileKind.ARCHIVE));
  CODE_EXTS.forEach((ext: string) => map.set(ext, FileKind.CODE));
  APP_EXTS.forEach((ext: string) => map.set(ext, FileKind.APP));
  return map;
}

/** 去掉目录末尾斜杠，根目录保持 "/" */
/**
 * 路径的日志标识：稳定哈希前 8 位（空串返回 '-'）。
 * 用于失败分支日志中标识「哪条路径」而不把完整路径 / 文件名写入系统日志。
 */
export function pathTag(path: string): string {
  if (path.length === 0) {
    return '-';
  }
  return stableHash(path).slice(0, 8);
}

export function normalizeDirPath(path: string): string {
  let p: string = path.replace(/\\/g, '/');
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  return p;
}

/** 路径中是否含相对段（`.` 或 `..`）：用于拒绝快照 / 异常数据中的遍历段 */
export function hasRelativeSegment(path: string): boolean {
  const parts: string[] = path.replace(/\\/g, '/').split('/');
  for (let i = 0; i < parts.length; i++) {
    if (parts[i] === '..' || parts[i] === '.') {
      return true;
    }
  }
  return false;
}

/**
 * 折叠路径中的 `.` 与 `..` 段（纯字符串运算，不访问文件系统）：
 * `/a/b/../c` → `/a/c`；根以上的 `..` 被丢弃（不会逃出根）；保留绝对/相对性质与原有大小写。
 * 用于把可能被篡改的索引 / 异常路径在拼接 URI 前归一化为安全路径。
 */
export function collapsePathSegments(path: string): string {
  const replaced: string = path.replace(/\\/g, '/');
  const absolute: boolean = replaced.startsWith('/');
  const parts: string[] = replaced.split('/');
  const stack: string[] = [];
  for (let i = 0; i < parts.length; i++) {
    const seg: string = parts[i];
    if (seg.length === 0 || seg === '.') {
      continue;
    }
    if (seg === '..') {
      if (stack.length > 0 && stack[stack.length - 1] !== '..') {
        stack.pop();
      } else if (!absolute) {
        stack.push('..');
      }
      continue;
    }
    stack.push(seg);
  }
  const joined: string = stack.join('/');
  if (absolute) {
    return '/' + joined;
  }
  return joined.length > 0 ? joined : '.';
}

export function dirOfPath(path: string): string {
  const normalized: string = normalizeDirPath(path);
  const idx: number = normalized.lastIndexOf('/');
  if (idx <= 0) {
    return '/';
  }
  return normalized.substring(0, idx);
}

export function nameOfPath(path: string): string {
  const normalized: string = normalizeDirPath(path);
  const idx: number = normalized.lastIndexOf('/');
  if (idx < 0) {
    return normalized;
  }
  return normalized.substring(idx + 1);
}

export function joinPath(dir: string, name: string): string {
  const base: string = normalizeDirPath(dir);
  if (base === '/') {
    return '/' + name;
  }
  return base + '/' + name;
}

/** 安全校验：防止目录枚举结果或缓存数据构造出越级路径 */
export function isSafeEntryName(name: string): boolean {
  return name.length > 0 && name !== '.' && name !== '..' && !name.includes('/') && !name.includes('\\');
}

/** 小写扩展名（不含点）；隐藏文件 ".gitignore" 与尾部带点的文件视为无扩展名 */
export function extOfName(name: string): string {
  const idx: number = name.lastIndexOf('.');
  if (idx <= 0 || idx === name.length - 1) {
    return '';
  }
  return name.substring(idx + 1).toLowerCase();
}

export function classifyName(name: string, isDir: boolean): FileKind {
  if (isDir) {
    return FileKind.FOLDER;
  }
  if (registry === null) {
    registry = buildRegistry();
  }
  const ext: string = extOfName(name);
  if (ext.length === 0) {
    return FileKind.OTHER;
  }
  const kind: FileKind | undefined = registry.get(ext);
  return kind === undefined ? FileKind.OTHER : kind;
}

export function makeFileRecord(path: string, isDir: boolean, size: number, mtime: number, rootId: string): FileRecord {
  const cleanPath: string = normalizeDirPath(path);
  const dir: string = dirOfPath(cleanPath);
  const name: string = nameOfPath(cleanPath);
  const ext: string = isDir ? '' : extOfName(name);
  const kind: FileKind = classifyName(name, isDir);
  return new FileRecord(
    cleanPath,
    dir,
    name,
    name.toLowerCase(),
    cleanPath.toLowerCase(),
    ext,
    kind,
    isDir,
    isDir ? 0 : size,
    mtime,
    rootId
  );
}

export function kindLabel(kind: FileKind): string {
  switch (kind) {
    case FileKind.FOLDER:
      return '文件夹';
    case FileKind.DOCUMENT:
      return '文档';
    case FileKind.IMAGE:
      return '图片';
    case FileKind.VIDEO:
      return '视频';
    case FileKind.AUDIO:
      return '音频';
    case FileKind.ARCHIVE:
      return '压缩包';
    case FileKind.CODE:
      return '代码';
    case FileKind.APP:
      return '应用';
    case FileKind.OTHER:
      return '其他';
    default:
      return '全部类型';
  }
}

/** 32 位 FNV-1a，用于把目录路径稳定映射为 rootId，避免重复添加同一目录 */
export function stableHash(text: string): string {
  let hash: number = 0x811c9dc5;
  for (let i = 0; i < text.length; i++) {
    hash = hash ^ text.charCodeAt(i);
    hash = Math.imul(hash, 0x01000193);
  }
  return (hash >>> 0).toString(36);
}

/** 取一个路径的友好短名（用于侧栏根目录展示） */
export function rootDisplayName(path: string): string {
  const clean: string = normalizeDirPath(path);
  const leaf: string = nameOfPath(clean);
  const lowerLeaf: string = leaf.toLowerCase();
  if (lowerLeaf === 'desktop' || leaf === '桌面') {
    return '桌面';
  }
  if (lowerLeaf === 'documents' || leaf === '文档') {
    return '文档';
  }
  if (lowerLeaf === 'downloads' || leaf === '下载') {
    return '下载';
  }
  if (lowerLeaf === 'pictures' || leaf === '图片') {
    return '图片';
  }
  if (lowerLeaf === 'music' || leaf === '音乐') {
    return '音乐';
  }
  if (lowerLeaf === 'videos' || leaf === '视频') {
    return '视频';
  }
  if (leaf.length === 0 || clean === '/') {
    return '根目录';
  }
  return leaf;
}
