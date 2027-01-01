/**
 * 文件系统错误码映射与提示文案（纯逻辑，可在 Node 里单元测试）
 * ------------------------------------------------------------------
 * 鸿蒙 fileIo / 权限校验的错误码在扫描器、索引服务、文件操作与界面之间
 * 曾各自判定、各自拼文案；本模块收拢为唯一来源：
 *   - 错误码常量与权限类判定（201 / 13900012 / 13900001）；
 *   - 错误对象 → IssueCode（扫描异常分类）与错误详情提取；
 *   - 重命名失败文案、扫描目录异常文案、文件操作失败文案；
 *   - 异常分类的展示标签与严重级别（警告 / 错误）。
 * 所有函数均为纯函数：不修改入参、不访问系统 API、不抛异常。
 */

import { IssueCode } from './Models';
import { MAX_NAME_UTF8_BYTES } from './RenameRules';

// ------------------------------------------------------------------
// 错误码常量
// ------------------------------------------------------------------

/** 权限校验失败（系统权限弹窗拒绝 / 未授权） */
export const ERR_PERMISSION_CHECK: number = 201;
/** 权限被拒绝（Permission denied） */
export const ERR_PERMISSION_DENIED: number = 13900012;
/** 操作不被允许（Operation not permitted） */
export const ERR_NOT_PERMITTED: number = 13900001;
/** 文件或目录不存在 */
export const ERR_NOT_FOUND: number = 13900002;
/** 目标已存在（同目录重名） */
export const ERR_ALREADY_EXISTS: number = 13900015;
/** 只读文件系统 */
export const ERR_READ_ONLY_FS: number = 13900027;
/** 名称过长 */
export const ERR_NAME_TOO_LONG: number = 13900030;

/** 统一的「无权限」错误码集合：扫描、重命名、文件访问都按这一组判定 */
export const PERMISSION_DENIED_CODES: number[] = [
  ERR_PERMISSION_CHECK,
  ERR_PERMISSION_DENIED,
  ERR_NOT_PERMITTED
];

// ------------------------------------------------------------------
// 错误对象取值
// ------------------------------------------------------------------

interface ErrorLike {
  code?: number;
  message?: string;
}

/** 安全读取错误对象的 code；缺失、非数值或非有限数返回 -1 */
export function errorCodeOf(error: Object): number {
  if (error === undefined || error === null) {
    return -1;
  }
  const err: ErrorLike = error as ErrorLike;
  const code: number | undefined = err.code;
  if (code === undefined || code === null || typeof code !== 'number' || !isFinite(code)) {
    return -1;
  }
  return code;
}

/** 安全读取错误对象的 message；缺失或非字符串返回 '' */
export function errorMessageOf(error: Object): string {
  if (error === undefined || error === null) {
    return '';
  }
  const err: ErrorLike = error as ErrorLike;
  const message: string | undefined = err.message;
  if (message === undefined || message === null || typeof message !== 'string') {
    return '';
  }
  return message;
}

// ------------------------------------------------------------------
// 错误码判定
// ------------------------------------------------------------------

/** 是否为权限类错误码（201 / 13900012 / 13900001） */
export function isPermissionDeniedCode(code: number): boolean {
  for (let i = 0; i < PERMISSION_DENIED_CODES.length; i++) {
    if (code === PERMISSION_DENIED_CODES[i]) {
      return true;
    }
  }
  return false;
}

/** 错误对象是否为权限类错误 */
export function isPermissionDeniedError(error: Object): boolean {
  return isPermissionDeniedCode(errorCodeOf(error));
}

/** 是否为「不存在」错误码（13900002） */
export function isNotFoundCode(code: number): boolean {
  return code === ERR_NOT_FOUND;
}

/** 错误对象是否为「不存在」错误 */
export function isNotFoundError(error: Object): boolean {
  return isNotFoundCode(errorCodeOf(error));
}

// ------------------------------------------------------------------
// 错误码 → IssueCode
// ------------------------------------------------------------------

/** 错误码 → 扫描异常分类 */
export function issueCodeFromNumber(code: number): IssueCode {
  if (isPermissionDeniedCode(code)) {
    return IssueCode.PERMISSION_DENIED;
  }
  if (isNotFoundCode(code)) {
    return IssueCode.NOT_FOUND;
  }
  return IssueCode.IO_ERROR;
}

/** 错误对象 → 扫描异常分类 */
export function issueCodeForError(error: Object): IssueCode {
  return issueCodeFromNumber(errorCodeOf(error));
}

// ------------------------------------------------------------------
// 扫描异常文案
// ------------------------------------------------------------------

