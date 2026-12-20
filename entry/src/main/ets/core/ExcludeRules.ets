import { dirOfPath, nameOfPath, normalizeDirPath } from './FileClassifier';

/** 默认排除的目录名：版本库元数据、依赖缓存与系统回收站 */
export const DEFAULT_EXCLUDES: string[] = [
  '.git',
  '.svn',
  '.hg',
  'node_modules',
  '__pycache__',
  '$RECYCLE.BIN',
  'System Volume Information',
  '.Trash',
  '.Trashes'
];

/**
 * 规范化一条排除规则：
 * - 绝对路径（以 / 开头）：按目录前缀排除；
 * - 含 / 的相对路径（如 project/build）：按路径尾部片段排除；
 * - 不含 / 的名称（如 node_modules）：任意层级同名目录排除（忽略大小写）。
 */
export function normalizeExcludeRule(input: string): string {
  let rule: string = input.trim().replace(/\\/g, '/');
  while (rule.length > 1 && rule.endsWith('/')) {
    rule = rule.substring(0, rule.length - 1);
  }
  if (rule === '/') {
    return '';
  }
  return rule;
}

export class ExcludeMatcher {
  private nameRules: string[] = [];
  private absRules: string[] = [];
  private relRules: string[] = [];

  constructor(rules: string[]) {
    for (let i = 0; i < rules.length; i++) {
      const rule: string = normalizeExcludeRule(rules[i]);
      if (rule.length === 0) {
        continue;
      }
      if (rule.startsWith('/')) {
        this.absRules.push(rule);
      } else if (rule.includes('/')) {
        this.relRules.push(rule.toLowerCase());
      } else {
        this.nameRules.push(rule.toLowerCase());
      }
    }
  }

  /** 判断某个目录本身是否被排除 */
  isDirExcluded(dirPath: string, dirName: string): boolean {
    const cleanPath: string = normalizeDirPath(dirPath);
    const lowerPath: string = cleanPath.toLowerCase();
    const lowerName: string = dirName.toLowerCase();

    for (let i = 0; i < this.nameRules.length; i++) {
      if (lowerName === this.nameRules[i]) {
        return true;
      }
    }
    for (let i = 0; i < this.absRules.length; i++) {
      const rule: string = this.absRules[i];
      if (cleanPath === rule || cleanPath.startsWith(rule + '/')) {
        return true;
      }
    }
    for (let i = 0; i < this.relRules.length; i++) {
      const rule: string = this.relRules[i];
      if (lowerPath === rule || lowerPath.endsWith('/' + rule) || lowerPath.includes('/' + rule + '/')) {
        return true;
      }
    }
    return false;
  }

  /** 判断一条索引记录是否位于被排除目录之下（目录自身或任意祖先命中规则） */
  isRecordExcluded(recordPath: string, fileName: string, isDir: boolean): boolean {
    const cleanPath: string = normalizeDirPath(recordPath);
    if (isDir && this.isDirExcluded(cleanPath, fileName)) {
      return true;
    }
    // 自底向上检查每一级祖先目录：名称规则、绝对路径前缀、相对路径片段都在 isDirExcluded 中统一处理
    let cursor: string = dirOfPath(cleanPath);
    while (cursor.length > 0) {
      if (this.isDirExcluded(cursor, nameOfPath(cursor))) {
        return true;
      }
      const up: string = dirOfPath(cursor);
      if (up === cursor) {
        break;
      }
      cursor = up;
    }
    return false;
  }

  hasRules(): boolean {
    return this.nameRules.length + this.absRules.length + this.relRules.length > 0;
  }
}
