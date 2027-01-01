import { FileRecord } from './Models';
import { kindLabel } from './FileClassifier';

export function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

export function formatNumber(value: number): string {
  const raw: string = Math.round(value).toString();
  let out: string = '';
  let count: number = 0;
  for (let i = raw.length - 1; i >= 0; i--) {
    if (count > 0 && count % 3 === 0) {
      out = ',' + out;
    }
    out = raw.charAt(i) + out;
    count++;
  }
  return out;
}

export function formatSize(bytes: number, isDir: boolean): string {
  if (isDir) {
    return '—';
  }
  if (bytes < 1024) {
    return Math.max(0, Math.round(bytes)).toString() + ' B';
  }
  const units: string[] = ['KB', 'MB', 'GB', 'TB'];
  let value: number = bytes / 1024;
  let unitIndex: number = 0;
  while (value >= 1024 && unitIndex < units.length - 1) {
    value = value / 1024;
    unitIndex++;
  }
  const rounded: number = value >= 100 ? Math.round(value) : Math.round(value * 10) / 10;
  return rounded.toString() + ' ' + units[unitIndex];
}

function sameDay(a: Date, b: Date): boolean {
  return a.getFullYear() === b.getFullYear() && a.getMonth() === b.getMonth() && a.getDate() === b.getDate();
}

/** 列表列：今天 / 昨天用相对日，同年省略年份，跨年显示完整日期 */
export function formatListTime(ms: number, nowMs: number): string {
  if (ms <= 0) {
    return '—';
  }
  const d: Date = new Date(ms);
  const now: Date = new Date(nowMs);
  const hm: string = pad2(d.getHours()) + ':' + pad2(d.getMinutes());
  if (sameDay(d, now)) {
    return '今天 ' + hm;
  }
  const yesterday: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate() - 1);
  if (sameDay(d, yesterday)) {
    return '昨天 ' + hm;
  }
  if (d.getFullYear() === now.getFullYear()) {
    return pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' + hm;
  }
  return d.getFullYear().toString() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' + hm;
}

export function formatFullTime(ms: number): string {
  if (ms <= 0) {
    return '—';
  }
  const d: Date = new Date(ms);
  return d.getFullYear().toString() + '-' + pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' +
    pad2(d.getHours()) + ':' + pad2(d.getMinutes()) + ':' + pad2(d.getSeconds());
}

/**
 * 扫描耗时展示：<1s 用毫秒，<60s 用秒（保留 1 位小数），≥60s 用「分 秒」，≥1h 用「小时 分」。
 * 非法值（0、负数、NaN）统一显示 "0 ms"。
 */
export function formatScanDuration(ms: number): string {
  if (!isFinite(ms) || !(ms > 0)) {
    return '0 ms';
  }
  if (ms < 1000) {
    return Math.round(ms).toString() + ' ms';
  }
  const tenths: number = Math.round(ms / 100);
  if (ms < 60000 && tenths < 600) {
    return (tenths / 10).toString() + ' s';
  }
  const totalSeconds: number = Math.round(ms / 1000);
  const minutes: number = Math.floor(totalSeconds / 60);
  const seconds: number = totalSeconds % 60;
  if (minutes >= 60) {
    const hours: number = Math.floor(minutes / 60);
    return hours.toString() + ' 小时 ' + (minutes % 60).toString() + ' 分';
  }
  return seconds === 0 ? minutes.toString() + ' 分' : minutes.toString() + ' 分 ' + seconds.toString() + ' 秒';
}

export function formatRelativeTime(ms: number, nowMs: number): string {
  if (ms <= 0) {
    return '尚未扫描';
  }
  const diff: number = Math.max(0, nowMs - ms);
  if (diff < 60 * 1000) {
    return '刚刚';
  }
  if (diff < 60 * 60 * 1000) {
    return Math.floor(diff / (60 * 1000)).toString() + ' 分钟前';
  }
  if (diff < 24 * 60 * 60 * 1000) {
    return Math.floor(diff / (60 * 60 * 1000)).toString() + ' 小时前';
  }
  if (diff < 30 * 24 * 60 * 60 * 1000) {
    return Math.floor(diff / (24 * 60 * 60 * 1000)).toString() + ' 天前';
  }
  return formatListTime(ms, nowMs);
}

/** 把 /storage/Users/currentUser 缩写成 ~，仅用于展示，不影响真实路径与操作 */
export function friendlyPath(path: string): string {
  const home: string = '/storage/Users/currentUser';
  if (path === home) {
    return '~';
  }
  if (path.startsWith(home + '/')) {
    return '~' + path.substring(home.length);
  }
  return path;
}

export function parentDisplayPath(rec: FileRecord): string {
  return friendlyPath(rec.dir);
}

export function fileTypeText(rec: FileRecord): string {
  if (rec.isDir) {
    return '文件夹';
  }
  if (rec.ext.length === 0) {
    return kindLabel(rec.kind) === '其他' ? '文件' : kindLabel(rec.kind) + ' · 无扩展名';
  }
  return rec.ext.toUpperCase() + ' · ' + kindLabel(rec.kind);
}

/** 类型徽标文字：目录返回空串（界面改用文件夹图标），文件取扩展名前 4 位 */
export function badgeText(rec: FileRecord): string {
  if (rec.isDir) {
    return '';
  }
  if (rec.ext.length === 0) {
    return 'FILE';
  }
  const upper: string = rec.ext.toUpperCase();
  return upper.length > 4 ? upper.substring(0, 4) : upper;
}
