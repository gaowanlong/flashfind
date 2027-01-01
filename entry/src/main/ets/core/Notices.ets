import { IndexIssue, IndexRoot, IssueCode, RootStatus } from './Models';
import { Notice, NoticeAction, NoticeTone } from '../common/Notice';

/**
 * 首页顶部横幅的派生输入（纯数据，便于单元测试）
 */
export class NoticeInput {
  roots: IndexRoot[] = [];
  issues: IndexIssue[] = [];
  saveOk: boolean = true;
  saveMessage: string = '';
  extraNotices: Notice[] = [];
  dismissedIds: string[] = [];
}

/** 按索引位置 id 查找展示名；找不到返回空串 */
export function findRootName(roots: IndexRoot[], rootId: string): string {
  for (let i = 0; i < roots.length; i++) {
    if (roots[i].id === rootId) {
      return roots[i].name;
    }
  }
  return '';
}

/**
 * 由索引状态推导顶部非阻断横幅列表（P1-1 从 Index 页面抽出，纯函数）
 *
 * 顺序固定：附加通知（初始化失败等）→ 保存失败 → 需要重新授权 → 授权仅本次有效
 * → 索引位置不可访问 → 全局异常（最多 2 条）→ 其它异常汇总；最后按 dismissedIds 过滤。
 * 不修改入参，不依赖任何页面状态。
 */
export function deriveNotices(input: NoticeInput): Notice[] {
  const all: Notice[] = [];
  for (let i = 0; i < input.extraNotices.length; i++) {
    all.push(input.extraNotices[i]);
  }
  if (!input.saveOk) {
    all.push(new Notice('save_fail', NoticeTone.ERROR, '索引未能写入本地缓存',
      (input.saveMessage.length > 0 ? input.saveMessage + '。' : '') +
      '当前会话仍可搜索，但重启后可能丢失本次更新，请检查可用存储空间。',
      NoticeAction.OPEN_SETTINGS, '查看设置'));
  }

  const authIds: string[] = [];
  const persistIds: string[] = [];
  const globalIssues: IndexIssue[] = [];
  let otherCount: number = 0;
  let firstOther: IndexIssue | null = null;
  for (let i = 0; i < input.issues.length; i++) {
    const issue: IndexIssue = input.issues[i];
    if (issue.code === IssueCode.PERMISSION_DENIED && issue.rootId.length > 0) {
      if (authIds.indexOf(issue.rootId) < 0) {
        authIds.push(issue.rootId);
      }
    } else if (issue.code === IssueCode.PERSIST_FAILED) {
      if (persistIds.indexOf(issue.rootId) < 0) {
        persistIds.push(issue.rootId);
      }
    } else if (issue.rootId.length === 0) {
      globalIssues.push(issue);
    } else {
      otherCount++;
      if (firstOther === null) {
        firstOther = issue;
      }
    }
  }

  if (authIds.length > 0) {
    const names: string[] = [];
    for (let i = 0; i < authIds.length; i++) {
      const name: string = findRootName(input.roots, authIds[i]);
      if (name.length > 0) {
        names.push('「' + name + '」');
      }
    }
    const single: boolean = authIds.length === 1 && names.length === 1;
    all.push(new Notice('auth_' + authIds.length.toString(), NoticeTone.WARN,
      single ? names[0] + ' 需要重新授权' : authIds.length.toString() + ' 个索引位置需要重新授权',
      '当前仍可搜索上次建立的索引；重新授权后才能继续更新索引。',
      NoticeAction.OPEN_SETTINGS, '去授权'));
  }

  if (persistIds.length > 0) {
    all.push(new Notice('persist_' + persistIds.length.toString(), NoticeTone.WARN,
      persistIds.length === 1 ? '授权仅在本次会话有效' : persistIds.length.toString() + ' 个索引位置授权仅本次有效',
      '应用重启后需要重新授权，索引缓存仍会保留，可继续搜索。',
      NoticeAction.OPEN_SETTINGS, '查看'));
  }

  const unavailableNames: string[] = [];
  let unavailableDetail: string = '';
  for (let i = 0; i < input.roots.length; i++) {
    if (input.roots[i].status === RootStatus.UNAVAILABLE) {
      unavailableNames.push('「' + input.roots[i].name + '」');
      if (unavailableDetail.length === 0) {
        unavailableDetail = input.roots[i].error;
      }
    }
  }
  if (unavailableNames.length > 0) {
    all.push(new Notice('unavail_' + unavailableNames.length.toString(), NoticeTone.ERROR,
      unavailableNames.length === 1 ? unavailableNames[0] + ' 当前不可访问' :
        unavailableNames.length.toString() + ' 个索引位置当前不可访问',
      (unavailableDetail.length > 0 ? unavailableDetail + '。' : '') + '已保留上次的索引内容，可继续搜索。',
      NoticeAction.OPEN_SETTINGS, '查看'));
  }

  for (let i = 0; i < globalIssues.length && i < 2; i++) {
    const issue: IndexIssue = globalIssues[i];
    all.push(new Notice('global_' + issue.code, NoticeTone.WARN, issue.message,
      issue.detail.length > 0 ? issue.detail : '已自动恢复，建议刷新索引。',
      NoticeAction.NONE, ''));
  }

  if (otherCount > 0 && firstOther !== null) {
    all.push(new Notice('issues_' + otherCount.toString(), NoticeTone.WARN,
      '索引更新发现 ' + otherCount.toString() + ' 条异常',
      firstOther.message,
      NoticeAction.OPEN_SETTINGS, '查看'));
  }

  const visible: Notice[] = [];
  for (let i = 0; i < all.length; i++) {
    if (input.dismissedIds.indexOf(all[i].id) < 0) {
      visible.push(all[i]);
    }
  }
  return visible;
}
