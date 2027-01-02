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
 *   no-network-outside-downloader  网络能力（@kit.NetworkKit / @ohos.net.* / @ohos.request / fetch）只允许出现在 services/AiModelDownloader.ets
 *   https-only-url      禁止明文 http:// / ws:// URL；https:// URL 字面量只允许出现在 services/AiModelRegistry.ets
 *   permission-whitelist  module.json5 的 requestPermissions 只允许 FILE_ACCESS_PERSIST 与 INTERNET 两项（且两项必须在）
 *   native-no-network   entry/src/main/cpp 下参与编译的原生源码不得出现网络头文件 / 网络符号（socket / curl / http 等）
 *   no-ai-in-legacy-index  主索引（core/SearchIndex、IndexService、Persistence、FileSystemScanner）不得引用 AI 模块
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
  'no-network-outside-downloader': '网络能力（@kit.NetworkKit / @ohos.net.* / @ohos.request / fetch）只允许出现在 services/AiModelDownloader.ets（唯一联网模块，仅用于模型下载）',
  'https-only-url': '禁止明文 http:// / ws:// URL；https:// URL 字面量只允许出现在 services/AiModelRegistry.ets',
  'permission-whitelist': 'module.json5 的 requestPermissions 只允许 FILE_ACCESS_PERSIST 与 INTERNET 两项（且两项必须在）',
  'native-no-network': 'entry/src/main/cpp 下参与编译的原生源码不得出现网络头文件 / 网络符号（socket / curl / http 等）',
  'no-ai-in-legacy-index': '主索引（core/SearchIndex、services/IndexService、services/Persistence、services/FileSystemScanner）不得引用 AI 模块，保持文件名搜索独立可用',
  'hilog-in-log-only': '直接调用 hilog 仅允许 common/Log.ets 与 entryability/'
};

