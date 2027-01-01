#!/usr/bin/env node
/**
 * 源码静态检查（零依赖，Node 运行；本地与 CI 共用）
 * ------------------------------------------------------------------
 * 用法：
 *   node scripts/lint-sources.mjs              检查 entry/src/main/ets 与 module.json5
 *   node scripts/lint-sources.mjs --self-test  先运行内置规则自测（验证规则本身没写错）
 *   node scripts/lint-sources.mjs --list-rules 列出规则
 *
 * 规则（对应 README「静态检查」一节）：
 *   no-console          禁止 console.*（统一用 common/Log.ets 的 hilog 封装，失败分支需埋点）
 *   no-empty-catch      禁止空 catch 块与空 .catch() 回调块；至少记录日志 / 提示，或写入注释说明忽略原因
 *   no-any              禁止 any 类型注解 / 断言（ArkTS 严格模式基线）
 *   no-ts-ignore        禁止 @ts-ignore / @ts-nocheck / @ts-expect-error
 *   no-color-literal    禁止在 components/ 与 pages/ 中写颜色字面量（#hex / rgb() / rgba()），统一引用 common/Theme.ets
 *   no-network          禁止网络能力（@kit.NetworkKit / @ohos.net.* / fetch）且 module.json5 不得申请 INTERNET 权限
 *   hilog-in-log-only   直接调用 hilog 只允许出现在 common/Log.ets 与 entryability/（应用生命周期日志）
 */
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');
const ETS_DIR = path.join(ROOT, 'entry/src/main/ets');
const MODULE_JSON5 = path.join(ROOT, 'entry/src/main/module.json5');

export const RULES = {
  'no-console': '禁止使用 console.*，统一经 common/Log.ets 的 hilog 封装输出（且不得记录完整路径 / 文件名）',
  'no-empty-catch': '禁止空 catch 块 / 空 .catch() 回调：需记录日志、提示用户，或写注释说明忽略原因',
  'no-any': '禁止 any 类型注解 / 断言',
  'no-ts-ignore': '禁止 @ts-ignore / @ts-nocheck / @ts-expect-error',
  'no-color-literal': 'components/ 与 pages/ 中禁止颜色字面量，统一引用 common/Theme.ets 的语义常量',
  'no-network': '禁止引入网络能力，module.json5 不得申请 ohos.permission.INTERNET',
  'hilog-in-log-only': '直接调用 hilog 仅允许 common/Log.ets 与 entryability/'
};

/** 轻量词法切分：区分代码 / 字符串 / 模板字符串 / 注释，保留原始位置 */
function tokenize(src) {
  const tokens = [];
  const n = src.length;
  let i = 0;
  let codeStart = 0;
  const pushCode = (start, end) => {
    if (end > start) tokens.push({ type: 'code', text: src.slice(start, end), start });
  };
  while (i < n) {
    const ch = src[i];
    const next = i + 1 < n ? src[i + 1] : '';
    if (ch === '/' && next === '/') {
      pushCode(codeStart, i);
      let j = i + 2;
      while (j < n && src[j] !== '\n') j++;
      tokens.push({ type: 'comment', text: src.slice(i, j), start: i });
      i = j;
      codeStart = i;
    } else if (ch === '/' && next === '*') {
      pushCode(codeStart, i);
      let j = i + 2;
      while (j < n && !(src[j] === '*' && j + 1 < n && src[j + 1] === '/')) j++;
      const end = Math.min(n, j + 2);
      tokens.push({ type: 'comment', text: src.slice(i, end), start: i });
      i = end;
      codeStart = i;
    } else if (ch === '\'' || ch === '"') {
      pushCode(codeStart, i);
      let j = i + 1;
      while (j < n && src[j] !== ch) {
        if (src[j] === '\\') {
          j += 2;
        } else if (src[j] === '\n') {
          break;
        } else {
          j++;
        }
      }
      const end = Math.min(n, j + 1);
      tokens.push({ type: 'string', text: src.slice(i, end), quote: ch, start: i });
      i = end;
      codeStart = i;
    } else if (ch === '`') {
      pushCode(codeStart, i);
      let j = i + 1;
      while (j < n && src[j] !== '`') {
        if (src[j] === '\\') j += 2; else j++;
      }
      const end = Math.min(n, j + 1);
      tokens.push({ type: 'template', text: src.slice(i, end), quote: '`', start: i });
      i = end;
      codeStart = i;
    } else {
      i++;
    }
  }
  pushCode(codeStart, n);
  return tokens;
}