/** 目录读取失败（非根目录）时登记的异常文案 */
export function scanIssueMessage(code: IssueCode): string {
  if (code === IssueCode.PERMISSION_DENIED) {
    return '没有访问权限，已跳过该目录';
  }
  if (code === IssueCode.NOT_FOUND) {
    return '目录不存在或已被移动';
  }
  return '读取失败，已跳过该目录';
}

/** 根目录不可访问（fatal）时的提示文案 */
export function scanFatalMessage(rootName: string, code: IssueCode): string {
  if (code === IssueCode.PERMISSION_DENIED) {
    return '无法访问「' + rootName + '」：没有读取权限，请重新授权';
  }
  if (code === IssueCode.NOT_FOUND) {
    return '索引位置「' + rootName + '」不存在或已被移动';
  }
  return '无法读取「' + rootName + '」，请检查目录是否可访问';
}

// ------------------------------------------------------------------
// 重命名 / 文件操作文案
// ------------------------------------------------------------------

/** 重命名被系统授权拒绝时的统一提示 */
export function renamePermissionMessage(): string {
  return '没有重命名权限：请在「索引设置」中对所在文件夹点「重新授权」后再试';
}

/** 重命名目标已存在时的提示 */
export function renameExistsMessage(newName: string): string {
  return '同一目录下已存在名为「' + newName + '」的项目';
}

/** 重命名时原文件已不存在 */
export function renameNotFoundMessage(): string {
  return '原文件或文件夹已不存在，请按 F5 刷新索引后重试';
}

/** 重命名名称过长（与 validateNewName 的规则共用同一字节上限） */
export function renameNameTooLongMessage(): string {
  return '名称过长（最多 ' + MAX_NAME_UTF8_BYTES.toString() + ' 字节）';
}

/** 重命名遇到只读文件系统 */
export function renameReadOnlyMessage(): string {
  return '所在位置是只读文件系统，无法重命名';
}

/** 文件已不在磁盘上（复制文件等操作前的存在性检查失败） */
export function fileMissingMessage(): string {
  return '文件已不存在，请按 F5 更新索引后重试';
}

/**
 * 重命名失败（非「授权拒绝后走复制回退」路径）时的用户提示。
 * 授权类错误统一提示重新授权；同目录重名 / 不存在 / 名称过长 / 只读文件系统给出针对性说明；
 * 其余错误附带系统 message 以便排查。
 */
export function messageForRenameError(error: Object, newName: string): string {
  const code: number = errorCodeOf(error);
  if (isPermissionDeniedCode(code)) {
    return renamePermissionMessage();
  }
  if (code === ERR_NOT_FOUND) {
    return renameNotFoundMessage();
  }
  if (code === ERR_ALREADY_EXISTS) {
    return renameExistsMessage(newName);
  }
  if (code === ERR_NAME_TOO_LONG) {
    return renameNameTooLongMessage();
  }
  if (code === ERR_READ_ONLY_FS) {
    return renameReadOnlyMessage();
  }
  const detail: string = errorMessageOf(error);
  return '重命名失败' + (detail.length > 0 ? '：' + detail : '');
}

/**
 * 重命名回退路径中文件系统调用的通用错误描述：
 * 权限类错误统一提示重新授权，其余以「fallback：系统 message」呈现。
 */
export function describeRenameFsError(error: Object, fallback: string): string {
  if (isPermissionDeniedError(error)) {
    return renamePermissionMessage();
  }
  const detail: string = errorMessageOf(error);
  return detail.length > 0 ? fallback + '：' + detail : fallback;
}

// ------------------------------------------------------------------
// 异常列表展示
// ------------------------------------------------------------------

/** 异常分类的展示标签（设置面板异常列表使用） */
export function issueCodeLabel(code: IssueCode): string {
  if (code === IssueCode.PERMISSION_DENIED) {
    return '权限';
  }
  if (code === IssueCode.NOT_FOUND) {
    return '路径不存在';
  }
  if (code === IssueCode.PERSIST_FAILED) {
    return '授权未持久化';
  }
  if (code === IssueCode.CACHE_CORRUPTED) {
    return '缓存损坏';
  }
  if (code === IssueCode.CACHE_REPAIRED) {
    return '缓存已修复';
  }
  if (code === IssueCode.RENAME_RECOVERED) {
    return '重命名已恢复';
  }
  if (code === IssueCode.SCAN_LIMIT) {
    return '扫描受限';
  }
  return '读写异常';
}

/** 异常分类是否为「警告」级别（缓存自愈 / 重命名恢复 / 扫描受限等非致命提示） */
export function isIssueWarningCode(code: IssueCode): boolean {
  return code === IssueCode.CACHE_CORRUPTED || code === IssueCode.CACHE_REPAIRED ||
    code === IssueCode.RENAME_RECOVERED || code === IssueCode.SCAN_LIMIT;
}
