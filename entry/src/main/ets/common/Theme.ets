import { FileKind } from '../core/Models';

/**
 * 闪搜视觉规范（语义色板）
 * ------------------------------------------------------------------
 * 所有 UI 颜色都指向 `resources/{base,dark}/element/color.json` 中的同名资源：
 *   - base  ：浅色模式（桌面工具风，蓝色强调 + 琥珀提醒）
 *   - dark  ：深色模式（深灰蓝底 + 提亮强调色，保证对比度）
 * 系统切换深浅色 / 应用内切换外观时，资源限定词自动生效，组件无需重建。
 * 约定：组件中禁止再写颜色字面量，一律引用本文件的语义常量。
 */

/** 全透明（阴影关闭等占位场景）；颜色字面量只允许出现在本文件，其余位置一律引用语义常量 */
export const C_TRANSPARENT: string = '#00000000';

// 背景与容器
export const C_BG: Resource = $r('app.color.bg');
export const C_BG_GRAD_START: Resource = $r('app.color.bg_grad_start');
export const C_BG_GRAD_END: Resource = $r('app.color.bg_grad_end');
export const C_SURFACE: Resource = $r('app.color.surface');
export const C_SURFACE_2: Resource = $r('app.color.surface_2');
export const C_SURFACE_3: Resource = $r('app.color.surface_3');
export const C_SIDEBAR: Resource = $r('app.color.sidebar');
export const C_SIDEBAR_GRAD_START: Resource = $r('app.color.sidebar_grad_start');
export const C_SIDEBAR_GRAD_END: Resource = $r('app.color.sidebar_grad_end');
export const C_DETAIL: Resource = $r('app.color.detail');
export const C_ELEVATED: Resource = $r('app.color.elevated');
export const C_SELECTED_GRAD_START: Resource = $r('app.color.selected_grad_start');
export const C_SELECTED_GRAD_END: Resource = $r('app.color.selected_grad_end');

// 描边与分隔线
export const C_BORDER: Resource = $r('app.color.border');
export const C_BORDER_SOFT: Resource = $r('app.color.border_soft');
export const C_BORDER_INPUT: Resource = $r('app.color.border_input');

// 文本层级
export const C_TEXT: Resource = $r('app.color.text_1');
export const C_TEXT_2: Resource = $r('app.color.text_2');
export const C_TEXT_3: Resource = $r('app.color.text_3');
export const C_TEXT_4: Resource = $r('app.color.text_4');
export const C_TEXT_META: Resource = $r('app.color.text_meta');
export const C_TEXT_KBD: Resource = $r('app.color.text_kbd');

// 强调色（蓝紫渐变体系）
export const C_ACCENT: Resource = $r('app.color.accent');
export const C_ACCENT_DARK: Resource = $r('app.color.accent_dark');
export const C_ACCENT_2: Resource = $r('app.color.accent_2');
export const C_ACCENT_GRAD_START: Resource = $r('app.color.accent_grad_start');
export const C_ACCENT_GRAD_END: Resource = $r('app.color.accent_grad_end');
export const C_ACCENT_SOFT: Resource = $r('app.color.accent_soft');
export const C_ACCENT_BORDER: Resource = $r('app.color.accent_border');
export const C_ACCENT_SUB: Resource = $r('app.color.accent_sub');
export const C_ACCENT_FOCUS_BORDER: Resource = $r('app.color.accent_focus_border');
export const C_ACCENT_DISABLED: Resource = $r('app.color.accent_disabled');
export const C_ACCENT_DASHED_BORDER: Resource = $r('app.color.accent_dashed_border');
export const C_ON_ACCENT: Resource = $r('app.color.on_accent');