/** 生成与源码等长的「结构掩码」：注释 → 空格，字符串 / 模板内部 → 空格（保留引号与换行），用于括号匹配与空块判定 */
function buildMasked(src, tokens) {
  let out = '';
  const blank = (s) => s.replace(/[^\n]/g, ' ');
  for (const t of tokens) {
    if (t.type === 'code') {
      out += t.text;
    } else if (t.type === 'comment') {
      out += blank(t.text);
    } else {
      const q = t.quote;
      const inner = t.text.slice(1, t.text.length - 1);
      out += q + blank(inner) + q;
    }
  }
  return out;
}

function matchPair(masked, openIdx, openCh, closeCh) {
  let depth = 0;
  for (let i = openIdx; i < masked.length; i++) {
    const c = masked[i];
    if (c === openCh) depth++;
    else if (c === closeCh) {
      depth--;
      if (depth === 0) return i;
    }
  }
  return -1;
}

function lineColAt(src, idx) {
  let line = 1;
  let last = -1;
  for (let i = 0; i < idx && i < src.length; i++) {
    if (src.charCodeAt(i) === 10) {
      line++;
      last = i;
    }
  }
  return { line, col: idx - last };
}

function findEmptyCatchBlocks(src, masked) {
  const hits = [];
  const checkBody = (openBrace, closeBrace, idx, kind) => {
    const codeBody = masked.slice(openBrace + 1, closeBrace).replace(/;/g, '').trim();
    const rawBody = src.slice(openBrace + 1, closeBrace);
    const hasComment = rawBody.includes('//') || rawBody.includes('/*');
    if (codeBody === '' && !hasComment) hits.push({ idx, kind });
  };
  const re = /\bcatch\b/g;
  let m;
  while ((m = re.exec(masked)) !== null) {
    let k = m.index + m[0].length;
    while (k < masked.length && /\s/.test(masked[k])) k++;
    if (masked[k] === '(') {
      const closeP = matchPair(masked, k, '(', ')');
      if (closeP < 0) continue;
      k = closeP + 1;
      while (k < masked.length && /\s/.test(masked[k])) k++;
    }
    if (masked[k] !== '{') continue;
    const closeB = matchPair(masked, k, '{', '}');
    if (closeB < 0) continue;
    checkBody(k, closeB, m.index, 'catch');
  }
  const re2 = /\.catch\s*\(/g;
  while ((m = re2.exec(masked)) !== null) {
    const openP = m.index + m[0].length - 1;
    const closeP = matchPair(masked, openP, '(', ')');
    if (closeP < 0) continue;
    const inner = masked.slice(openP + 1, closeP);
    const brace = inner.indexOf('{');
    if (brace < 0) continue; // 表达式箭头函数或具名处理函数，不存在空块
    const absOpen = openP + 1 + brace;
    const absClose = matchPair(masked, absOpen, '{', '}');
    if (absClose < 0 || absClose > closeP) continue;
    checkBody(absOpen, absClose, m.index, '.catch');
  }
  return hits;
}

function isThemePath(rel) {
  return rel.endsWith('/common/Theme.ets') || rel === 'common/Theme.ets';
}

function isColorAllowedFile(rel) {
  return /(^|\/)(components|pages)\//.test(rel);
}

function isHilogAllowedFile(rel) {
  return rel.endsWith('common/Log.ets') || /(^|\/)entryability\//.test(rel);
}

/** 对单个源文件执行全部规则；返回违规列表 {file, line, col, rule, message} */
function lintText(relPath, src) {
  const rel = relPath.replace(/\\/g, '/');
  const violations = [];
  const tokens = tokenize(src);
  const masked = buildMasked(src, tokens);
  const add = (idx, rule, message) => {
    const pos = lineColAt(src, idx);
    violations.push({ file: rel, line: pos.line, col: pos.col, rule, message });
  };
  const scanCode = (re, rule, message) => {
    for (const t of tokens) {
      if (t.type !== 'code') continue;
      const g = new RegExp(re.source, re.flags.includes('g') ? re.flags : re.flags + 'g');
      let m;
      while ((m = g.exec(t.text)) !== null) {
        add(t.start + m.index, rule, message);
        if (m[0].length === 0) g.lastIndex++;
      }
    }
  };
  scanCode(/\bconsole\s*\./, 'no-console', '使用 console.*，请改用 common/Log.ets 的 logInfo / logWarn / logError');
  scanCode(/\bas\s+any\b|:\s*any\b|<any>/, 'no-any', '出现 any 类型，请给出具体类型');
  for (const t of tokens) {
    if (t.type !== 'comment') continue;
    const m = /@ts-(ignore|nocheck|expect-error)\b/.exec(t.text);
    if (m) add(t.start + m.index, 'no-ts-ignore', '出现 ' + m[0] + '，请修正类型而不是抑制检查');
  }
  for (const h of findEmptyCatchBlocks(src, masked)) {
    add(h.idx, 'no-empty-catch', (h.kind === '.catch' ? '.catch() 回调' : 'catch 块') + '为空：请记录日志、提示用户或写注释说明忽略原因');
  }
  if (isColorAllowedFile(rel) && !isThemePath(rel)) {
    for (const t of tokens) {
      if (t.type !== 'string' && t.type !== 'template') continue;
      const q = t.quote;
      const inner = t.text.slice(1, t.text.length - 1);
      if (/^#[0-9a-fA-F]{3}$|^#[0-9a-fA-F]{6}$|^#[0-9a-fA-F]{8}$/.test(inner) || /^rgba?\s*\(/i.test(inner)) {
        add(t.start, 'no-color-literal', '颜色字面量 ' + inner + '：请在 common/Theme.ets 定义语义常量');
      }
    }
  }
  scanCode(/@kit\.NetworkKit|@ohos\.net\.|@ohos\.request\b|\bfetch\s*\(/, 'no-network', '出现网络能力引用，本项目不应包含网络访问代码');
  for (const t of tokens) {
    if (t.type !== 'string' && t.type !== 'template') continue;
    const inner = t.text.slice(1, t.text.length - 1);
    if (/^@kit\.NetworkKit|^@ohos\.net\.|^@ohos\.request/.test(inner)) {
      add(t.start, 'no-network', '引入网络模块 ' + inner + '：本项目不应包含网络访问代码');
    }
  }
  if (!isHilogAllowedFile(rel)) {
    scanCode(/\bhilog\s*\./, 'hilog-in-log-only', '直接调用 hilog：请改用 common/Log.ets 的统一封装');
  }
  return violations;
}

function walkEts(dir, out = []) {
  const entries = fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) walkEts(p, out);
    else if (e.isFile() && e.name.endsWith('.ets')) out.push(p);
  }
  return out;
}

