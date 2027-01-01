/**
 * 键盘事件路由（纯逻辑，不依赖 ArkUI / InputKit，可在 Node 中单测）。
 * ------------------------------------------------------------------
 * 页面把系统 KeyCode 归一化为 KeyToken 后连同修饰键、事件来源一起交给 routeKey，
 * 由本模块统一裁决「这次按键应该触发什么动作、是否消费事件」。
 *
 * 裁决顺序（从高优先级到低）：
 * 1. 非按下事件（抬起等）一律不处理；
 * 2. 模态守卫：重命名弹窗（最上层）只响应 Esc（关闭），其余按键留给定名输入框；
 *    设置抽屉只响应 Esc（关闭），其余按键既不动作也不允许触发主界面快捷键；
 * 3. 文本输入来源（搜索框）且搜索框内存在文本选区时，Ctrl+C / Ctrl+Shift+C 留给文本复制；
 *    没有文本选区时（典型场景：输入查询词后用方向键选中结果，焦点仍在搜索框）Ctrl+C 仍按
 *    全局快捷键复制选中的文件 / 路径，保证键盘主流程不回归；
 * 4. 主界面快捷键：Ctrl+K、F5、Esc（清空搜索 → 取消选中）、F2、上下方向键、Enter、Ctrl+C。
 *
 * 约定：返回 NONE 表示页面不消费、事件继续按默认行为/冒泡处理；返回其余任何动作
 * （含 PASS_THROUGH 与 SWALLOW）页面都应消费并阻止事件继续冒泡。
 */
export enum KeyToken {
  OTHER = 0,
  K = 1,
  C = 2,
  F2 = 3,
  F5 = 4,
  ESCAPE = 5,
  ENTER = 6,
  UP = 7,
  DOWN = 8
}

/** 按键事件来源：主容器收到（GLOBAL）还是搜索框 TextInput 收到（TEXT_INPUT） */
export enum KeySource {
  GLOBAL = 0,
  TEXT_INPUT = 1
}

export enum KeyAction {
  /** 不处理，事件继续冒泡并交给控件默认行为 */
  NONE = 0,
  /** 不动作但消费：表示该按键属于当前聚焦控件的文本编辑（如搜索框内 Ctrl+C 复制文本） */
  PASS_THROUGH = 1,
  /** 不动作但消费：模态打开期间拦截快捷键，防止穿透到主界面 */
  SWALLOW = 2,
  FOCUS_SEARCH = 3,
  /** 增量刷新 / 完整重建由页面根据 shift 决定 */
  REFRESH = 4,
  CLOSE_RENAME = 5,
  CLOSE_SETTINGS = 6,
  CLEAR_QUERY = 7,
  CLEAR_SELECTION = 8,
  RENAME_SELECTED = 9,
  SELECT_NEXT = 10,
  SELECT_PREV = 11,
  OPEN_SELECTED = 12,
  REVEAL_SELECTED = 13,
  SELECT_FIRST = 14,
  COPY_FILE = 15,
  COPY_PATH = 16
}

/** 归一化后的按键输入 */
export class KeyInput {
  token: KeyToken = KeyToken.OTHER;
  ctrl: boolean = false;
  shift: boolean = false;
  isDown: boolean = true;
  source: KeySource = KeySource.GLOBAL;

  constructor(token: KeyToken = KeyToken.OTHER, ctrl: boolean = false, shift: boolean = false,
    isDown: boolean = true, source: KeySource = KeySource.GLOBAL) {
    this.token = token;
    this.ctrl = ctrl;
    this.shift = shift;
    this.isDown = isDown;
    this.source = source;
  }
}

/** 路由所需的界面状态快照 */
export class KeyContext {
  renameOpen: boolean = false;
  settingsOpen: boolean = false;
  hasQuery: boolean = false;
  hasSelection: boolean = false;
  hasHits: boolean = false;
  /** 搜索框内当前存在非空文本选区（selectionStart !== selectionEnd） */
  hasTextSelection: boolean = false;