// 语义状态色
export const C_AMBER: Resource = $r('app.color.amber');
export const C_AMBER_STRONG: Resource = $r('app.color.amber_strong');
export const C_AMBER_BG: Resource = $r('app.color.amber_bg');
export const C_AMBER_BORDER: Resource = $r('app.color.amber_border');
export const C_RED: Resource = $r('app.color.red');
export const C_RED_BG: Resource = $r('app.color.red_bg');
export const C_RED_BORDER: Resource = $r('app.color.red_border');
export const C_GREEN: Resource = $r('app.color.green');
export const C_GREEN_BG: Resource = $r('app.color.green_bg');
export const C_INFO_BG: Resource = $r('app.color.info_bg');
export const C_INFO_BORDER: Resource = $r('app.color.info_border');

// 交互与填充
export const C_HOVER: Resource = $r('app.color.hover');
export const C_HOVER_SOFT: Resource = $r('app.color.hover_soft');
export const C_FILL_1: Resource = $r('app.color.fill_1');
export const C_FILL_2: Resource = $r('app.color.fill_2');
export const C_FILL_3: Resource = $r('app.color.fill_3');
export const C_TRACK: Resource = $r('app.color.track');
export const C_CHIP_BG: Resource = $r('app.color.fill_2');
export const C_ICON_MUTED: Resource = $r('app.color.icon_muted');
export const C_ARROW_MUTED: Resource = $r('app.color.arrow_muted');

// 遮罩与阴影
export const C_OVERLAY: Resource = $r('app.color.overlay');
export const C_SHADOW_DRAWER: Resource = $r('app.color.shadow_drawer');
export const C_SHADOW_ACCENT: Resource = $r('app.color.shadow_accent');
export const C_SHADOW_KNOB: Resource = $r('app.color.shadow_knob');
export const C_SHADOW_FOCUS: Resource = $r('app.color.shadow_focus');
export const C_SHADOW_BOX: Resource = $r('app.color.shadow_box');
export const C_SHADOW_CARD: Resource = $r('app.color.shadow_card');
export const C_SHADOW_FLOAT: Resource = $r('app.color.shadow_float');

/** 文件类型徽标背景色（随深浅色模式自动切换） */
export function kindBadgeBg(kind: FileKind): Resource {
  switch (kind) {
    case FileKind.FOLDER:
      return $r('app.color.kind_folder_bg');
    case FileKind.DOCUMENT:
      return $r('app.color.kind_document_bg');
    case FileKind.IMAGE:
      return $r('app.color.kind_image_bg');
    case FileKind.VIDEO:
      return $r('app.color.kind_video_bg');
    case FileKind.AUDIO:
      return $r('app.color.kind_audio_bg');
    case FileKind.ARCHIVE:
      return $r('app.color.kind_archive_bg');
    case FileKind.CODE:
      return $r('app.color.kind_code_bg');
    case FileKind.APP:
      return $r('app.color.kind_app_bg');
    default:
      return $r('app.color.kind_other_bg');
  }
}

/** 文件类型徽标前景色（随深浅色模式自动切换） */
export function kindBadgeFg(kind: FileKind): Resource {
  switch (kind) {
    case FileKind.FOLDER:
      return $r('app.color.kind_folder_fg');
    case FileKind.DOCUMENT:
      return $r('app.color.kind_document_fg');
    case FileKind.IMAGE:
      return $r('app.color.kind_image_fg');
    case FileKind.VIDEO:
      return $r('app.color.kind_video_fg');
    case FileKind.AUDIO:
      return $r('app.color.kind_audio_fg');
    case FileKind.ARCHIVE:
      return $r('app.color.kind_archive_fg');
    case FileKind.CODE:
      return $r('app.color.kind_code_fg');
    case FileKind.APP:
      return $r('app.color.kind_app_fg');
    default:
      return $r('app.color.kind_other_fg');
  }
}

export const FONT_NUM: string = 'HarmonyOS Sans';
export const SEARCH_INPUT_ID: string = 'flashfind_global_search_input';
export const RENAME_INPUT_ID: string = 'flashfind_rename_input';