/** 唯一联网模块（白名单） */
const DOWNLOADER_REL = 'entry/src/main/ets/services/AiModelDownloader.ets';
/** 唯一允许出现 https URL 字面量的文件 */
const REGISTRY_REL = 'entry/src/main/ets/services/AiModelRegistry.ets';
/** 允许的权限清单（模块内权限只允许这两项；新增 / 删除都必须同步评审与上架说明） */
export const ALLOWED_PERMISSIONS = ['ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.INTERNET'];
/** 主索引文件：不得引用 AI 模块 */
const LEGACY_INDEX_RE = /(^|\/)(core\/SearchIndex|services\/IndexService|services\/Persistence|services\/FileSystemScanner)\.ets$/;
/** 原生网络符号扫描范围（相对仓库根）：只扫描参与编译的桥接与引擎源目录；框架自带的 test / tools 目录不参与编译也不扫描 */
const NATIVE_SCAN_ROOTS = ['entry/src/main/cpp'];
const NATIVE_SKIP_DIRS = new Set(['test', 'tests', 'bench', 'benchmark', 'examples', 'node_modules']);
const NATIVE_EXTS = new Set(['.c', '.cc', '.cpp', '.cxx', '.h', '.hh', '.hpp', '.cmake', '.mm']);
const NATIVE_PATTERNS = [
  { re: /#\s*include\s*[<"](?:sys\/socket\.h|netinet\/[^>"]*|arpa\/inet\.h|netdb\.h|curl\/curl\.h|openssl\/ssl\.h|winsock2?\.h)[>"]/, msg: '引入网络头文件' },
  { re: /\b(?:curl_easy_\w+|socket|connect|getaddrinfo|gethostbyname|sendto|recvfrom|SSL_connect)\s*\(/, msg: '调用网络符号' },
  { re: /\b(?:libcurl|CURLcode|http_client|HttpClient|httplib)\b/, msg: '出现网络库 / 客户端标识' }
];

function isDownloaderFile(rel) {
  return rel === DOWNLOADER_REL || rel.endsWith('/' + DOWNLOADER_REL) || rel === 'services/AiModelDownloader.ets' || rel.endsWith('/services/AiModelDownloader.ets');
}

function isRegistryFile(rel) {
  return rel === REGISTRY_REL || rel.endsWith('/' + REGISTRY_REL) || rel === 'services/AiModelRegistry.ets' || rel.endsWith('/services/AiModelRegistry.ets');
}

/** 校验权限名称列表：返回问题描述数组（空数组表示合规） */
export function checkPermissionNames(names) {
  const problems = [];
  const seen = new Set();
  for (const n of names) {
    if (!ALLOWED_PERMISSIONS.includes(n)) {
      problems.push(`不允许的权限 ${n}：只允许 ${ALLOWED_PERMISSIONS.join(' / ')}`);
    }
    seen.add(n);
  }
  for (const allowed of ALLOWED_PERMISSIONS) {
    if (!seen.has(allowed)) {
      problems.push(`缺少必需权限 ${allowed}：当前权限清单必须恰好包含 ${ALLOWED_PERMISSIONS.join(' / ')}`);
    }
  }
  return problems;
}

/** 从 module.json5 文本提取 requestPermissions 中的权限名称 */
export function extractPermissionNames(moduleText) {
  const idx = moduleText.indexOf('"requestPermissions"');
  if (idx < 0) return [];
  const open = moduleText.indexOf('[', idx);
  if (open < 0) return [];
  let depth = 0;
  let end = -1;
  for (let i = open; i < moduleText.length; i++) {
    const c = moduleText[i];
    if (c === '[') depth++;
    else if (c === ']') {
      depth--;
      if (depth === 0) { end = i; break; }
    }
  }
  const block = moduleText.slice(open, end < 0 ? moduleText.length : end + 1);
  const out = [];
  const re = /"name"\s*:\s*"([^"]+)"/g;
  let m;
  while ((m = re.exec(block)) !== null) out.push(m[1]);
  return out;
}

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
  // 网络能力白名单：只允许唯一联网模块 services/AiModelDownloader.ets
  if (!isDownloaderFile(rel)) {
    scanCode(/@kit\.NetworkKit|@ohos\.net\.|@ohos\.request\b|\bfetch\s*\(/, 'no-network-outside-downloader',
      '出现网络能力引用：只允许出现在 services/AiModelDownloader.ets（唯一联网模块）');
    for (const t of tokens) {
      if (t.type !== 'string' && t.type !== 'template') continue;
      const inner = t.text.slice(1, t.text.length - 1);
      if (/^@kit\.NetworkKit|^@ohos\.net\.|^@ohos\.request/.test(inner)) {
        add(t.start, 'no-network-outside-downloader', '引入网络模块 ' + inner + '：只允许出现在 services/AiModelDownloader.ets');
      }
    }
  }
  // URL 约束：明文 http:// / ws:// 一律禁止；https://<host> 字面量只允许出现在注册表
  for (const t of tokens) {
    if (t.type !== 'string' && t.type !== 'template') continue;
    const inner = t.text.slice(1, t.text.length - 1);
    const withoutHttps = inner.split('https://').join('');
    if (withoutHttps.includes('http://')) {
      add(t.start, 'https-only-url', '出现明文 http:// URL：仅允许 https://，且只登记在 services/AiModelRegistry.ets');
      continue;
    }
    if (/wss?:\/\//i.test(inner)) {
      add(t.start, 'https-only-url', '出现 WebSocket 地址（ws:// / wss://）：本项目不允许 WebSocket');
      continue;
    }
    if (/^https:\/\/[^\s'"`]+/.test(inner) && !isRegistryFile(rel)) {
      add(t.start, 'https-only-url', 'https URL 字面量只允许出现在 services/AiModelRegistry.ets');
    }
  }
  // 主索引文件不得引用 AI 模块（保持文件名搜索路径零依赖）
  if (LEGACY_INDEX_RE.test(rel)) {
    for (const t of tokens) {
      if (t.type !== 'string' && t.type !== 'template') continue;
      const inner = t.text.slice(1, t.text.length - 1);
      if (/(^|\/)Ai(Summary|Model|Backend|Prefs|Download|Import|Store|BackendResolver|BackendModels)/.test(inner) ||
        /^\.\.?\/(\.\.\/)*(core|services)\/Ai[A-Z]/.test(inner) || /^\.\.?\/(.*\/)?Ai[A-Z]\w+$/.test(inner)) {
        add(t.start, 'no-ai-in-legacy-index', '主索引文件不得引用 AI 模块 ' + inner + '：AI 摘要必须与文件名搜索解耦');
      }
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
    { name: 'no-network-outside-downloader 非白名单命中', rule: 'no-network-outside-downloader', file: 'entry/src/main/ets/pages/Index.ets', src: "import { http } from '@kit.NetworkKit'; const r = fetch('u');", expect: 2 },
    { name: 'no-network-outside-downloader 下载器放行', rule: 'no-network-outside-downloader', file: 'entry/src/main/ets/services/AiModelDownloader.ets', src: "import { http } from '@kit.NetworkKit'; function f(){ return http.createHttp(); }", expect: 0 },
    { name: 'https-only-url 明文 http 在注册表也命中', rule: 'https-only-url', file: 'entry/src/main/ets/services/AiModelRegistry.ets', src: "const u = 'http://example.com/m.bin';", expect: 1 },
    { name: 'https-only-url https URL 在注册表放行', rule: 'https-only-url', file: 'entry/src/main/ets/services/AiModelRegistry.ets', src: "const u = 'https://example.com/m.clmpkg';", expect: 0 },
    { name: 'https-only-url https URL 在非注册表命中', rule: 'https-only-url', file: 'entry/src/main/ets/services/AiModelDownloader.ets', src: "const u = 'https://example.com/m.clmpkg';", expect: 1 },
    { name: 'https-only-url 裸协议前缀不误报', rule: 'https-only-url', file: 'entry/src/main/ets/core/AiDownloadPolicy.ets', src: "function f(u: string){ return u.indexOf('https://') === 0; }", expect: 0 },
    { name: 'https-only-url ws 命中', rule: 'https-only-url', file: 'entry/src/main/ets/services/AiModelDownloader.ets', src: "const u = 'ws://example.com/x';", expect: 1 },
    { name: 'no-ai-in-legacy-index 主索引引用 AI 命中', rule: 'no-ai-in-legacy-index', file: 'entry/src/main/ets/services/IndexService.ets', src: "import { AiSummaryService } from './AiSummaryService';", expect: 1 },
    { name: 'no-ai-in-legacy-index 非主索引放行', rule: 'no-ai-in-legacy-index', file: 'entry/src/main/ets/pages/Index.ets', src: "import { AiSummaryController } from '../services/AiSummaryController';", expect: 0 }
  ];
  let failed = 0;
  for (const s of samples) {
    const got = lintText(s.file, s.src).filter((v) => v.rule === s.rule).length;
    if (got !== s.expect) {
      failed++;
      console.error(`✗ 自测失败：${s.name}（规则 ${s.rule} 期望 ${s.expect} 条，实际 ${got} 条）`);
    }
  }
  // 权限清单断言自测
  const permCases = [
    { name: '权限两项齐备放行', names: ['ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.INTERNET'], expect: 0 },
    { name: '缺少 INTERNET 报错', names: ['ohos.permission.FILE_ACCESS_PERSIST'], expect: 1 },
    { name: '多余权限报错', names: ['ohos.permission.FILE_ACCESS_PERSIST', 'ohos.permission.INTERNET', 'ohos.permission.READ_MEDIA'], expect: 1 }
  ];
  for (const c of permCases) {
    const got = checkPermissionNames(c.names).length;
    if (got !== c.expect) {
      failed++;
      console.error(`✗ 自测失败：${c.name}（期望 ${c.expect} 条问题，实际 ${got} 条）`);
    }
  }
  const extracted = extractPermissionNames('{"requestPermissions":[{"name":"ohos.permission.INTERNET"},{"name":"ohos.permission.FILE_ACCESS_PERSIST"}]}');
  if (extracted.length !== 2 || extracted[0] !== 'ohos.permission.INTERNET') {
    failed++;
    console.error('✗ 自测失败：module.json5 权限提取结果不符');
  }
  const total = samples.length + permCases.length + 1;
  if (failed > 0) {
    console.error(`静态检查自测：${total - failed}/${total} 通过`);
    process.exit(1);
  }
  console.log(`静态检查自测：${total}/${total} 通过`);
}

function walkNative(dir, out = []) {
  const entries = fs.readdirSync(dir, { withFileTypes: true }).sort((a, b) => a.name.localeCompare(b.name));
  for (const e of entries) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) {
      if (NATIVE_SKIP_DIRS.has(e.name)) continue;
      walkNative(p, out);
    } else if (e.isFile()) {
      out.push(p);
    }
  }
  return out;
}

