export enum NoticeTone {
  INFO = 0,
  WARN = 1,
  ERROR = 2
}

export enum NoticeAction {
  NONE = 0,
  OPEN_SETTINGS = 1
}

/** 顶部横幅提示：权限失效、缓存损坏、保存失败、扫描异常等非阻断式提醒 */
export class Notice {
  id: string;
  tone: NoticeTone;
  title: string;
  detail: string;
  action: NoticeAction;
  actionLabel: string;

  constructor(id: string, tone: NoticeTone, title: string, detail: string = '',
    action: NoticeAction = NoticeAction.NONE, actionLabel: string = '') {
    this.id = id;
    this.tone = tone;
    this.title = title;
    this.detail = detail;
    this.action = action;
    this.actionLabel = actionLabel;
  }
}
