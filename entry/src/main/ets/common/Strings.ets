/**
 * 跨组件共享文案（单一来源）
 * ------------------------------------------------------------------
 * 约定：
 * - 同一段用户可见文案在多个组件 / 模块出现时，集中定义在此处并由组件与 core/A11y 引用；
 * - 仅出现一次的长说明 / 空状态引导保持就近内联，不为凑集中度制造无意义常量；
 * - 动态拼接文案以「前缀 + 值 + 后缀」常量或纯函数形式提供，便于统一语气与术语。
 */

// 通用按钮与标题
export const STR_ADD_FOLDER: string = '添加文件夹';
export const STR_INDEX_SETTINGS: string = '索引设置';
export const STR_REFRESH_INDEX: string = '刷新索引';
export const STR_CANCEL: string = '取消';
export const STR_CLEAR_ALL: string = '全部清除';

// 索引位置操作（危险操作与授权）
export const STR_REAUTH: string = '重新授权';
export const STR_REBUILD: string = '重建索引';
export const STR_REMOVE: string = '移除';
export const STR_CONFIRM_REMOVE: string = '确认移除';

// 索引信息 / 诊断信息
export const STR_COPY_DIAGNOSTICS: string = '复制诊断信息';
export const STR_FULL_VERIFY: string = '完整校验全部位置';
export const STR_DIAGNOSTICS_COPIED: string = '已复制诊断信息，可直接粘贴到反馈中';

// 剪贴板提示
export const STR_COPY_PATH_OK: string = '已复制完整路径';
export const STR_COPY_NAME_OK: string = '已复制文件名';
export const STR_CLIPBOARD_UNAVAILABLE: string = '复制失败：剪贴板不可用';
