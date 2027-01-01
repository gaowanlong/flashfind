/**
 * 诊断信息生成（纯逻辑，ArkTS / Node 单测共用，P1-8）
 * ------------------------------------------------------------------
 * 设置抽屉「复制诊断信息」使用：汇总版本、生成时间、索引统计、索引位置状态、
 * 最近保存状态与最近若干条异常，生成可直接粘贴到反馈中的纯文本。
 * 只读取传入快照，不访问系统能力、不修改入参；不含完整文件路径（只显示根目录名称与异常文案）。
 */
import { IndexIssue, IndexRoot, IndexStats, RootStatus } from './Models';
import { formatFullTime, formatNumber } from './Formatters';
import { issueCodeLabel } from './FileErrors';
import { findRootName } from './Notices';
import { APP_NAME } from '../common/AppInfo';

/** 诊断信息中最多列出的异常条数（取最新的若干条） */
export const DIAGNOSTICS_MAX_ISSUES: number = 5;
/** 单条消息 / 详情的最大长度（超出截断并追加省略号） */
export const DIAGNOSTICS_MAX_TEXT: number = 120;

export class DiagnosticsInput {
  /** 应用版本号（不含前缀 v）；为空时显示「未知」 */
  version: string = '';
  nowMs: number = 0;
  stats: IndexStats = new IndexStats();
  roots: IndexRoot[] = [];
  issues: IndexIssue[] = [];
  saveOk: boolean = true;
  saveMessage: string = '';
}

/** 压缩连续空白为单个空格并截断到 max 字符（截断时末位为省略号）；空串返回空串 */
function clip(text: string, max: number): string {
  const oneLine: string = text.replace(/\s+/g, ' ').trim();
  if (oneLine.length <= max) {
    return oneLine;
  }
  return oneLine.slice(0, max - 1) + '…';
}

function describeRoots(roots: IndexRoot[]): string {
  let ready: number = 0;
  let needsAuth: number = 0;
  let unavailable: number = 0;
  let other: number = 0;
  for (let i = 0; i < roots.length; i++) {
    const status: RootStatus = roots[i].status;
    if (status === RootStatus.READY) {
      ready++;
    } else if (status === RootStatus.NEEDS_AUTH) {
      needsAuth++;
    } else if (status === RootStatus.UNAVAILABLE) {
      unavailable++;
    } else {
      other++;
    }
  }
  return '索引位置：' + roots.length.toString() + ' 个（已就绪 ' + ready.toString() + ' · 需授权 ' +
    needsAuth.toString() + ' · 不可访问 ' + unavailable.toString() + ' · 其他 ' + other.toString() + '）';
}

function issueLine(issue: IndexIssue, roots: IndexRoot[]): string {
  const rootName: string = issue.rootId.length > 0 ? findRootName(roots, issue.rootId) : '';
  let where: string = '全局';
  if (rootName.length > 0) {
    where = '「' + rootName + '」';
  } else if (issue.rootId.length > 0) {
    where = '已移除的位置';
  }
  let line: string = '- [' + issueCodeLabel(issue.code) + '] ' + formatFullTime(issue.time) + ' ' + where + '：' +
    clip(issue.message, DIAGNOSTICS_MAX_TEXT);
  const detail: string = clip(issue.detail, DIAGNOSTICS_MAX_TEXT);
  if (detail.length > 0) {
    line += '（' + detail + '）';
  }
  return line;
}

/** 生成诊断信息文本（多行，\n 分隔）；同样输入结果完全确定 */
export function buildDiagnostics(input: DiagnosticsInput): string {
  const lines: string[] = [];
  const version: string = input.version.trim();
  lines.push(APP_NAME + ' 诊断信息');
  lines.push('版本：v' + (version.length > 0 ? version : '未知'));
  lines.push('生成时间：' + formatFullTime(input.nowMs));
  lines.push('索引条目：' + formatNumber(input.stats.total) + '（文件 ' + formatNumber(input.stats.files) +
    ' · 文件夹 ' + formatNumber(input.stats.folders) + ' · 三元组键 ' + formatNumber(input.stats.trigrams) + '）');
  lines.push(describeRoots(input.roots));
  const saveMessage: string = clip(input.saveMessage, DIAGNOSTICS_MAX_TEXT);
  lines.push('最近保存：' + (input.saveOk ? '正常' :
    ('失败' + (saveMessage.length > 0 ? '（' + saveMessage + '）' : ''))));
  const total: number = input.issues.length;
  const shown: number = total > DIAGNOSTICS_MAX_ISSUES ? DIAGNOSTICS_MAX_ISSUES : total;
  lines.push('最近异常：共 ' + total.toString() + ' 条' + (total > shown ? '（列出最新 ' + shown.toString() + ' 条）' : ''));
  for (let k = 0; k < shown; k++) {
    lines.push(issueLine(input.issues[total - 1 - k], input.roots));
  }
  return lines.join('\n');
}
