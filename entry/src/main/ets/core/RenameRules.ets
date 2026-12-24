/**
 * 重命名规则（纯逻辑，可在 Node 里单元测试）
 * ------------------------------------------------------------------
 * 只负责「新名称是否合法」的校验与 UTF-8 字节长度计算；
 * 文件系统冲突检查、权限判断与索引更新由 IndexService.renameRecord 完成。
 *
 * 约束与鸿蒙用户文件系统一致：
 *   - 名称非空、首尾无空白、不能是 . 或 ..
 *   - 不能包含路径分隔符 / 或 \（\ 在路径工具中按分隔符处理）
 *   - 不能包含控制字符（0x00–0x1F、0x7F）
 *   - UTF-8 编码后不超过 255 字节
 */

export const MAX_NAME_UTF8_BYTES: number = 255;

/** 计算字符串的 UTF-8 字节长度（不依赖 TextEncoder，ArkTS / Node 通用） */
export function utf8ByteLength(text: string): number {
  let bytes: number = 0;
  for (let i = 0; i < text.length; i++) {
    const code: number = text.charCodeAt(i);
    if (code < 0x80) {
      bytes += 1;
    } else if (code < 0x800) {
      bytes += 2;
    } else if (code >= 0xD800 && code <= 0xDBFF) {
      // 高位代理：与随后的低位代理组成 4 字节 UTF-8 码点
      bytes += 4;
      if (i + 1 < text.length) {
        const next: number = text.charCodeAt(i + 1);
        if (next >= 0xDC00 && next <= 0xDFFF) {
          i++;
        }
      }
    } else {
      bytes += 3;
    }
  }
  return bytes;
}

/**
 * 校验新名称；返回空字符串表示合法，否则返回面向用户的中文错误说明。
 * 只做与旧名称无关的静态校验，名称未变化也视为需要提示的无效输入。
 */
export function validateNewName(newName: string, oldName: string): string {
  if (newName.length === 0) {
    return '名称不能为空';
  }
  if (newName.trim().length === 0) {
    return '名称不能全为空格';
  }
  if (newName !== newName.trim()) {
    return '名称首尾不能有空格';
  }
  if (newName === oldName) {
    return '名称未变化';
  }
  if (newName === '.' || newName === '..') {
    return '名称不能为 . 或 ..';
  }
  if (newName.includes('/') || newName.includes('\\')) {
    return '名称不能包含 / 或 \\';
  }
  for (let i = 0; i < newName.length; i++) {
    const code: number = newName.charCodeAt(i);
    if (code < 0x20 || code === 0x7F) {
      return '名称不能包含控制字符';
    }
  }
  if (utf8ByteLength(newName) > MAX_NAME_UTF8_BYTES) {
    return '名称过长（最多 ' + MAX_NAME_UTF8_BYTES.toString() + ' 字节）';
  }
  return '';
}

/**
 * 重命名输入框默认选中的范围：文件选中主文件名（不选扩展名），
 * 方便直接输入新名字而保留 .pdf / .docx 等后缀；文件夹或隐藏文件全选。
 */
export function renameSelectionEnd(name: string, isDir: boolean): number {
  if (isDir) {
    return name.length;
  }
  const dot: number = name.lastIndexOf('.');
  if (dot <= 0) {
    return name.length;
  }
  return dot;
}