function scanNative() {
  const violations = [];
  for (const relRoot of NATIVE_SCAN_ROOTS) {
    const root = path.join(ROOT, relRoot);
    if (!fs.existsSync(root)) continue;
    for (const f of walkNative(root)) {
      const base = path.basename(f);
      if (!NATIVE_EXTS.has(path.extname(f).toLowerCase()) && base !== 'CMakeLists.txt') continue;
      const src = fs.readFileSync(f, 'utf8');
      for (const p of NATIVE_PATTERNS) {
        const g = new RegExp(p.re.source, p.re.flags.includes('g') ? p.re.flags : p.re.flags + 'g');
        let m;
        while ((m = g.exec(src)) !== null) {
          const pos = lineColAt(src, m.index);
          violations.push({
            file: path.relative(ROOT, f).replace(/\\/g, '/'),
            line: pos.line,
            col: pos.col,
            rule: 'native-no-network',
            message: `${p.msg}（${m[0]}）：原生层不得包含网络代码`
          });
          if (m[0].length === 0) g.lastIndex++;
        }
      }
    }
  }
  return violations;
}

function main() {
  const args = process.argv.slice(2);
  if (args.includes('--list-rules')) {
    for (const [id, desc] of Object.entries(RULES)) console.log(`${id.padEnd(32)} ${desc}`);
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
    const problems = checkPermissionNames(extractPermissionNames(mod));
    const anchor = mod.indexOf('"requestPermissions"');
    const pos = lineColAt(mod, anchor < 0 ? 0 : anchor);
    for (const message of problems) {
      violations.push({
        file: 'entry/src/main/module.json5',
        line: pos.line,
        col: pos.col,
        rule: 'permission-whitelist',
        message
      });
    }
  }
  violations.push(...scanNative());
  if (violations.length > 0) {
    for (const v of violations) {
      console.error(`${v.file}:${v.line}:${v.col} [${v.rule}] ${v.message}`);
    }
    console.error(`\n静态检查失败：${files.length} 个文件中共 ${violations.length} 处违规`);
    process.exit(1);
  }
  console.log(`静态检查通过：扫描 ${files.length} 个 .ets 文件、module.json5 与原生源码，0 处违规（规则 ${Object.keys(RULES).length} 条）`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === __filename) {
  main();
}