function runSelfTest() {
  const samples = [
    { name: 'no-console 命中', rule: 'no-console', file: 'a.ets', src: "function a() { console.log('x'); }", expect: 1 },
    { name: 'no-console 忽略注释与字符串', rule: 'no-console', file: 'a.ets', src: "// console.log('x')\nconst s = 'console.log(1)';", expect: 0 },
    { name: 'no-empty-catch 空块命中', rule: 'no-empty-catch', file: 'a.ets', src: 'try { a(); } catch (e) { }', expect: 1 },
    { name: 'no-empty-catch 仅分号命中', rule: 'no-empty-catch', file: 'a.ets', src: 'try { a(); } catch { ; }', expect: 1 },
    { name: 'no-empty-catch 注释说明放行', rule: 'no-empty-catch', file: 'a.ets', src: 'try { a(); } catch (e) { // 忽略\n }', expect: 0 },
    { name: 'no-empty-catch 有语句放行', rule: 'no-empty-catch', file: 'a.ets', src: 'try { a(); } catch (e) { handle(e); }', expect: 0 },
    { name: 'no-empty-catch 空 .catch 回调命中', rule: 'no-empty-catch', file: 'a.ets', src: 'p.catch(() => {});', expect: 1 },
    { name: 'no-empty-catch 带注释 .catch 放行', rule: 'no-empty-catch', file: 'a.ets', src: 'p.catch((e) => { /* 忽略 */ });', expect: 0 },
    { name: 'no-empty-catch 表达式 .catch 放行', rule: 'no-empty-catch', file: 'a.ets', src: 'p.catch((e) => log(e));', expect: 0 },
    { name: 'no-empty-catch 字符串中的大括号不干扰', rule: 'no-empty-catch', file: 'a.ets', src: 'try { a("}"); } catch (e) { log("{"); }', expect: 0 },
    { name: 'no-any 命中两种写法', rule: 'no-any', file: 'a.ets', src: 'const x: any = 1; const y = z as any;', expect: 2 },
    { name: 'no-ts-ignore 命中', rule: 'no-ts-ignore', file: 'a.ets', src: '// @ts-ignore\nfoo();', expect: 1 },
    { name: 'hilog 在页面命中', rule: 'hilog-in-log-only', file: 'entry/src/main/ets/pages/Index.ets', src: "function f(){ hilog.info(1, 'a', 'b'); }", expect: 1 },
    { name: 'hilog 在 common/Log.ets 放行', rule: 'hilog-in-log-only', file: 'entry/src/main/ets/common/Log.ets', src: "function f(){ hilog.info(1, 'a', 'b'); }", expect: 0 },
    { name: 'hilog 在 entryability 放行', rule: 'hilog-in-log-only', file: 'entry/src/main/ets/entryability/EntryAbility.ets', src: "hilog.info(1, 'a', 'b');", expect: 0 },
    { name: 'no-color-literal 组件中命中 hex 与 rgba', rule: 'no-color-literal', file: 'entry/src/main/ets/components/A.ets', src: "const c = '#ff0000'; const d = 'rgba(0,0,0,.5)';", expect: 2 },
    { name: 'no-color-literal 非组件放行', rule: 'no-color-literal', file: 'entry/src/main/ets/core/X.ets', src: "const c = '#ff0000';", expect: 0 },
    { name: 'no-color-literal Theme 自身放行', rule: 'no-color-literal', file: 'entry/src/main/ets/common/Theme.ets', src: "export const C = '#00000000';", expect: 0 },
    { name: 'no-network 命中 kit 与 fetch', rule: 'no-network', file: 'a.ets', src: "import { http } from '@kit.NetworkKit'; const r = fetch('u');", expect: 2 }
  ];
  let failed = 0;
  for (const s of samples) {
    const got = lintText(s.file, s.src).filter((v) => v.rule === s.rule).length;
    if (got !== s.expect) {
      failed++;
      console.error(`✗ 自测失败：${s.name}（规则 ${s.rule} 期望 ${s.expect} 条，实际 ${got} 条）`);
    }
  }
  if (failed > 0) {
    console.error(`静态检查自测：${samples.length - failed}/${samples.length} 通过`);
    process.exit(1);
  }
  console.log(`静态检查自测：${samples.length}/${samples.length} 通过`);
}