  constructor(renameOpen: boolean = false, settingsOpen: boolean = false, hasQuery: boolean = false,
    hasSelection: boolean = false, hasHits: boolean = false, hasTextSelection: boolean = false) {
    this.renameOpen = renameOpen;
    this.settingsOpen = settingsOpen;
    this.hasQuery = hasQuery;
    this.hasSelection = hasSelection;
    this.hasHits = hasHits;
    this.hasTextSelection = hasTextSelection;
  }
}

/** 页面是否需要消费该动作对应的事件（阻止其继续冒泡） */
export function shouldConsume(action: KeyAction): boolean {
  return action !== KeyAction.NONE;
}

/**
 * 裁决一次按键事件应触发什么动作。纯函数：不读取也不修改任何外部状态。
 */
export function routeKey(input: KeyInput, ctx: KeyContext): KeyAction {
  if (!input.isDown) {
    return KeyAction.NONE;
  }
  const token: KeyToken = input.token;
  const ctrl: boolean = input.ctrl;
  const shift: boolean = input.shift;
  const isEscape: boolean = token === KeyToken.ESCAPE && !ctrl;

  // 1. 重命名弹窗（最上层模态）：只有 Esc 关闭弹窗，其余按键全部交给输入框
  if (ctx.renameOpen) {
    if (isEscape) {
      return KeyAction.CLOSE_RENAME;
    }
    return KeyAction.PASS_THROUGH;
  }

  // 2. 设置抽屉：Esc 关闭，其余按键拦截且不动作，避免触发主界面快捷键
  if (ctx.settingsOpen) {
    if (isEscape) {
      return KeyAction.CLOSE_SETTINGS;
    }
    return KeyAction.SWALLOW;
  }

  // 3. 搜索框内选中了文本时，Ctrl+C / Ctrl+Shift+C 用于复制文本，不复制选中的文件；
  //    没有文本选区时继续走下面的全局规则（键盘主流程：方向键选结果后 Ctrl+C 复制文件）
  if (token === KeyToken.C && ctrl && input.source === KeySource.TEXT_INPUT && ctx.hasTextSelection) {
    return KeyAction.PASS_THROUGH;
  }

  // 4. 主界面快捷键
  if (ctrl && token === KeyToken.K) {
    return KeyAction.FOCUS_SEARCH;
  }

  if (token === KeyToken.F5) {
    return KeyAction.REFRESH;
  }

  if (isEscape) {
    if (ctx.hasQuery) {
      return KeyAction.CLEAR_QUERY;
    }
    if (ctx.hasSelection) {
      return KeyAction.CLEAR_SELECTION;
    }
    return KeyAction.NONE;
  }

  if (!ctrl && token === KeyToken.F2) {
    return ctx.hasSelection ? KeyAction.RENAME_SELECTED : KeyAction.NONE;
  }

  // 搜索框聚焦时上下方向键仍用于切换结果（单行输入框下方向键无文本编辑语义，且是键盘导航主路径）
  if (token === KeyToken.DOWN) {
    return ctx.hasHits ? KeyAction.SELECT_NEXT : KeyAction.NONE;
  }
  if (token === KeyToken.UP) {
    return ctx.hasHits ? KeyAction.SELECT_PREV : KeyAction.NONE;
  }

  if (token === KeyToken.ENTER) {
    if (ctrl) {
      return ctx.hasSelection ? KeyAction.REVEAL_SELECTED : KeyAction.NONE;
    }
    if (ctx.hasSelection) {
      return KeyAction.OPEN_SELECTED;
    }
    return ctx.hasHits ? KeyAction.SELECT_FIRST : KeyAction.NONE;
  }

  if (token === KeyToken.C && ctrl) {
    if (!ctx.hasSelection) {
      return KeyAction.NONE;
    }
    return shift ? KeyAction.COPY_PATH : KeyAction.COPY_FILE;
  }

  return KeyAction.NONE;
}
