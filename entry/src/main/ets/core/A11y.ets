/**
 * 无障碍语义文案（纯逻辑，ArkTS / Node 单测共用）
 * ------------------------------------------------------------------
 * 可点击 / 可聚焦区域（搜索框、结果行、侧栏索引位置、设置里的危险操作按钮）统一经本模块
 * 生成 accessibilityText 与 accessibilityDescription：
 * - 语义完整：读屏用户仅凭这一句话即可知道「是什么、什么状态、能做什么」；
 * - 避免泄露完整路径：只包含展示名 / 友好路径（~ 缩写）、类型、大小、时间与状态；
 * - 纯函数、无副作用，便于在 Node 侧断言全部分支。
 */
import { FileRecord, IndexRoot, RootStatus } from './Models';
import { fileTypeText, formatListTime, formatNumber, formatSize, friendlyPath } from './Formatters';

/** 搜索框：说明当前匹配范围与限定位置（scopeName 为空表示全部位置） */
export function searchInputA11y(matchPath: boolean, scopeName: string): string {
  const target: string = matchPath ? '搜索文件名与路径' : '搜索文件名';
  const scope: string = scopeName.length > 0 ? '限定位置：' + scopeName : '范围：全部位置';
  return '搜索框，' + target + '，' + scope;
}

/** 搜索框操作说明 */
export function searchInputDesc(): string {
  return '输入关键词即时搜索；空格分隔多个关键词；Ctrl + K 回到搜索框；F5 刷新索引';
}

/** 结果行：名称、类型、所在目录、大小、时间与选中状态 */
export function resultRowA11y(rec: FileRecord, selected: boolean, dayAnchorMs: number): string {
  const parts: string[] = [];
  parts.push((rec.isDir ? '文件夹 ' : '文件 ') + rec.name);
  parts.push(fileTypeText(rec));
  parts.push('位于 ' + friendlyPath(rec.dir));
  if (!rec.isDir) {
    parts.push(formatSize(rec.size, false));
  }
  parts.push(formatListTime(rec.mtime, dayAnchorMs));
  if (selected) {
    parts.push('已选中');
  }
  return parts.join('，');
}

/** 结果行操作说明 */
export function resultRowDesc(selected: boolean): string {
  const hint: string = '按回车打开，F2 重命名，右键打开更多操作';
  return selected ? '当前已选中：' + hint : hint;
}

/** 侧栏「全部位置」入口 */
export function allRootsItemA11y(count: number, totalCount: number, active: boolean): string {
  const safeCount: number = count > 0 && isFinite(count) ? Math.floor(count) : 0;
  const safeTotal: number = totalCount > 0 && isFinite(totalCount) ? Math.floor(totalCount) : 0;
  return '全部位置，' + safeCount.toString() + ' 个索引位置，共 ' +
    formatNumber(safeTotal) + ' 项' + (active ? '，当前已选中' : '');
}

/** 侧栏索引位置条目：名称、状态 / 文件数、扫描中、是否当前选中 */
export function rootItemA11y(root: IndexRoot, active: boolean, scanning: boolean): string {
  let text: string = '索引位置「' + root.name + '」';
  if (root.status === RootStatus.NEEDS_AUTH) {
    text += '，需要重新授权';
  } else if (root.status === RootStatus.UNAVAILABLE) {
    text += '，不可访问';
  } else if (root.status === RootStatus.EMPTY) {
    text += '，尚未扫描';
  } else {
    text += '，' + formatNumber(root.fileCount > 0 ? root.fileCount : 0) + ' 个文件';
  }
  if (scanning) {
    text += '，正在更新索引';
  }
  if (active) {
    text += '，当前已选中';
  }
  return text;
}

/** 侧栏索引位置条目操作说明 */
export function rootItemDesc(active: boolean): string {
  return active ? '当前正在查看该位置的结果，按回车保持不变' : '按回车切换到该索引位置的搜索结果';
}

/** 侧栏「添加文件夹」按钮 */
export function addFolderA11y(): string {
  return '添加文件夹作为索引位置，打开系统文件夹选择器';
}

/** 索引位置「重新授权」按钮 */
export function rootReauthA11y(name: string): string {
  return '重新授权索引位置「' + name + '」，重新选择文件夹并授予访问权限';
}

/** 索引位置「重建索引」按钮（危险操作：丢弃目录缓存完整重扫） */
export function rootRebuildA11y(name: string): string {
  return '重建索引位置「' + name + '」：忽略目录缓存并完整重新扫描';
}

/** 索引位置「移除」按钮（危险操作第一步） */
export function rootRemoveA11y(name: string): string {
  return '移除索引位置「' + name + '」';
}

/** 索引位置「确认移除」按钮（危险操作第二步：同时删除本地索引缓存） */
export function rootRemoveConfirmA11y(name: string): string {
  return '确认移除索引位置「' + name + '」，同时删除本地索引缓存';
}

/** 索引位置「取消移除」按钮 */
export function rootRemoveCancelA11y(name: string): string {
  return '取消移除索引位置「' + name + '」';
}