function main() {
  const args = process.argv.slice(2);
  if (args.includes('--list-rules')) {
    for (const [id, desc] of Object.entries(RULES)) console.log(`${id.padEnd(20)} ${desc}`);
    return;
  }
  if (args.includes('--self-test')) {
    runSelfTest();
    return;
  }
  const files = walkEts(ETS_DIR);
  const violations = [];
  for (const f of files) {
    const rel = path.relative(ROOT, f).replace(/\\/g, '/');
    violations.push(...lintText(rel, fs.readFileSync(f, 'utf8')));
  }
  if (fs.existsSync(MODULE_JSON5)) {
    const mod = fs.readFileSync(MODULE_JSON5, 'utf8');
    const m = /ohos\.permission\.INTERNET/.exec(mod);
    if (m) {
      const pos = lineColAt(mod, m.index);
      violations.push({
        file: path.relative(ROOT, MODULE_JSON5).replace(/\\/g, '/'),
        line: pos.line,
        col: pos.col,
        rule: 'no-network',
        message: 'module.json5 申请了 ohos.permission.INTERNET：本项目必须保持无网络权限'
      });
    }
  }
  if (violations.length > 0) {
    for (const v of violations) {
      console.error(`${v.file}:${v.line}:${v.col} [${v.rule}] ${v.message}`);
    }
    console.error(`\n静态检查失败：${files.length} 个文件中共 ${violations.length} 处违规`);
    process.exit(1);
  }
  console.log(`静态检查通过：扫描 ${files.length} 个 .ets 文件与 module.json5，0 处违规（规则 ${Object.keys(RULES).length} 条）`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main();
}
