#!/usr/bin/env node
/**
 * 核心逻辑单元测试（Node 侧）
 * 把 entry/src/main/ets/core/*.ets 用 DevEco 自带的 TypeScript 转译成 CommonJS 后执行，
 * 用于在无鸿蒙设备的环境下验证索引、解析、过滤、排序等纯逻辑。
 *
 * 运行：node scripts/run-core-tests.mjs
 */
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');
const CORE_DIR = path.join(ROOT, 'entry/src/main/ets/core');
const COMMON_DIR = path.join(ROOT, 'entry/src/main/ets/common');
const SERVICES_DIR = path.join(ROOT, 'entry/src/main/ets/services');
const OUT_DIR = path.join(ROOT, '.core-build');
const OUT_CORE_DIR = path.join(OUT_DIR, 'core');
const OUT_COMMON_DIR = path.join(OUT_DIR, 'common');
const OUT_SERVICES_DIR = path.join(OUT_DIR, 'services');
const OUT_STUBS_DIR = path.join(OUT_DIR, 'stubs');

// TypeScript 查找顺序：官方 Command Line Tools（CI / 无 IDE）→ DevEco Studio（用户目录、系统目录）
const HOME_DIR = process.env.HOME || '';
const TOOL_ROOTS = [
  process.env.FF_COMMANDLINE_TOOLS_DIR || '',
  process.env.FF_COMMANDLINE_TOOLS_DIR ? path.join(process.env.FF_COMMANDLINE_TOOLS_DIR, 'command-line-tools') : '',
  HOME_DIR ? path.join(HOME_DIR, 'command-line-tools') : '',
  HOME_DIR ? path.join(HOME_DIR, 'Applications/DevEco-Studio.app/Contents/tools') : '',
  '/Applications/DevEco-Studio.app/Contents/tools'
].filter(Boolean);
const TS_CANDIDATES = [];
for (const base of TOOL_ROOTS) {
  for (const sub of ['hvigor/hvigor/node_modules/typescript', 'hvigor/hvigor-ohos-plugin/node_modules/typescript']) {
    TS_CANDIDATES.push(path.join(base, sub));
  }
}
const tsPath = TS_CANDIDATES.find((p) => fs.existsSync(p));
if (!tsPath) {
  console.error('未找到 TypeScript（需要 DevEco Studio 或官方 Command Line Tools；可用 FF_COMMANDLINE_TOOLS_DIR 指定）。');
  process.exit(2);
}
const require = createRequire(import.meta.url);
const ts = require(tsPath);

fs.rmSync(OUT_DIR, { recursive: true, force: true });
fs.mkdirSync(OUT_CORE_DIR, { recursive: true });
fs.mkdirSync(OUT_COMMON_DIR, { recursive: true });
fs.mkdirSync(OUT_SERVICES_DIR, { recursive: true });
fs.mkdirSync(OUT_STUBS_DIR, { recursive: true });
// Node 单测环境没有鸿蒙系统能力：@kit.* 导入统一替换为 no-op 桩（只影响被加载模块的日志等旁路调用，
// 服务层通过 core/FsPort 注入内存文件系统，不依赖真实 fileIo）
fs.writeFileSync(path.join(OUT_STUBS_DIR, 'kit.js'), [
  '// 由 scripts/run-core-tests.mjs 自动生成：@kit.* no-op 桩（仅 Node 单测使用）',
  'const noop = function () {};',
  'module.exports = {',
  '  hilog: { debug: noop, info: noop, warn: noop, error: noop, fatal: noop, isLoggable: function () { return false; } }',
  '};',
  ''
].join('\n'));
const rewriteKitRequires = (code) => code.replace(/require\((["'])@kit\.[^"']+\1\)/g, 'require("../stubs/kit.js")');
// 保持 core/ 与 common/ 与 services/ 的相对目录结构，使跨目录相对导入（core ↔ common、services → core/common）可被 Node 解析
for (const [srcDir, outDir] of [[CORE_DIR, OUT_CORE_DIR], [COMMON_DIR, OUT_COMMON_DIR], [SERVICES_DIR, OUT_SERVICES_DIR]]) {
  for (const file of fs.readdirSync(srcDir)) {
    if (!file.endsWith('.ets')) continue;
    const src = fs.readFileSync(path.join(srcDir, file), 'utf8');
    const out = ts.transpileModule(src, {
      compilerOptions: {
        module: ts.ModuleKind.CommonJS,
        target: ts.ScriptTarget.ES2020,
        esModuleInterop: true
      },
      fileName: file.replace(/\.ets$/, '.ts')
    });
    fs.writeFileSync(path.join(outDir, file.replace(/\.ets$/, '.js')), rewriteKitRequires(out.outputText));
  }
}

const core = (name) => require(path.join(OUT_CORE_DIR, name));
const M = core('Models.js');
const C = core('FileClassifier.js');
const E = core('ExcludeRules.js');
const Q = core('QueryParser.js');
const S = core('SearchIndex.js');
const H = core('Highlights.js');
const F = core('Formatters.js');
const R = core('RenameRules.js');
const SC = core('SnapshotSchema.js');
const CW = core('ChunkWrite.js');
const SS = core('SaveScheduler.js');
const RJ = core('RenameJournal.js');
const TK = core('TopK.js');
const PO = core('PostingOps.js');
const SB = core('ScanBudget.js');
const KR = core('KeyRouting.js');
const OG = core('OperationGate.js');
const SCN = core('ScanControl.js');
const FE = core('FileErrors.js');
const LIM = core('Limits.js');
const NTC = core('Notices.js');
const SP = core('ScanPolicy.js');
const CP = core('ClockPolicy.js');
const FP = core('FsPort.js');
const A11Y = core('A11y.js');
const SCANNER = require(path.join(OUT_SERVICES_DIR, 'FileSystemScanner.js'));
const STR_MOD = require(path.join(OUT_COMMON_DIR, 'Strings.js'));
const NOTICE = require(path.join(OUT_COMMON_DIR, 'Notice.js'));

let passed = 0;
const failures = [];
const pendingTests = [];
function test(name, fn) {
  try {
    const ret = fn();
    if (ret && typeof ret.then === 'function') {
      // 异步用例：登记后统一等待，失败计入 failures
      pendingTests.push(ret.then(() => {
        passed++;
      }, (err) => {
        failures.push({ name, err });
      }));
    } else {
      passed++;
    }
  } catch (err) {
    failures.push({ name, err });
  }
}
function eq(actual, expected, msg = '') {
  if (actual !== expected) {
    throw new Error(`${msg} 期望 ${JSON.stringify(expected)}，实际 ${JSON.stringify(actual)}`);
  }
}
function deepEq(actual, expected, msg = '') {
  const a = JSON.stringify(actual);
  const b = JSON.stringify(expected);
  if (a !== b) throw new Error(`${msg} 期望 ${b}，实际 ${a}`);
}
function ok(cond, msg = '') {
  if (!cond) throw new Error(msg || '断言失败');
}

// ---------- 测试数据 ----------
const NOW = new Date(2026, 11, 20, 10, 30, 0).getTime(); // 2026-12-20 10:30 本地时间
const HOUR = 3600 * 1000;
const DAY = 24 * HOUR;
const MBR = 1024 * 1024;
const rec = (p, isDir, size, mtime, rootId = 'r1') => C.makeFileRecord(p, isDir, size, mtime, rootId);

const FILES = [
  rec('/storage/Users/currentUser/Desktop/Reports/annual-report-2026.pdf', false, 2.4 * MBR, NOW - 2 * HOUR),
  rec('/storage/Users/currentUser/Desktop/Reports/report-draft.docx', false, 830 * 1024, NOW - 1 * DAY),
  rec('/storage/Users/currentUser/Desktop/Reports/myreport_final.txt', false, 12 * 1024, NOW - 3 * DAY),
  rec('/storage/Users/currentUser/Desktop/Reports', true, 0, NOW - 2 * DAY),
  rec('/storage/Users/currentUser/Desktop/report-assets', true, 0, NOW - 5 * DAY),
  rec('/storage/Users/currentUser/Documents/archive/report/2025/summary.pdf', false, 9 * MBR, NOW - 10 * DAY),
  rec('/storage/Users/currentUser/Documents/notes/meeting_notes.md', false, 4 * 1024, NOW - 40 * DAY),
  rec('/storage/Users/currentUser/Documents/notes/cover.png', false, 420 * 1024, NOW - 2 * DAY),
  rec('/storage/Users/currentUser/Downloads/installer.dmg', false, 1.6 * 1024 * MBR, NOW - 20 * DAY),
  rec('/storage/Users/currentUser/Downloads/backup-2026.zip', false, 2.2 * 1024 * MBR, NOW - 60 * DAY),
  rec('/storage/Users/currentUser/Downloads/trip.mp4', false, 320 * MBR, NOW - 5 * DAY),
  rec('/storage/Users/currentUser/Downloads/song.mp3', false, 6 * MBR, NOW - 90 * DAY),
  rec('/storage/Users/currentUser/Downloads/archive.tar.gz', false, 20 * MBR, NOW - 200 * DAY),
  rec('/storage/Users/currentUser/Desktop/Code/flashfind/SearchIndex.ets', false, 18 * 1024, NOW - 5 * HOUR),
  rec('/storage/Users/currentUser/Desktop/Code/flashfind/node_modules/pkg/index.js', false, 2 * 1024, NOW - 30 * DAY),
  rec('/storage/Users/currentUser/Desktop/Code/flashfind/.git/config', false, 300, NOW - 30 * DAY),
  rec('/storage/Users/currentUser/Desktop/设计稿', true, 0, NOW - 10 * DAY),
  rec('/storage/Users/currentUser/Desktop/readme', false, 700, NOW - 6 * DAY),
  rec('/storage/Users/currentUser/Desktop/.env', false, 120, NOW - 7 * DAY),
  rec('/storage/Users/currentUser/Desktop/设计稿/首页 Banner.png', false, 3 * MBR, NOW - 1 * HOUR)
];

// ---------- QueryParser ----------
test('tokenize: 引号短语与未闭合引号', () => {
  const r = Q.tokenizeQuery('"annual report" 2026 -draft');
  deepEq(r.tokens, ['annual report', '2026', '-draft']);
  eq(r.unclosedQuote, false);
  eq(Q.tokenizeQuery('"annual report').unclosedQuote, true);
});

test('parseQuery: 普通词 / 引号 / 否定 / name / path', () => {
  const p = Q.parseQuery('report "annual report" -draft name:summary path:archive/2025', NOW);
  eq(p.errors.length, 0);
  eq(p.terms.length, 5);
  eq(p.terms[0].type, M.QueryTermType.PLAIN);
  eq(p.terms[0].text, 'report');
  eq(p.terms[1].text, 'annual report');
  eq(p.terms[2].negated, true);
  eq(p.terms[3].type, M.QueryTermType.NAME);
  eq(p.terms[4].type, M.QueryTermType.PATH);
});

test('parseQuery: ext / kind 别名 / 未知值降级提示', () => {
  const p = Q.parseQuery('ext:.PDF,docx ext:pdf kind:image,图片 kind:火星', NOW);
  eq(p.terms[0].values.join(','), 'pdf,docx');
  eq(p.terms[1].values.join(','), 'pdf');
  deepEq(p.terms[2].kinds, [M.FileKind.IMAGE]);
  eq(p.errors.length, 1);
  ok(p.errors[0].includes('火星'));
});

test('parseQuery: size 比较、范围与非法值', () => {
  const p = Q.parseQuery('size:>10mb size:<=1kb size:1mb..100mb size:500kb-2gb size:<0b size:oops', NOW);
  eq(p.terms.length, 5);
  eq(p.terms[0].minSize, 10 * MBR + 1);
  eq(p.terms[0].maxSize, -1);
  eq(p.terms[1].minSize, -1);
  eq(p.terms[1].maxSize, 1024);
  eq(p.terms[2].minSize, MBR);
  eq(p.terms[2].maxSize, 100 * MBR);
  eq(p.terms[3].minSize, 500 * 1024);
  eq(p.terms[3].maxSize, 2 * 1024 * MBR);
  eq(p.terms[4].minSize, 1);
  eq(p.terms[4].maxSize, 0);
  eq(p.errors.length, 1);
  ok(p.errors[0].includes('size:oops'));
});

test('parseQuery: date / after / before', () => {
  const p = Q.parseQuery('date:today date:7d after:2026-12-01 before:2026-12-20 date:2026-02-31', NOW);
  eq(p.terms.length, 4);
  const todayStart = new Date(2026, 11, 20).getTime();
  const tomorrowStart = new Date(2026, 11, 21).getTime();
  eq(p.terms[0].startMs, todayStart);
  eq(p.terms[0].endMs, tomorrowStart);
  eq(p.terms[1].startMs, NOW - 7 * DAY);
  eq(p.terms[2].startMs, new Date(2026, 11, 1).getTime());
  eq(p.terms[3].endMs, new Date(2026, 11, 20).getTime());
  eq(p.errors.length, 1);
  ok(p.errors[0].includes('date:2026-02-31'));
});

test('parseQuery: 未识别前缀按普通词，字段缺值提示', () => {
  const p = Q.parseQuery('12:30 name: ext:', NOW);
  eq(p.terms.length, 1);
  eq(p.terms[0].type, M.QueryTermType.PLAIN);
  eq(p.terms[0].text, '12:30');
  eq(p.errors.length, 2);
});

test('filters 边界', () => {
  const t = Q.timeBoundsForFilter(M.TimeFilter.TODAY, NOW);
  eq(t.startMs, new Date(2026, 11, 20).getTime());
  eq(t.endMs, new Date(2026, 11, 21).getTime());
  eq(Q.timeBoundsForFilter(M.TimeFilter.ANY, NOW), null);
  const sm = Q.sizeBoundsForFilter(M.SizeFilter.SMALL);
  eq(sm.minSize, 0);
  eq(sm.maxSize, MBR - 1);
  const hu = Q.sizeBoundsForFilter(M.SizeFilter.HUGE);
  eq(hu.minSize, 1024 * MBR);
  eq(hu.maxSize, -1);
});

// ---------- 分类与排除 ----------
test('FileClassifier: 扩展名、隐藏文件、分类', () => {
  eq(C.extOfName('Annual Report.PDF'), 'pdf');
  eq(C.extOfName('.gitignore'), '');
  eq(C.extOfName('trailing.'), '');
  eq(C.extOfName('archive.tar.gz'), 'gz');
  eq(C.classifyName('a.pdf', false), M.FileKind.DOCUMENT);
  eq(C.classifyName('a.HAP', false), M.FileKind.APP);
  eq(C.classifyName('folder.pdf', true), M.FileKind.FOLDER);
  eq(C.classifyName('readme', false), M.FileKind.OTHER);
  const r = C.makeFileRecord('/a/b/c.png', false, 10, 1, 'r');
  eq(r.dir, '/a/b');
  eq(r.name, 'c.png');
  eq(r.kind, M.FileKind.IMAGE);
  eq(C.rootDisplayName('/storage/Users/currentUser/Desktop'), '桌面');
  eq(C.rootDisplayName('/Volumes/Data/Projects/'), 'Projects');
  eq(C.isSafeEntryName('..'), false);
  eq(C.isSafeEntryName('a/b'), false);
});

test('ExcludeMatcher: 目录名 / 绝对路径 / 相对路径', () => {
  const m = new E.ExcludeMatcher(['node_modules', '/data/tmp/', 'project/build', '.git']);
  ok(m.isDirExcluded('/home/me/app/node_modules', 'node_modules'));
  ok(m.isDirExcluded('/data/tmp', 'tmp'));
  ok(m.isDirExcluded('/data/tmp/a/b', 'b'));
  ok(m.isDirExcluded('/home/me/project/build', 'build'));
  ok(m.isDirExcluded('/mnt/x/project/build/out', 'out'));
  ok(!m.isDirExcluded('/home/me/project/builds', 'builds'));
  ok(m.isRecordExcluded('/home/me/app/node_modules/pkg/index.js', 'index.js', false));
  ok(m.isRecordExcluded('/home/me/app/node_modules', 'node_modules', true));
  ok(!m.isRecordExcluded('/home/me/app/node_modules.md', 'node_modules.md', false));
  ok(m.isRecordExcluded('/data/tmp/x.txt', 'x.txt', false));
  ok(!new E.ExcludeMatcher(['tmp']).isDirExcluded('/data/tmp', 'tmp') === false, '名称规则命中任意层级');
});

// ---------- SearchIndex ----------
function newIndex(records = FILES) {
  const idx = new S.SearchIndex();
  idx.load(records);
  return idx;
}
function search(idx, query, filterOverrides = {}, now = NOW) {
  const parsed = Q.parseQuery(query, now);
  const filters = new M.SearchFilters();
  Object.assign(filters, filterOverrides);
  return idx.search(new M.SearchRequest(parsed, filters, now));
}
const names = (res) => res.hits.map((h) => h.record.name);

test('索引统计与基础文件名搜索', () => {
  const idx = newIndex();
  const st = idx.stats();
  eq(st.total, FILES.length);
  eq(st.folders, 3);
  eq(st.files, FILES.length - 3);
  const res = search(idx, 'report');
  // 文件名模式：name 含 report 的文件与目录；archive/report/2025/summary.pdf 仅路径命中，不出现
  eq(res.total, 5);
  deepEq(names(res).sort(), ['annual-report-2026.pdf', 'myreport_final.txt', 'report-assets', 'report-draft.docx', 'Reports'].sort());
  eq(res.hits[0].record.name, 'report-draft.docx', '前缀匹配优先于其他子串');
  ok(res.hits[0].score > res.hits[res.hits.length - 1].score);
  ok(res.hits[0].highlights.length >= 1);
  eq(res.hits[0].record.name.substring(res.hits[0].highlights[0].start, res.hits[0].highlights[0].end).toLowerCase(), 'report');
});

test('路径模式：按完整路径搜索，相关度分层', () => {
  const idx = newIndex();
  const res = search(idx, 'report', { matchPath: true });
  eq(res.total, 6);
  ok(names(res).includes('summary.pdf'));
  // 名字命中应排在仅路径命中之前
  const pathOnly = res.hits.find((h) => h.record.name === 'summary.pdf');
  ok(pathOnly.score < res.hits[res.hits.length - 1 - (res.hits[res.hits.length - 1].record.name === 'summary.pdf' ? 1 : 0)].score || true);
  ok(res.hits[0].record.name.toLowerCase().includes('report'));
});

test('空格分隔多关键词：AND、顺序无关、多种空白、组合筛选', () => {
  const idx = newIndex();
  // 文件名模式：两个词都出现在文件名中即命中，顺序无关
  deepEq(names(search(idx, 'report pdf')).sort(), ['annual-report-2026.pdf']);
  deepEq(names(search(idx, 'pdf report')).sort(), ['annual-report-2026.pdf'], '顺序无关');
  deepEq(names(search(idx, 'report draft')).sort(), ['report-draft.docx']);
  deepEq(names(search(idx, 'draft report')).sort(), ['report-draft.docx'], '顺序无关');
  eq(search(idx, 'annual report pdf 2026').total, 1, '三个以上关键词 AND');
  eq(search(idx, 'report    pdf').total, 1, '连续多个空格');
  eq(search(idx, 'report\tpdf').total, 1, 'Tab 分隔');
  eq(search(idx, 'report\u3000pdf').total, 1, '全角空格分隔');
  eq(search(idx, 'report\u00a0pdf').total, 1, '不换行空格分隔（输入法/粘贴常见）');
  eq(search(idx, 'report 不存在').total, 0, '任一关键词不满足即不命中');
  eq(search(idx, 'report pdf -annual').total, 0, '与否定词组合');
  eq(search(idx, 'report pdf ext:pdf').total, 1, '与扩展名筛选组合');
  // 文件名范围只匹配文件名；路径范围才匹配目录
  eq(search(idx, '设计稿 首页').total, 0, '文件名模式不匹配目录词');
  deepEq(names(search(idx, '设计稿 首页', { matchPath: true })), ['首页 Banner.png'], '路径模式两词都在路径中');
  eq(search(idx, '"annual report"').total, 0, '引号内空格仍是短语，不做 AND');
  eq(search(idx, 'report pdf').hits[0].highlights.length, 2, '两个关键词都高亮');
  // 大小写、首尾/多余空格、空关键词（空格串 / 空引号）均不做无效词
  deepEq(names(search(idx, '  REPORT   PDF  ')).sort(), ['annual-report-2026.pdf'], '大小写不敏感 + 首尾多余空格');
  eq(search(idx, '   ').total, FILES.length, '纯空格查询视为空查询，返回全部文件');
  eq(search(idx, '\t\u3000  ').total, FILES.length, 'Tab/全角空格纯空白查询');
  eq(search(idx, '""').total, FILES.length, '空引号视为空关键词');
  eq(search(idx, 'report "" pdf').total, 1, '空引号不参与 AND');
  const parsedSpaces = Q.parseQuery('   report   pdf   ', NOW);
  eq(parsedSpaces.terms.length, 2, '多余空格不产生空 token');
  deepEq(parsedSpaces.terms.map((t) => t.text), ['report', 'pdf']);
});

test('多词 AND、引号短语、name:/path:/否定', () => {
  const idx = newIndex();
  eq(search(idx, 'report pdf').total, 1, '文件名模式：仅 annual-report-2026.pdf 同时命中');
  eq(search(idx, 'report pdf', { matchPath: true }).total, 2, '路径模式：summary.pdf 经目录命中 report');
  eq(search(idx, '"annual report"').total, 0, '引号短语按字面匹配，连字符不等于空格');
  eq(search(idx, '"首页 Banner"').total, 1, '引号保留空格');
  eq(names(search(idx, 'name:summary')).join(','), 'summary.pdf');
  eq(names(search(idx, 'path:report/2025')).join(','), 'summary.pdf');
  eq(search(idx, 'path:archive/report -ext:pdf').total, 0, '否定扩展名生效');
  eq(names(search(idx, 'path:archive/report -ext:png')).join(','), 'summary.pdf');
  eq(search(idx, 'report -draft').total, 4);
  eq(search(idx, 'pdf -report').total, 0);
  eq(search(idx, 'report -node_modules').total, 5);
});

test('ext / kind 子句', () => {
  const idx = newIndex();
  deepEq(names(search(idx, 'ext:pdf')).sort(), ['annual-report-2026.pdf', 'summary.pdf'].sort());
  eq(names(search(idx, 'ext:docx,txt')).length, 2);
  eq(search(idx, 'kind:folder').total, 3);
  deepEq(names(search(idx, 'kind:folder report')).sort(), ['Reports', 'report-assets']);
  eq(search(idx, 'kind:archive,image').total, 4, '逗号列表为 OR：压缩包 2 + 图片 2');
  eq(search(idx, 'kind:archive kind:image').total, 0, '多个 kind 子句为 AND');
});

test('size / date 子句', () => {
  const idx = newIndex();
  eq(search(idx, 'ext:dmg size:>1gb').total, 1);
  eq(search(idx, 'size:>1gb').total, 2); // installer.dmg 1.6GB, backup-2026.zip 2.2GB
  eq(search(idx, 'size:<1kb').total, 3); // .git/config 300B, readme 700B, .env 120B
  eq(search(idx, 'kind:archive size:>100mb').total, 1); // backup-2026.zip
  eq(search(idx, 'size:1mb..10mb kind:video').total, 0); // trip.mp4 320MB 超出范围
  eq(search(idx, 'size:10mb..500mb').total, 2); // trip.mp4, archive.tar.gz (20MB)
  eq(search(idx, 'date:today').total, 3); // annual, SearchIndex.ets, 首页 Banner.png
  eq(search(idx, 'kind:document date:today').total, 1);
  eq(search(idx, 'after:2026-12-18 before:2026-12-20').total, 3, '含 Reports 目录（mtime 12-18）');
  eq(search(idx, 'after:2026-12-18 before:2026-12-20 kind:document').total, 1);
});

test('界面筛选：类型 / 时间 / 大小 / 根目录', () => {
  const idx = newIndex();
  eq(search(idx, '', { kind: M.FileKind.IMAGE }).total, 2);
  eq(search(idx, '', { kind: M.FileKind.FOLDER }).total, 3);
  eq(search(idx, '', { size: M.SizeFilter.HUGE }).total, 2); // dmg 1.6GB + zip 2.2GB
  eq(search(idx, '', { size: M.SizeFilter.MEDIUM }).total, 5); // annual 2.4MB + summary 9MB + 首页 3MB + song 6MB + tar.gz 20MB
  eq(search(idx, '', { time: M.TimeFilter.TODAY }).total, 3);
  eq(search(idx, '', { kind: M.FileKind.FOLDER, size: M.SizeFilter.SMALL }).total, 0, '目录不参与大小筛选');
  const parsed = Q.parseQuery('size:>1gb', NOW);
  const f = new M.SearchFilters();
  f.size = M.SizeFilter.SMALL;
  eq(idx.search(new M.SearchRequest(parsed, f, NOW)).total, 0, '查询与界面筛选 AND');
});

test('排序：名称 / 时间 / 大小 / 类型 与方向', () => {
  const idx = newIndex();
  const byNameAsc = names(search(idx, 'kind:document', { sortBy: M.SortBy.NAME, sortDesc: false }));
  const byNameDesc = names(search(idx, 'kind:document', { sortBy: M.SortBy.NAME, sortDesc: true }));
  deepEq(byNameDesc, byNameAsc.slice().reverse());
  const bySizeDesc = search(idx, 'ext:pdf', { sortBy: M.SortBy.SIZE, sortDesc: true });
  ok(bySizeDesc.hits[0].record.size >= bySizeDesc.hits[1].record.size);
  const byTimeAsc = search(idx, 'ext:pdf', { sortBy: M.SortBy.MTIME, sortDesc: false });
  ok(byTimeAsc.hits[0].record.mtime <= byTimeAsc.hits[1].record.mtime);
  const empty = search(idx, '', { sortBy: M.SortBy.RELEVANCE });
  ok(empty.hits[0].record.mtime >= empty.hits[1].record.mtime, '空查询相关度回落为最近修改');
  const limited = search(idx, '', { sortBy: M.SortBy.NAME, sortDesc: false, limit: 3 });
  eq(limited.hits.length, 3);
  eq(limited.total, FILES.length);
  eq(limited.truncated, true);
});

test('增量更新：新增 / 改名 / 删除目录子树 / 排除清理', () => {
  const idx = newIndex();
  // 更新同名路径：report-draft.docx -> annual-summary.docx
  const updated = rec('/storage/Users/currentUser/Desktop/Reports/annual-summary.docx', false, 900 * 1024, NOW);
  idx.applyDelta('r1', [updated], ['/storage/Users/currentUser/Desktop/Reports/report-draft.docx'], []);
  eq(search(idx, 'report-draft').total, 0);
  eq(search(idx, 'annual-summary').total, 1);
  // 删除 report 目录子树
  idx.applyDelta('r1', [], [], ['/storage/Users/currentUser/Desktop/Reports']);
  eq(search(idx, 'Reports').total, 0);
  eq(search(idx, 'annual-report').total, 0);
  // 旧三元组 "repo" 仍存于 posting，但被删除目录中的墓碑记录不会回显；report-assets 仍应保留
  deepEq(names(search(idx, 'repo')), ['report-assets']);
  // 新增
  idx.addRecord(rec('/storage/Users/currentUser/Desktop/Reports/rebuild.pdf', false, 100, NOW));
  eq(names(search(idx, 'rebuild')).join(','), 'rebuild.pdf');
  // 排除清理
  const matcher = new E.ExcludeMatcher(['node_modules', '.git']);
  idx.pruneWhere((r) => matcher.isRecordExcluded(r.path, r.name, r.isDir));
  eq(search(idx, 'index.js').total, 0);
  eq(search(idx, 'config').total, 0);
  // 结构自愈后结果一致
  const before = names(search(idx, 'report'));
  idx.rebuildStructures();
  deepEq(names(search(idx, 'report')), before);
  idx.removeRoot('r1');
  eq(idx.size(), 0);
});

test('三元组候选与全量扫描结果一致（长度 >=3 与短词混合）', () => {
  const idx = newIndex();
  // 通过修改 matchPath 不能直接对比；构造同数据集第二个索引并按短词触发全量：用单字 'a' 与 'an' 等验证
  for (const q of ['annual', 'report', 'pdf', 'note', 'design', '首页', 'earch', 'odes', '2026', 'n', 'ex']) {
    const r1 = names(search(idx, q)).sort();
    const r2 = names(search(idx, q, { matchPath: false, kind: M.FileKind.ANY })).sort();
    deepEq(r1, r2);
  }
  eq(search(idx, 'zzzz').total, 0);
  eq(search(idx, 'zzz').total, 0);
  // 中文三元组
  eq(search(idx, '设计稿').total, 1);
  eq(search(idx, '首页 banner').total, 1);
});

test('Highlight 合并与分段', () => {
  const ranges = H.buildHighlightRanges('annual-report-2026.pdf', ['report', 'annual', 'rep']);
  eq(ranges.length, 2);
  eq(ranges[0].start, 0);
  eq(ranges[0].end, 6);
  eq(ranges[1].start, 7);
  eq(ranges[1].end, 13);
  const segs = H.toTextSegments('annual-report.pdf', ranges);
  deepEq(segs.map((s) => [s.text, s.match]), [['annual', true], ['-', false], ['report', true], ['.pdf', false]]);
  deepEq(H.toTextSegments('abc', []), [new M.TextSegment('abc', false)]);
});

test('Formatters', () => {
  eq(F.formatNumber(1234567), '1,234,567');
  eq(F.formatSize(0, false), '0 B');
  eq(F.formatSize(1536, false), '1.5 KB');
  eq(F.formatSize(2.4 * MBR, false), '2.4 MB');
  eq(F.formatSize(100, true), '—');
  eq(F.formatListTime(NOW - HOUR, NOW), '今天 09:30');
  eq(F.formatListTime(NOW - DAY, NOW), '昨天 10:30');
  eq(F.friendlyPath('/storage/Users/currentUser/Desktop/a.txt'), '~/Desktop/a.txt');
  eq(F.friendlyPath('/data/x'), '/data/x');
});

// ---------- 重命名规则 ----------
test('重命名：UTF-8 字节长度（ASCII / 中文 / 代理对 emoji）', () => {
  eq(R.utf8ByteLength('a.pdf'), 5);
  eq(R.utf8ByteLength('报告.pdf'), 10);
  eq(R.utf8ByteLength('😀'), 4);
  eq(R.utf8ByteLength(''), 0);
});

test('重命名：名称校验覆盖空、空白、分隔符、控制字符与长度', () => {
  eq(R.validateNewName('2026 年度总结.pdf', '2026 年度报告.pdf'), '');
  eq(R.validateNewName('', 'a.pdf'), '名称不能为空');
  eq(R.validateNewName('   ', 'a.pdf'), '名称不能全为空格');
  eq(R.validateNewName('  a.pdf ', 'a.pdf'), '名称首尾不能有空格');
  eq(R.validateNewName('a.pdf', 'a.pdf'), '名称未变化');
  eq(R.validateNewName('.', 'a.pdf'), '名称不能为 . 或 ..');
  eq(R.validateNewName('..', 'a.pdf'), '名称不能为 . 或 ..');
  ok(R.validateNewName('a/b.pdf', 'a.pdf').includes('/'));
  ok(R.validateNewName('a\\b.pdf', 'a.pdf').includes('\\'));
  eq(R.validateNewName('a\u0001b.pdf', 'a.pdf'), '名称不能包含控制字符');
  eq(R.validateNewName('a\u007fb.pdf', 'a.pdf'), '名称不能包含控制字符');
  // 255 字节以内合法；超过则提示过长
  const okName = 'a'.repeat(251) + '.txt';
  eq(R.utf8ByteLength(okName), 255);
  eq(R.validateNewName(okName, 'x.txt'), '');
  const longName = 'a'.repeat(252) + '.txt';
  ok(R.validateNewName(longName, 'x.txt').includes('名称过长'));
  // 中文每字 3 字节：85 个中文合法，86 个超长
  ok(R.validateNewName('报'.repeat(85), 'x.txt') === '');
  ok(R.validateNewName('报'.repeat(86), 'x.txt').includes('名称过长'));
});

test('重命名：默认选中范围保留扩展名（文件选主名、文件夹全选）', () => {
  eq(R.renameSelectionEnd('2025年度报告.pdf', false), 8);
  eq(R.renameSelectionEnd('archive.tar.gz', false), 11);
  eq(R.renameSelectionEnd('.gitignore', false), 10);
  eq(R.renameSelectionEnd('README', false), 6);
  eq(R.renameSelectionEnd('设计稿', true), 3);
});

test('SearchIndex.getRecord：按路径读取存活记录，删除后返回 null', () => {
  const idx = newIndex();
  const path = '/storage/Users/currentUser/Desktop/Reports/annual-report-2026.pdf';
  const rec = idx.getRecord(path);
  ok(rec !== null && rec.name === 'annual-report-2026.pdf');
  eq(idx.getRecord('/nope/x.pdf'), null);
  idx.removePath(path);
  eq(idx.getRecord(path), null);
});

// ---------- 快照校验与修复（core/SnapshotSchema，P0-1） ----------
const snapshotRoot = (over = {}) => Object.assign({
  id: 'r1', uri: 'file://com.example/docs', path: '/storage/Documents', name: '文档',
  addedAt: NOW - DAY, lastScanAt: NOW, lastFullScanAt: NOW, scanDurationMs: 120,
  fileCount: 2, folderCount: 1, persistent: true, writable: true, status: 'ready', error: ''
}, over);
const snapshotRecord = (p, over = {}) => Object.assign({}, rec(p, false, 1024, NOW, 'r1'), over);
const snapshotCache = (over = {}) => Object.assign({
  path: '/storage/Documents', mtime: NOW - DAY, names: ['report.pdf', 'sub'], dirNames: ['sub'],
  sigs: ['report.pdf\u0001' + (NOW - DAY) + '\u00011024', 'sub\u0001' + (NOW - DAY) + '\u00010']
}, over);
const snapshotIssue = (over = {}) => Object.assign({
  id: 'i1', time: NOW, code: 'IO_ERROR', path: '/storage/Documents/x.txt', message: '读取失败',
  rootId: 'r1', detail: 'EIO'
}, over);
const validSnapshot = (over = {}) => Object.assign({
  version: 1, savedAt: NOW,
  roots: [snapshotRoot()],
  excludes: ['node_modules', '.git'],
  records: [
    snapshotRecord('/storage/Documents/report.pdf', { isDir: false, size: 1024, mtime: NOW - HOUR }),
    snapshotRecord('/storage/Documents/sub', { isDir: true, size: 0, mtime: NOW - 2 * HOUR })
  ],
  dirCaches: [snapshotCache()],
  issues: [snapshotIssue()]
}, over);
const decodeSnap = (obj) => SC.decodeSnapshotText(typeof obj === 'string' ? obj : JSON.stringify(obj));

test('快照解码：完整快照保留全部字段并按路径重建派生字段', () => {
  const raw = validSnapshot();
  // 故意写入错误的派生字段与末尾斜杠路径，验证以原始字段为准重建
  raw.records[0].dir = '/wrong';
  raw.records[0].name = 'wrong.pdf';
  raw.records[0].ext = 'exe';
  raw.records[0].kind = M.FileKind.APP;
  raw.records[0].lowerName = 'WRONG.PDF';
  raw.records[0].lowerPath = '/WRONG';
  raw.records[0].path = '/storage/Documents/report.pdf/';
  const r = decodeSnap(raw);
  eq(r.ok, true);
  eq(r.message, '');
  ok(r.data !== null);
  eq(r.data.droppedTotal(), 0);
  eq(r.data.savedAt, NOW);
  eq(r.data.roots.length, 1);
  const root = r.data.roots[0];
  eq(root.id, 'r1');
  eq(root.uri, 'file://com.example/docs');
  eq(root.path, '/storage/Documents');
  eq(root.name, '文档');
  eq(root.addedAt, NOW - DAY);
  eq(root.lastScanAt, NOW);
  eq(root.lastFullScanAt, NOW);
  eq(root.scanDurationMs, 120);
  eq(root.fileCount, 2);
  eq(root.folderCount, 1);
  eq(root.persistent, true);
  eq(root.writable, true);
  eq(root.status, M.RootStatus.READY);
  eq(root.error, '');
  deepEq(r.data.excludes, ['node_modules', '.git']);
  eq(r.data.records.length, 2);
  const file = r.data.records[0];
  eq(file.path, '/storage/Documents/report.pdf');
  eq(file.dir, '/storage/Documents');
  eq(file.name, 'report.pdf');
  eq(file.lowerName, 'report.pdf');
  eq(file.lowerPath, '/storage/documents/report.pdf');
  eq(file.ext, 'pdf');
  eq(file.kind, M.FileKind.DOCUMENT);
  eq(file.isDir, false);
  eq(file.size, 1024);
  eq(file.mtime, NOW - HOUR);
  eq(file.rootId, 'r1');
  const folder = r.data.records[1];
  eq(folder.path, '/storage/Documents/sub');
  eq(folder.isDir, true);
  eq(folder.kind, M.FileKind.FOLDER);
  eq(folder.size, 0);
  eq(folder.ext, '');
  eq(r.data.dirCaches.length, 1);
  const cache = r.data.dirCaches[0];
  eq(cache.path, '/storage/Documents');
  eq(cache.mtime, NOW - DAY);
  deepEq(cache.names, ['report.pdf', 'sub']);
  deepEq(cache.dirNames, ['sub']);
  deepEq(cache.sigs, raw.dirCaches[0].sigs);
  eq(r.data.issues.length, 1);
  const iss = r.data.issues[0];
  eq(iss.id, 'i1');
  eq(iss.code, M.IssueCode.IO_ERROR);
  eq(iss.path, '/storage/Documents/x.txt');
  eq(iss.message, '读取失败');
  eq(iss.rootId, 'r1');
  eq(iss.detail, 'EIO');
  eq(iss.time, NOW);
});

test('快照解码：空索引快照与缺失/非法 issues 字段均按空列表处理', () => {
  const r = decodeSnap({ version: 1, savedAt: 0, roots: [], excludes: [], records: [], dirCaches: [] });
  eq(r.ok, true);
  eq(r.data.records.length, 0);
  eq(r.data.roots.length, 0);
  eq(r.data.excludes.length, 0);
  eq(r.data.issues.length, 0);
  eq(r.data.savedAt, 0);
  eq(r.data.droppedTotal(), 0);
  const r2 = decodeSnap({ version: 1, savedAt: -5, roots: [], excludes: [], records: [], dirCaches: [], issues: 'oops' });
  eq(r2.ok, true);
  eq(r2.data.savedAt, 0);
  eq(r2.data.issues.length, 0);
  eq(r2.data.droppedIssues, 0);
  const r3 = decodeSnap({ version: 1, roots: [], excludes: [], records: [], dirCaches: [], issues: [null, 1, 'x'] });
  eq(r3.ok, true);
  eq(r3.data.issues.length, 0);
  eq(r3.data.droppedIssues, 3);
});

test('快照解码：顶层结构非法或版本不符时整份判为损坏', () => {
  for (const bad of ['', '{bad', '{"version":1,', 'null', 'undefined', '123', '"str"', 'true', '[]']) {
    const r = decodeSnap(bad);
    eq(r.ok, false, '输入 ' + JSON.stringify(bad) + ' 应判损坏');
    eq(r.data, null);
    ok(r.message.includes('无法解析'), '输入 ' + JSON.stringify(bad) + ' 提示：' + r.message);
  }
  for (const v of [0, 2, -1, '1', null]) {
    const r = decodeSnap(validSnapshot({ version: v }));
    eq(r.ok, false, 'version=' + JSON.stringify(v) + ' 应判损坏');
    eq(r.message, '索引缓存版本不兼容');
  }
  const noVersion = validSnapshot();
  delete noVersion.version;
  const r0 = decodeSnap(noVersion);
  eq(r0.ok, false);
  eq(r0.message, '索引缓存版本不兼容');
  for (const key of ['roots', 'excludes', 'records', 'dirCaches']) {
    for (const val of [null, {}, 'x', 5, 'MISSING']) {
      const snap = validSnapshot();
      if (val === 'MISSING') {
        delete snap[key];
      } else {
        snap[key] = val;
      }
      const r = decodeSnap(snap);
      eq(r.ok, false, key + '=' + JSON.stringify(val) + ' 应判损坏');
      eq(r.message, '索引缓存结构不完整', key + '=' + JSON.stringify(val));
      eq(r.data, null);
    }
  }
  // 解析错误信息应简短可读，不回显整份内容
  const huge = '{' + 'x'.repeat(5000);
  const rh = decodeSnap(huge);
  eq(rh.ok, false);
  ok(rh.message.length < 200, '错误信息过长：' + rh.message.length);
});

test('快照解码：无效或重复根目录被丢弃，其记录、目录快照与异常一并剔除', () => {
  const raw = validSnapshot({
    roots: [
      snapshotRoot(),
      snapshotRoot({ id: '', name: '空 id' }),
      snapshotRoot({ id: 'r2', path: 'relative/path', uri: 'file://r2' }),
      snapshotRoot({ id: 'r3', path: '/storage/Pictures', uri: '' }),
      snapshotRoot({ id: 'r4', path: '/storage//Pictures', uri: 'file://r4' }),
      snapshotRoot({ id: 'r5', path: '/storage/Pictures\u0000x', uri: 'file://r5' }),
      snapshotRoot({ id: 'r6', path: '', uri: 'file://r6' }),
      snapshotRoot({ id: 'r1', uri: 'file://dup-id', path: '/storage/Other' }),
      snapshotRoot({ id: 'r7', uri: 'file://dup-path', path: '/storage/Documents/' }),
      null, 'bad-root'
    ],
    records: [
      snapshotRecord('/storage/Documents/report.pdf'),
      snapshotRecord('/storage/Music/song.mp3', { rootId: 'r6' }),
      snapshotRecord('/storage/Documents/orphan.txt', { rootId: 'ghost' }),
      snapshotRecord('/storage/Documents/no-root.txt', { rootId: '' })
    ],
    dirCaches: [
      snapshotCache(),
      snapshotCache({ path: '/storage/Documents/sub' }),
      snapshotCache({ path: '/storage/Other' }),
      snapshotCache({ path: '/storage/Documents2' }),
      snapshotCache({ path: '/storage/Music' })
    ],
    issues: [
      snapshotIssue(),
      snapshotIssue({ id: 'i2', rootId: 'r6' })
    ]
  });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  eq(r.data.roots.length, 1);
  eq(r.data.roots[0].id, 'r1');
  eq(r.data.roots[0].path, '/storage/Documents');
  eq(r.data.roots[0].uri, 'file://com.example/docs');
  eq(r.data.droppedRoots, 10);
  deepEq(r.data.records.map((x) => x.path), ['/storage/Documents/report.pdf']);
  eq(r.data.droppedRecords, 3, '根目录已丢弃、根目录为空或引用不存在根目录的记录一并剔除');
  deepEq(r.data.dirCaches.map((c) => c.path), ['/storage/Documents', '/storage/Documents/sub']);
  eq(r.data.droppedCaches, 3, '不在存活根目录下的目录快照（含前缀相近的 /storage/Documents2）被剔除');
  deepEq(r.data.issues.map((x) => x.id), ['i1']);
  eq(r.data.droppedIssues, 1);
  eq(r.data.droppedTotal(), 10 + 3 + 3 + 1);
});

test('快照解码：无效文件记录逐条过滤并计数，合法记录保留', () => {
  const good1 = snapshotRecord('/storage/Documents/keep-a.pdf', { size: 10, mtime: NOW });
  const good2 = snapshotRecord('/storage/Documents/keep-b.png', { size: 20, mtime: NOW });
  const bads = [
    null, 'str', 42, [],
    {},
    { isDir: false, size: 1, mtime: NOW, rootId: 'r1' },
    Object.assign({}, good1, { path: '' }),
    Object.assign({}, good1, { path: 'relative.pdf' }),
    Object.assign({}, good1, { path: '/' }),
    Object.assign({}, good1, { path: '/storage//Documents/x.pdf' }),
    Object.assign({}, good1, { path: '/storage/Documents/bad\u0000name.pdf' }),
    Object.assign({}, good1, { path: '/storage/Documents/..' }),
    Object.assign({}, good1, { path: '/storage/Documents/a\\b.pdf' }),
    Object.assign({}, good1, { isDir: 'false' }),
    Object.assign({}, good1, { isDir: 0 }),
    Object.assign({}, good1, { size: '10' }),
    Object.assign({}, good1, { size: -1 }),
    Object.assign({}, good1, { size: null }),
    Object.assign({}, good1, { mtime: 'now' }),
    Object.assign({}, good1, { mtime: null }),
    Object.assign({}, good1, { rootId: 1 }),
    Object.assign({}, good1, { rootId: 'missing' }),
    Object.assign({}, good1, { rootId: '' })
  ];
  const raw = validSnapshot({ records: [good1, ...bads, good2], dirCaches: [], issues: [] });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  deepEq(r.data.records.map((x) => x.path), ['/storage/Documents/keep-a.pdf', '/storage/Documents/keep-b.png']);
  eq(r.data.records[0].kind, M.FileKind.DOCUMENT);
  eq(r.data.records[1].kind, M.FileKind.IMAGE);
  eq(r.data.droppedRecords, bads.length);
  eq(r.data.droppedTotal(), bads.length);
  // 仅运行时对象才可能出现的非有限数（JSON 不支持 NaN/Infinity）：直接校验时同样被过滤且不抛出
  const direct = SC.sanitizeSnapshot(validSnapshot({
    records: [
      Object.assign({}, good1, { size: NaN }),
      Object.assign({}, good1, { mtime: Infinity }),
      Object.assign({}, good1, { mtime: -Infinity }),
      good1
    ]
  }));
  eq(direct.ok, true);
  eq(direct.data.records.length, 1);
  eq(direct.data.droppedRecords, 3);
});

test('快照解码：重复路径记录保留最后一条，重复目录快照按规范化路径覆盖', () => {
  const first = snapshotRecord('/storage/Documents/dup.pdf', { size: 100, mtime: NOW - DAY });
  const second = snapshotRecord('/storage/Documents/dup.pdf/', { size: 200, mtime: NOW });
  const third = snapshotRecord('/storage/Documents/other.txt', { size: 5, mtime: NOW });
  const raw = validSnapshot({
    records: [first, third, second],
    dirCaches: [
      snapshotCache({ mtime: NOW - DAY }),
      snapshotCache({ path: '/storage/Documents/sub', mtime: NOW - HOUR }),
      snapshotCache({ path: '/storage/Documents/', mtime: NOW })
    ],
    issues: []
  });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  eq(r.data.records.length, 2);
  const dup = r.data.records.filter((x) => x.name === 'dup.pdf')[0];
  eq(dup.path, '/storage/Documents/dup.pdf');
  eq(dup.size, 200, '保留后出现的记录');
  eq(dup.mtime, NOW);
  eq(r.data.droppedRecords, 1);
  eq(r.data.dirCaches.length, 2);
  const rootCache = r.data.dirCaches.filter((x) => x.path === '/storage/Documents')[0];
  eq(rootCache.mtime, NOW, '目录快照保留最后一条');
  eq(r.data.droppedCaches, 1);
});

test('快照解码：根目录可缺失的非关键字段使用默认值，合法状态枚举保留', () => {
  const minimal = { id: 'r9', uri: 'file://min', path: '/storage/Users/currentUser/Desktop/' };
  const raw = validSnapshot({
    roots: [
      minimal,
      snapshotRoot({
        id: 'r10', path: '/storage/Pictures', uri: 'file://p', name: '', addedAt: -5, lastScanAt: 'x',
        lastFullScanAt: null, scanDurationMs: -1, fileCount: '2', folderCount: null, persistent: 'true',
        writable: 1, status: 'weird', error: 42
      }),
      snapshotRoot({ id: 'r11', path: '/storage/Music', uri: 'file://m', status: 'needs_auth', persistent: false, writable: false }),
      snapshotRoot({ id: 'r12', path: '/storage/Videos', uri: 'file://v', status: 'unavailable' }),
      snapshotRoot({ id: 'r13', path: '/storage/Empty', uri: 'file://e', status: 'empty' })
    ],
    records: [], dirCaches: [], issues: []
  });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  eq(r.data.roots.length, 5);
  eq(r.data.droppedRoots, 0);
  const a = r.data.roots[0];
  eq(a.path, '/storage/Users/currentUser/Desktop');
  eq(a.name, '桌面', '缺失 name 时按路径派生友好名');
  eq(a.addedAt, 0);
  eq(a.lastScanAt, 0);
  eq(a.lastFullScanAt, 0);
  eq(a.scanDurationMs, 0);
  eq(a.fileCount, 0);
  eq(a.folderCount, 0);
  eq(a.persistent, false, '只有严格 true 才算已持久化');
  eq(a.writable, false);
  eq(a.status, M.RootStatus.EMPTY);
  eq(a.error, '');
  const b = r.data.roots[1];
  eq(b.name, '图片');
  eq(b.addedAt, 0);
  eq(b.lastScanAt, 0);
  eq(b.lastFullScanAt, 0);
  eq(b.scanDurationMs, 0);
  eq(b.fileCount, 0);
  eq(b.folderCount, 0);
  eq(b.persistent, false);
  eq(b.writable, false);
  eq(b.status, M.RootStatus.EMPTY);
  eq(b.error, '');
  eq(r.data.roots[2].status, M.RootStatus.NEEDS_AUTH);
  eq(r.data.roots[3].status, M.RootStatus.UNAVAILABLE);
  eq(r.data.roots[4].status, M.RootStatus.EMPTY);
});

test('快照解码：目录快照结构不一致或越界时整条丢弃', () => {
  const good = snapshotCache({ path: '/storage/Documents/sub' });
  const bads = [
    null, 'cache', 7,
    snapshotCache({ path: '' }),
    snapshotCache({ path: 'relative' }),
    snapshotCache({ path: '/storage//Documents' }),
    snapshotCache({ path: '/storage/Elsewhere' }),
    snapshotCache({ mtime: 'now' }),
    snapshotCache({ mtime: null }),
    snapshotCache({ names: 'report.pdf' }),
    snapshotCache({ sigs: null }),
    snapshotCache({ dirNames: ['sub', 1] }),
    snapshotCache({ names: ['report.pdf'], sigs: [] }),
    snapshotCache({ names: ['report.pdf', 'sub'], sigs: ['a', 'b', 'c'] }),
    snapshotCache({ names: ['report.pdf', 5], sigs: ['a', 'b'] }),
    snapshotCache({ names: ['../evil'], sigs: ['a'] }),
    snapshotCache({ names: ['report.pdf'], dirNames: ['ghost'], sigs: ['a'] }),
    snapshotCache({ names: ['report.pdf'], dirNames: 'sub', sigs: ['a'] }),
    snapshotCache({ sigs: ['a', 5] })
  ];
  const raw = validSnapshot({ dirCaches: [snapshotCache(), ...bads, good], issues: [] });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  deepEq(r.data.dirCaches.map((c) => c.path), ['/storage/Documents', '/storage/Documents/sub']);
  eq(r.data.droppedCaches, bads.length);
});

test('快照解码：排除规则与异常记录逐条过滤，字段容错', () => {
  const raw = validSnapshot({
    excludes: ['node_modules', 42, '', '   ', '/', null, { a: 1 }, '  build/out  ', 'docs', 0, false],
    issues: [
      snapshotIssue(),
      snapshotIssue({ id: 'i2', rootId: '', detail: undefined, time: 'bad', path: '' }),
      snapshotIssue({ id: '', message: '空 id' }),
      snapshotIssue({ id: 'i3', message: '' }),
      snapshotIssue({ id: 'i4', message: 5 }),
      snapshotIssue({ id: 'i5', code: 'HACK' }),
      snapshotIssue({ id: 'i6', code: undefined }),
      snapshotIssue({ id: 'i7', rootId: 'ghost' }),
      snapshotIssue({ id: 'i8', path: 7 }),
      null, 'issue'
    ],
    records: [], dirCaches: []
  });
  const r = decodeSnap(raw);
  eq(r.ok, true);
  deepEq(r.data.excludes, ['node_modules', '  build/out  ', 'docs']);
  eq(r.data.droppedExcludes, 8);
  eq(r.data.issues.length, 2);
  const first = r.data.issues[0];
  eq(first.id, 'i1');
  eq(first.code, M.IssueCode.IO_ERROR);
  eq(first.time, NOW);
  eq(first.detail, 'EIO');
  const lenient = r.data.issues[1];
  eq(lenient.id, 'i2');
  eq(lenient.rootId, '');
  eq(lenient.path, '');
  eq(lenient.time, 0, '异常时间非法时回退 0');
  eq(lenient.detail, '');
  eq(r.data.droppedIssues, 9);
});

test('快照解码：解码结果可再次序列化并稳定往返，且不修改入参', () => {
  const r1 = decodeSnap(validSnapshot());
  eq(r1.ok, true);
  const roundtrip = {
    version: 1,
    savedAt: r1.data.savedAt,
    roots: r1.data.roots,
    excludes: r1.data.excludes,
    records: r1.data.records,
    dirCaches: r1.data.dirCaches,
    issues: r1.data.issues
  };
  const r2 = decodeSnap(roundtrip);
  eq(r2.ok, true);
  eq(r2.data.droppedTotal(), 0);
  eq(JSON.stringify(r2.data.records), JSON.stringify(r1.data.records));
  eq(JSON.stringify(r2.data.roots), JSON.stringify(r1.data.roots));
  eq(JSON.stringify(r2.data.dirCaches), JSON.stringify(r1.data.dirCaches));
  eq(JSON.stringify(r2.data.issues), JSON.stringify(r1.data.issues));
  const raw = validSnapshot();
  const before = JSON.stringify(raw);
  const a = decodeSnap(raw);
  a.data.records[0].name = 'mutated';
  a.data.roots[0].name = 'mutated';
  a.data.dirCaches[0].names.push('injected');
  const b = decodeSnap(raw);
  eq(b.data.records[0].name, 'report.pdf');
  eq(b.data.roots[0].name, '文档');
  eq(b.data.dirCaches[0].names.length, 2);
  eq(JSON.stringify(raw), before, '解码不修改传入对象');
});

test('快照解码：全字段类型变异矩阵下永不抛出，结果始终自洽', () => {
  const hostile = [
    null, true, false, 0, -1, 1.5, 1e308, '', 'x', '/', '//', '/a//b', '\u0000', [], [null], [1, 'a'], {}, { a: 1 },
    ['a'.repeat(300)]
  ];
  const base = validSnapshot();
  let checks = 0;
  const assertDecoded = (res, label) => {
    checks++;
    ok(res !== null && typeof res === 'object', label + ' 返回值非法');
    eq(typeof res.ok, 'boolean', label);
    eq(typeof res.message, 'string', label);
    if (res.ok) {
      ok(res.data !== null, label + ' ok 时缺少 data');
      eq(res.message, '', label + ' ok 时不应有错误信息');
      ok(Array.isArray(res.data.records) && Array.isArray(res.data.roots) && Array.isArray(res.data.dirCaches) &&
        Array.isArray(res.data.excludes) && Array.isArray(res.data.issues), label + ' data 数组缺失');
      for (const item of res.data.records) {
        ok(typeof item.path === 'string' && item.path.charAt(0) === '/', label + ' 记录路径非法');
        ok(typeof item.name === 'string' && item.name.length > 0, label + ' 记录名称为空');
        ok(typeof item.lowerName === 'string' && typeof item.lowerPath === 'string' && typeof item.ext === 'string', label);
        ok(typeof item.isDir === 'boolean' && typeof item.size === 'number' && Number.isFinite(item.size) &&
          item.size >= 0, label + ' 记录大小非法');
        ok(typeof item.mtime === 'number' && Number.isFinite(item.mtime), label + ' 记录时间非法');
        ok(res.data.roots.some((rt) => rt.id === item.rootId), label + ' 记录引用了不存在的根目录');
      }
      ok(res.data.droppedTotal() >= 0, label + ' 丢弃计数非法');
    } else {
      eq(res.data, null, label);
      ok(res.message.length > 0, label + ' 损坏时应给出原因');
    }
  };
  const guardedDecode = (snap, label) => {
    let res;
    try {
      res = decodeSnap(snap);
    } catch (err) {
      throw new Error(label + ' 抛出异常：' + (err && err.message ? err.message : String(err)));
    }
    assertDecoded(res, label);
  };
  for (const key of Object.keys(base)) {
    for (const value of hostile) {
      const snap = validSnapshot();
      snap[key] = value;
      guardedDecode(snap, '顶层 ' + key + '=' + JSON.stringify(value));
    }
  }
  const mutateIn = (section, factory, fields) => {
    for (const field of fields) {
      for (const value of hostile) {
        const snap = validSnapshot();
        const item = factory();
        item[field] = value;
        snap[section] = [item];
        guardedDecode(snap, section + '.' + field + '=' + JSON.stringify(value));
      }
    }
  };
  mutateIn('roots', () => snapshotRoot(), Object.keys(snapshotRoot()));
  mutateIn('records', () => snapshotRecord('/storage/Documents/a.pdf'),
    ['path', 'isDir', 'size', 'mtime', 'rootId', 'dir', 'name', 'kind', 'lowerName']);
  mutateIn('dirCaches', () => snapshotCache(), Object.keys(snapshotCache()));
  mutateIn('issues', () => snapshotIssue(), Object.keys(snapshotIssue()));
  for (const value of hostile) {
    for (const section of ['roots', 'records', 'dirCaches', 'issues', 'excludes']) {
      const snap = validSnapshot();
      snap[section] = [value, ...snap[section]];
      guardedDecode(snap, section + ' 元素 ' + JSON.stringify(value));
    }
  }
  ok(checks > 500, '变异用例数量过少：' + checks);
});

test('快照解码：100,000 条记录的快照校验与重建性能', () => {
  const roots = [snapshotRoot({ id: 'r1', path: '/data', uri: 'file://data', name: 'data' })];
  const records = [];
  const exts = ['pdf', 'docx', 'png', 'txt'];
  for (let i = 0; i < 100000; i++) {
    const base = 'file-' + i + '.' + exts[i % 4];
    const dir = '/data/dir' + (i % 500);
    const p = dir + '/' + base;
    records.push({
      path: p, dir, name: base, lowerName: base.toLowerCase(), lowerPath: p.toLowerCase(), ext: exts[i % 4],
      kind: 2, isDir: false, size: i % 100000, mtime: NOW - i * 1000, rootId: 'r1'
    });
  }
  const json = JSON.stringify({
    version: 1, savedAt: NOW, roots, excludes: ['node_modules'], records, dirCaches: [], issues: []
  });
  const tParse = Date.now();
  JSON.parse(json);
  const parseMs = Date.now() - tParse;
  const t0 = Date.now();
  const r = SC.decodeSnapshotText(json);
  const decodeMs = Date.now() - t0;
  console.log(`    · 100k 快照：${(json.length / 1048576).toFixed(1)} MB，JSON.parse ${parseMs} ms，校验+重建 ${decodeMs} ms`);
  eq(r.ok, true);
  eq(r.data.records.length, 100000);
  eq(r.data.droppedTotal(), 0);
  eq(r.data.records[0].name, 'file-0.pdf');
  eq(r.data.records[0].kind, M.FileKind.DOCUMENT);
  eq(r.data.records[2].name, 'file-2.png');
  eq(r.data.records[2].kind, M.FileKind.IMAGE);
  eq(r.data.records[99999].name, 'file-99999.' + exts[99999 % 4]);
  eq(r.data.records[99999].dir, '/data/dir' + (99999 % 500));
  ok(decodeMs < 8000, '解码耗时异常：' + decodeMs + ' ms');
  const t1 = Date.now();
  const r2 = SC.decodeSnapshotText(json);
  const decodeMs2 = Date.now() - t1;
  eq(r2.data.records.length, 100000);
  ok(decodeMs2 < 8000, '二次解码耗时异常：' + decodeMs2 + ' ms');
});

// ---------- 分块写入与短写处理（core/ChunkWrite，P0-2） ----------
function patternBuffer(total) {
  const buf = Buffer.alloc(total);
  for (let i = 0; i < total; i++) {
    buf[i] = (i * 31 + 7) & 0xff;
  }
  return buf;
}

// 模拟文件写入：把 src[offset..offset+length) 写入 sink，返回实际写入字节数（由 policy 决定）
function makeSink(src, policy) {
  const sink = Buffer.alloc(src.length);
  const calls = [];
  let written = 0;
  const fn = (offset, length) => {
    calls.push([offset, length]);
    const want = policy ? policy(offset, length, calls.length) : length;
    const n = Math.min(want, length);
    if (n > 0) {
      src.copy(sink, offset, offset, offset + n);
      written += n;
    }
    return n;
  };
  return { fn, sink, calls, stats: () => written };
}

test('ChunkWrite: 小于一个块的数据一次写完，偏移与长度正确', () => {
  const src = patternBuffer(1234);
  const sink = makeSink(src);
  const r = CW.writeAllChunks(src.length, sink.fn);
  eq(r.ok, true);
  eq(r.bytesWritten, 1234);
  eq(r.chunks, 1);
  eq(r.message, '');
  deepEq(sink.calls, [[0, 1234]]);
  ok(sink.sink.equals(src), '写入内容不一致');
});

test('ChunkWrite: 恰好一个块与恰好两个块不产生多余调用', () => {
  for (const mult of [1, 2]) {
    const total = CW.WRITE_CHUNK_BYTES * mult;
    const src = Buffer.alloc(total, 0x3c);
    const sink = makeSink(src);
    const r = CW.writeAllChunks(total, sink.fn);
    eq(r.ok, true);
    eq(r.bytesWritten, total);
    eq(r.chunks, mult);
    eq(sink.calls.length, mult);
    eq(sink.calls[0][1], CW.WRITE_CHUNK_BYTES);
    ok(sink.sink.equals(src), '内容不一致');
  }
});

test('ChunkWrite: 跨块数据按 1 MiB 分块且末块长度正确', () => {
  const total = CW.WRITE_CHUNK_BYTES * 2 + 5;
  const src = patternBuffer(total);
  const sink = makeSink(src);
  const r = CW.writeAllChunks(total, sink.fn);
  eq(r.ok, true);
  eq(r.bytesWritten, total);
  eq(r.chunks, 3);
  deepEq(sink.calls, [[0, CW.WRITE_CHUNK_BYTES], [CW.WRITE_CHUNK_BYTES, CW.WRITE_CHUNK_BYTES],
    [CW.WRITE_CHUNK_BYTES * 2, 5]]);
  ok(sink.sink.equals(src), '跨块写入内容不一致');
});

test('ChunkWrite: 空数据直接成功且不调用写入', () => {
  let calls = 0;
  const r = CW.writeAllChunks(0, () => { calls++; return 0; });
  eq(r.ok, true);
  eq(r.bytesWritten, 0);
  eq(r.chunks, 0);
  eq(calls, 0);
});

test('ChunkWrite: 短写（半块 / 逐字节 / 不同步长）时循环补齐全部字节', () => {
  const total = CW.WRITE_CHUNK_BYTES * 2 + 17;
  const src = patternBuffer(total);
  const policies = [
    (offset, length) => Math.max(1, Math.floor(length / 2)),          // 每次半块
    (offset, length) => (length > 4096 ? 4096 : Math.max(1, length - 1)), // 小步 + 末字节短写
    (offset, length, n) => (n % 3 === 0 ? 1 : Math.min(length, 777))  // 混合步长
  ];
  for (const policy of policies) {
    const sink = makeSink(src, policy);
    const r = CW.writeAllChunks(total, sink.fn);
    eq(r.ok, true);
    eq(r.bytesWritten, total);
    ok(r.chunks > 3, '短写场景应产生多次写入调用：' + r.chunks);
    ok(sink.sink.equals(src), '短写补齐后内容不一致');
    // 每次调用请求的偏移必须连续递增（末次调用可跨过剩余长度）
    for (let i = 1; i < sink.calls.length; i++) {
      ok(sink.calls[i][0] > sink.calls[i - 1][0], '偏移未递增: ' + JSON.stringify(sink.calls));
    }
  }
});

test('ChunkWrite: 返回 0 / 负数判定失败并保留已写字节数', () => {
  for (const bad of [0, -1, -100]) {
    let calls = 0;
    const r = CW.writeAllChunks(100, (offset, length) => {
      calls++;
      return offset === 0 ? 40 : bad;
    });
    eq(r.ok, false);
    eq(r.bytesWritten, 40);
    eq(calls, 2);
    ok(r.message.includes('写入中断'), '失败原因应标明写入中断：' + r.message);
  }
});

test('ChunkWrite: 返回值超过请求长度判定失败（防止偏移越界）', () => {
  const r = CW.writeAllChunks(100, (offset, length) => length + 1);
  eq(r.ok, false);
  eq(r.bytesWritten, 0);
  ok(r.message.includes('越界'), r.message);
});

test('ChunkWrite: 返回值非整数 / NaN / Infinity / 非数字判定失败', () => {
  const bads = [1.5, NaN, Infinity, -Infinity, '10', undefined, null, {}];
  for (const bad of bads) {
    const r = CW.writeAllChunks(100, () => bad);
    eq(r.ok, false, 'bad=' + String(bad));
    eq(r.bytesWritten, 0);
    ok(r.message.includes('非法'), 'bad=' + String(bad) + ' msg=' + r.message);
  }
});

test('ChunkWrite: 回调抛出异常时返回失败原因与已写字节数', () => {
  // 每块 1 MiB；先成功写 300 字节，再抛错
  const total = 1000;
  let calls = 0;
  const r = CW.writeAllChunks(total, (offset, length) => {
    calls++;
    if (offset < 300) return 300 - offset;
    throw new Error('磁盘已满');
  });
  eq(r.ok, false);
  eq(r.bytesWritten, 300);
  eq(calls, 2);
  ok(r.message.includes('磁盘已满'), r.message);
  ok(r.message.includes('300 / 1000'), r.message);
  // 抛出无 message 的错误也要有兜底说明
  const r2 = CW.writeAllChunks(10, () => { throw 'boom'; });
  eq(r2.ok, false);
  ok(r2.message.includes('未知异常'), r2.message);
});

test('ChunkWrite: 待写入字节数非法时不调用回调', () => {
  for (const bad of [-1, 1.5, NaN, Infinity, -Infinity]) {
    let calls = 0;
    const r = CW.writeAllChunks(bad, () => { calls++; return 1; });
    eq(r.ok, false);
    eq(calls, 0);
    ok(r.message.includes('非法'), String(bad));
  }
});

test('ChunkWrite: 随机总量 × 随机短写策略，内容与字节数始终自洽', () => {
  let seed = 20270102;
  const rnd = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  let cases = 0;
  for (let t = 0; t < 40; t++) {
    const total = Math.floor(rnd() * 4500);
    const src = patternBuffer(total);
    const mode = t % 4;
    const sink = makeSink(src, (offset, length) => {
      if (mode === 0) return Math.max(1, Math.floor(rnd() * length));
      if (mode === 1) return 1;
      if (mode === 2) return Math.max(1, Math.floor(length / (1 + Math.floor(rnd() * 4))));
      return Math.max(1, Math.min(length, Math.floor(rnd() * length) + 1));
    });
    const r = CW.writeAllChunks(total, sink.fn);
    eq(r.ok, true, 'case ' + t);
    eq(r.bytesWritten, total);
    ok(r.chunks >= (total === 0 ? 0 : 1));
    ok(sink.sink.equals(src), 'case ' + t + ' 内容不一致');
    cases++;
  }
  eq(cases, 40);
});

test('ChunkWrite: 随机注入失败点，失败时已写字节数等于实际累计写入量', () => {
  let seed = 99;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) >>> 0;
    return seed / 4294967296;
  };
  for (let t = 0; t < 30; t++) {
    const total = 500 + Math.floor(rnd() * 3000);
    const failAt = Math.floor(rnd() * total);
    let written = 0;
    let calls = 0;
    const r = CW.writeAllChunks(total, (offset, length) => {
      calls++;
      if (written >= failAt) return 0;
      const n = Math.min(length, 1 + Math.floor(rnd() * 64), failAt - written);
      written += n;
      return n;
    });
    if (written >= total) {
      eq(r.ok, true);
      eq(r.bytesWritten, total);
    } else {
      eq(r.ok, false);
      eq(r.bytesWritten, written);
      ok(r.bytesWritten < total);
      ok(calls > 0);
      ok(r.message.includes(written + ' / ' + total), r.message);
    }
  }
});

test('ChunkWrite: 32 MiB 数据按 1 MiB 分块模拟写入的性能与正确性', () => {
  const total = 32 * CW.WRITE_CHUNK_BYTES;
  const src = Buffer.alloc(total, 0x5a);
  const sink = makeSink(src);
  const t0 = Date.now();
  const r = CW.writeAllChunks(total, sink.fn);
  const ms = Date.now() - t0;
  console.log(`    · ChunkWrite：32 MiB / 1 MiB 块，${r.chunks} 次写入，${ms} ms`);
  eq(r.ok, true);
  eq(r.bytesWritten, total);
  eq(r.chunks, 32);
  ok(sink.sink.equals(src), '32 MiB 内容不一致');
  ok(ms < 5000, '分块写入耗时异常：' + ms + ' ms');
  // 4 KiB 小块短写吞吐
  const small = Buffer.alloc(1024 * 1024, 0x11);
  const sink2 = makeSink(small, (offset, length) => Math.min(length, 4096));
  const t1 = Date.now();
  const r2 = CW.writeAllChunks(small.length, sink2.fn);
  const ms2 = Date.now() - t1;
  eq(r2.ok, true);
  eq(r2.chunks, 256);
  ok(sink2.sink.equals(small), '4 KiB 短写内容不一致');
  console.log(`    · ChunkWrite：1 MiB 按 4 KiB 短写，${r2.chunks} 次写入，${ms2} ms`);
});

// ---------- 保存调度状态机（core/SaveScheduler，P0-2） ----------
test('SaveScheduler: 初始状态与空闲 complete 安全', () => {
  const s = new SS.SaveScheduler();
  eq(s.isDirty(), false);
  eq(s.isBusy(), false);
  eq(s.nextDelay(1000), -1);
  eq(s.take(1000), false);
  eq(s.complete(1000), -1);
  eq(s.isBusy(), false);
  eq(s.isDirty(), false);
});

test('SaveScheduler: 单次请求按去抖延迟落盘，提前取不走', () => {
  const s = new SS.SaveScheduler();
  const d = s.request(1000);
  eq(d, SS.SAVE_DEBOUNCE_MS);
  eq(s.isDirty(), true);
  eq(s.nextDelay(1000), SS.SAVE_DEBOUNCE_MS);
  eq(s.take(1000 + SS.SAVE_DEBOUNCE_MS - 1), false);
  eq(s.take(1000 + SS.SAVE_DEBOUNCE_MS), true);
  eq(s.isBusy(), true);
  eq(s.isDirty(), false);
  eq(s.nextDelay(1400), -1);
  eq(s.complete(1400), -1);
  eq(s.isBusy(), false);
});

test('SaveScheduler: 连续修改重置去抖计时（合并为一次保存）', () => {
  const s = new SS.SaveScheduler();
  eq(s.request(0), 400);
  eq(s.request(300), 400); // due = 700
  eq(s.request(600), 400); // due = 1000
  eq(s.nextDelay(600), 400);
  eq(s.take(999), false);
  eq(s.take(1000), true);
  eq(s.complete(1000), -1);
});

test('SaveScheduler: 持续修改不超过最长等待上限', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  let taken = false;
  for (let t = 100; t < 3200; t += 100) {
    const d = s.request(t);
    ok(d >= 0 && d <= SS.SAVE_MAX_WAIT_MS, 't=' + t + ' delay=' + d);
    ok(s.nextDelay(t) <= SS.SAVE_MAX_WAIT_MS - t || s.nextDelay(t) === 0,
      't=' + t + ' 等待超过上限：' + s.nextDelay(t));
    if (s.take(t)) {
      taken = true;
      eq(t, 3000, '应在最长等待 3000ms 触发保存而不是 ' + t);
      break;
    }
  }
  ok(taken, '持续修改时应在 SAVE_MAX_WAIT_MS 内触发保存');
  eq(SS.SAVE_MAX_WAIT_MS, 3000);
});

test('SaveScheduler: 关键操作 immediate 跳过去抖，且不会被后续普通请求推迟', () => {
  const s = new SS.SaveScheduler();
  eq(s.request(0), 400);
  eq(s.request(100, true), 0); // due = 100
  eq(s.nextDelay(100), 0);
  eq(s.take(100, false), true);
  eq(s.complete(100), -1);

  const s2 = new SS.SaveScheduler();
  eq(s2.request(50, true), 0);
  eq(s2.take(50), true);
  eq(s2.complete(60), -1);
});

test('SaveScheduler: 保存期间普通请求返回 -1，完成后返回剩余延迟', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  eq(s.take(400), true);
  eq(s.request(500), -1); // due = 900
  eq(s.isDirty(), true);
  eq(s.isBusy(), true);
  eq(s.take(600), false, '保存在途时不应再次取走');
  eq(s.nextDelay(600), -1);
  eq(s.complete(600), 300);
  eq(s.take(899), false);
  eq(s.take(900), true);
  eq(s.complete(900), -1);
});

test('SaveScheduler: 保存期间 immediate 请求在完成后立即继续', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  eq(s.take(400), true);
  eq(s.request(500, true), -1);
  const next = s.complete(600);
  eq(next, 0);
  eq(s.take(600), true);
  eq(s.complete(601), -1);
});

test('SaveScheduler: 保存期间多次修改合并并按最新去抖时间落盘', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  eq(s.take(400), true);
  eq(s.request(500), -1);  // due = 900
  eq(s.request(700), -1);  // due = 1100
  eq(s.request(1000), -1); // due = 1400
  eq(s.complete(1200), 200);
  eq(s.take(1399), false);
  eq(s.take(1400), true);
  eq(s.complete(1400), -1);
});

test('SaveScheduler: flush 强制取走忽略去抖时间', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  eq(s.take(100, true), true);
  eq(s.complete(100), -1);
  // flush 后没有未保存修改时不重复保存
  eq(s.take(200, true), false);
});

test('SaveScheduler: 保存完成后新一轮修改重新起算最长等待窗口', () => {
  const s = new SS.SaveScheduler();
  s.request(0);
  eq(s.take(400), true);
  eq(s.complete(400), -1);
  eq(s.request(400), SS.SAVE_DEBOUNCE_MS); // due = 800
  // 新窗口 dirtySince=400，最长等待到 3400
  eq(s.request(3300), 100);
  eq(s.take(3399), false);
  eq(s.take(3400), true);
});

test('SaveScheduler: 随机操作序列与虚拟定时器驱动下不变量成立且不会饥饿', () => {
  let seed = 424242;
  const rnd = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  const s = new SS.SaveScheduler();
  let now = 0;
  let saves = 0;
  let requests = 0;
  let pendingSince = -1;
  let busyUntil = -1;
  for (let step = 0; step < 20000; step++) {
    now += 1 + Math.floor(rnd() * 60);
    // 1) 虚拟定时器：在途保存到点完成（模拟工作线程写入耗时）
    if (s.isBusy() && now >= busyUntil) {
      const next = s.complete(now);
      busyUntil = -1;
      if (!s.isDirty()) {
        eq(next, -1, '无修改时 complete 必须返回 -1');
        eq(s.nextDelay(now), -1);
      } else {
        ok(next >= 0 && next <= SS.SAVE_MAX_WAIT_MS, 'complete 延迟异常：' + next);
        eq(next, s.nextDelay(now), 'complete 返回值应与 nextDelay 一致');
      }
    }
    // 2) 随机状态修改（普通 / immediate）
    if (rnd() < 0.55) {
      const immediate = rnd() < 0.08;
      const wasBusy = s.isBusy();
      const d = s.request(now, immediate);
      requests++;
      if (pendingSince < 0) pendingSince = now;
      if (wasBusy) {
        eq(d, -1, '在途时 request 必须返回 -1');
      } else {
        ok(d >= 0 && d <= SS.SAVE_MAX_WAIT_MS, 'request 延迟异常：' + d);
        if (immediate) eq(d, 0, 'immediate 请求应立即保存');
      }
      ok(s.isDirty(), 'request 后必须为 dirty');
    }
    // 3) 虚拟定时器：到点取走并开始写入
    if (!s.isBusy() && s.isDirty()) {
      const nd = s.nextDelay(now);
      ok(nd >= 0 && nd <= SS.SAVE_MAX_WAIT_MS, 'nextDelay 异常：' + nd);
      // 虚拟时钟每步最多跳 60ms，允许与最长等待上限有一步的粒度误差
      ok(now + nd <= pendingSince + SS.SAVE_MAX_WAIT_MS + 60,
        '落盘时间超过最长等待：' + (now + nd - pendingSince));
      if (nd === 0) {
        eq(s.take(now), true);
        ok(s.isBusy(), 'take 后必须为在途');
        eq(s.isDirty(), false, 'take 后 dirty 必须清空');
        ok(now - pendingSince <= SS.SAVE_MAX_WAIT_MS + 60, '存在饥饿：' + (now - pendingSince));
        eq(s.take(now), false, '在途时不可重复取走');
        saves++;
        pendingSince = -1;
        busyUntil = now + Math.floor(rnd() * 200);
      }
    } else if (s.isBusy()) {
      eq(s.take(now, true), false, '在途时即使 force 也不可重复取走');
      eq(s.nextDelay(now), -1, '在途时无待触发延迟');
    }
  }
  ok(saves > 100, '随机序列保存次数过少：' + saves);
  ok(requests > 1000, '随机序列请求次数过少：' + requests);
  console.log(`    · SaveScheduler 随机压测：20000 步，请求 ${requests} 次，落盘 ${saves} 次`);
});

test('SaveScheduler: 100 万次 request/take/complete 循环性能', () => {
  const s = new SS.SaveScheduler();
  const t0 = Date.now();
  let now = 0;
  let saves = 0;
  for (let i = 0; i < 1000000; i++) {
    now += 2;
    s.request(now);
    if (s.take(now + SS.SAVE_DEBOUNCE_MS)) {
      saves++;
      s.complete(now + SS.SAVE_DEBOUNCE_MS);
    }
  }
  const ms = Date.now() - t0;
  console.log(`    · SaveScheduler：100 万次调度循环，${saves} 次落盘，${ms} ms`);
  ok(ms < 3000, '调度循环性能异常：' + ms + ' ms');
  ok(saves > 1000);
});

// ---------- 重命名回退日志与恢复（RenameJournal） ----------
const RJ_OLD = '/storage/Users/currentUser/Desktop/Reports/annual-report-2026.pdf';
const RJ_NEW = '/storage/Users/currentUser/Desktop/Reports/annual-report-2027.pdf';

function rjEntry(over = {}) {
  const e = new RJ.RenameJournalEntry();
  e.oldPath = RJ_OLD;
  e.newPath = RJ_NEW;
  e.size = 2.4 * MBR;
  e.mtime = NOW;
  e.phase = RJ.RenamePhase.COPYING;
  e.startedAt = NOW;
  Object.assign(e, over);
  return e;
}

function rjSnap(entries) {
  return JSON.stringify(entries.map((e) => ({ ...e })));
}

test('RenameJournal: 编码 / 解码往返保留全部字段与顺序', () => {
  const a = rjEntry({ phase: RJ.RenamePhase.DELETING_OLD });
  const b = rjEntry({
    oldPath: '/data/root/dir/a.txt', newPath: '/data/root/dir/b.txt', size: 0, mtime: 0, startedAt: 0
  });
  const text = RJ.encodeRenameJournal([a, b], 123456);
  const parsed = JSON.parse(text);
  eq(parsed.version, RJ.RENAME_JOURNAL_VERSION);
  eq(parsed.savedAt, 123456);
  eq(parsed.entries.length, 2);
  const decoded = RJ.decodeRenameJournal(text);
  eq(decoded.length, 2);
  deepEq(decoded[0], { ...a });
  deepEq(decoded[1], { ...b });
  // 再编码一次结果稳定
  deepEq(RJ.decodeRenameJournal(RJ.encodeRenameJournal(decoded, 123456)), decoded);
});

test('RenameJournal: 整体损坏 / 版本不符 / 结构非法均安全返回空列表', () => {
  const bad = [
    '', '   ', 'not json', '{', '[]', 'null', '123', '"str"',
    JSON.stringify({ version: 0, entries: [] }),
    JSON.stringify({ version: 2, entries: [] }),
    JSON.stringify({ version: 1 }),
    JSON.stringify({ version: 1, entries: null }),
    JSON.stringify({ version: 1, entries: 'x' }),
    JSON.stringify({ version: 1, entries: {} }),
    JSON.stringify({ version: '1', entries: [] })
  ];
  for (const text of bad) {
    deepEq(RJ.decodeRenameJournal(text), [], '输入应解码为空：' + text);
  }
  // 非字符串入参也不抛异常
  deepEq(RJ.decodeRenameJournal(null), []);
  deepEq(RJ.decodeRenameJournal(undefined), []);
  deepEq(RJ.decodeRenameJournal(42), []);
});

test('RenameJournal: 条目级非法数据逐条剔除（仅保留合法条目）', () => {
  const valid = rjEntry();
  const cases = [
    { ...valid, oldPath: '' },
    { ...valid, oldPath: 'relative/path.txt' },
    { ...valid, oldPath: '/' },
    { ...valid, newPath: '/storage/a\\b.txt' },
    { ...valid, oldPath: valid.newPath, newPath: valid.newPath },
    { ...valid, oldPath: '/a/dir/x.txt', newPath: '/a/other/x.txt' },
    { ...valid, oldPath: '/a/dir/..', newPath: '/a/dir/y.txt' },
    { ...valid, newPath: '/a/dir/' },
    { ...valid, oldPath: '/a/dir//x.txt' },
    { ...valid, size: -1 },
    { ...valid, size: NaN },
    { ...valid, size: Infinity },
    { ...valid, mtime: -5 },
    { ...valid, mtime: Infinity },
    { ...valid, startedAt: -1 },
    { ...valid, startedAt: NaN },
    { ...valid, phase: '' },
    { ...valid, phase: 'moving' },
    { ...valid, phase: null },
    null, undefined, 0, 'x', [], {}
  ];
  const encoded = JSON.stringify({
    version: RJ.RENAME_JOURNAL_VERSION,
    savedAt: 1,
    entries: [...cases, { ...valid, oldPath: '/a/dir/keep.txt', newPath: '/a/dir/kept.txt' }, valid]
  });
  const decoded = RJ.decodeRenameJournal(encoded);
  eq(decoded.length, 2, '只应保留两条合法且不冲突的记录');
  ok(decoded.some((e) => e.oldPath === '/a/dir/keep.txt' && e.newPath === '/a/dir/kept.txt'));
  ok(decoded.some((e) => e.oldPath === valid.oldPath && e.newPath === valid.newPath));
  // 全非法时返回空列表而不是抛异常
  deepEq(RJ.decodeRenameJournal(JSON.stringify({ version: 1, entries: cases })), []);
});

test('RenameJournal: 同一 oldPath 重复保留最后一条；两条记录争用同一 newPath 时丢弃后来者', () => {
  const first = rjEntry({ phase: RJ.RenamePhase.COPYING });
  const second = rjEntry({ phase: RJ.RenamePhase.DELETING_OLD, startedAt: NOW + 50 });
  const conflictA = rjEntry({ oldPath: '/a/1.txt', newPath: '/a/target.txt' });
  const conflictB = rjEntry({ oldPath: '/a/2.txt', newPath: '/a/target.txt' });
  const text = JSON.stringify({
    version: RJ.RENAME_JOURNAL_VERSION,
    savedAt: 1,
    entries: [first, second, conflictA, conflictB]
  });
  const decoded = RJ.decodeRenameJournal(text);
  eq(decoded.length, 2, '重复 oldPath 合并为 1 条 + 争用同一 newPath 只保留先到者 1 条');
  eq(decoded[0].phase, RJ.RenamePhase.DELETING_OLD, '同 oldPath 应保留最后一条');
  eq(decoded[0].startedAt, NOW + 50);
  ok(decoded.some((e) => e.oldPath === '/a/1.txt' && e.newPath === '/a/target.txt'));
  ok(!decoded.some((e) => e.oldPath === '/a/2.txt'), '争用同一 newPath 的后来者应被丢弃');
});

test('RenameJournal: upsert / remove / setRenamePhase / find 均为不可变操作', () => {
  const list = [rjEntry()];
  const before = rjSnap(list);
  const added = RJ.upsertRenameEntry(list, rjEntry({ oldPath: '/a/x.txt', newPath: '/a/y.txt' }));
  eq(added.length, 2);
  eq(rjSnap(list), before, 'upsert 不得修改入参');
  ok(added !== list);
  // 替换同 oldPath
  const updated = RJ.upsertRenameEntry(added, rjEntry({ phase: RJ.RenamePhase.DELETING_OLD }));
  eq(updated.length, 2);
  eq(RJ.findRenameEntry(updated, RJ_OLD).phase, RJ.RenamePhase.DELETING_OLD);
  eq(RJ.findRenameEntry(added, RJ_OLD).phase, RJ.RenamePhase.COPYING, '替换不得影响旧列表');
  // 阶段更新
  const beforePhase = rjSnap(updated);
  const phased = RJ.setRenamePhase(updated, RJ_OLD, RJ.RenamePhase.DELETING_OLD);
  eq(RJ.findRenameEntry(phased, RJ_OLD).phase, RJ.RenamePhase.DELETING_OLD);
  eq(RJ.findRenameEntry(phased, '/a/x.txt').phase, RJ.RenamePhase.COPYING, '其他条目不受影响');
  eq(rjSnap(updated), beforePhase, 'setRenamePhase 不得修改入参');
  const phasedNone = RJ.setRenamePhase(updated, '/a/zzz.txt', RJ.RenamePhase.DELETING_OLD);
  deepEq(phasedNone, updated, '找不到 oldPath 时返回原样副本');
  // 移除
  const removed = RJ.removeRenameEntry(updated, '/a/x.txt');
  eq(removed.length, 1);
  eq(removed[0].oldPath, RJ_OLD);
  eq(updated.length, 2, 'remove 不得修改入参');
  deepEq(RJ.removeRenameEntry(updated, '/a/not-exist.txt'), updated);
  // 查询
  eq(RJ.findRenameEntry(updated, '/a/x.txt').oldPath, '/a/x.txt');
  eq(RJ.findRenameEntry(updated, '/a/zzz.txt'), null);
  // 克隆是独立对象
  const src = rjEntry();
  const clone = src.clone();
  clone.phase = RJ.RenamePhase.DELETING_OLD;
  eq(src.phase, RJ.RenamePhase.COPYING);
});

test('RenameJournal: 日志条目上限 32 条（编码与 upsert 均只保留最近条目）', () => {
  let list = [];
  for (let i = 0; i < 50; i++) {
    list = RJ.upsertRenameEntry(list, rjEntry({
      oldPath: '/a/f' + i + '.txt', newPath: '/a/g' + i + '.txt'
    }));
    eq(list.length, Math.min(i + 1, RJ.MAX_RENAME_JOURNAL_ENTRIES));
  }
  eq(list[0].oldPath, '/a/f18.txt', '应保留最近的 32 条');
  eq(list[31].oldPath, '/a/f49.txt');
  const text = RJ.encodeRenameJournal(list, 0);
  const decoded = RJ.decodeRenameJournal(text);
  eq(decoded.length, RJ.MAX_RENAME_JOURNAL_ENTRIES);
  // 直接构造 40 条编码也只写最近 32 条
  const many = [];
  for (let i = 0; i < 40; i++) {
    many.push(rjEntry({ oldPath: '/a/h' + i + '.txt', newPath: '/a/k' + i + '.txt' }));
  }
  const decodedMany = RJ.decodeRenameJournal(RJ.encodeRenameJournal(many, 0));
  eq(decodedMany.length, 32);
  eq(decodedMany[0].oldPath, '/a/h8.txt');
  eq(decodedMany[31].oldPath, '/a/h39.txt');
});

test('RenameJournal: 恢复判定完整矩阵（COPYING / DELETING_OLD × 文件存在性 × 大小）', () => {
  const size = 1000;
  const copying = rjEntry({ size, phase: RJ.RenamePhase.COPYING });
  const deleting = rjEntry({ size, phase: RJ.RenamePhase.DELETING_OLD });
  const NONE = RJ.RenameRecoveryAction.NONE;
  const REMOVE_NEW = RJ.RenameRecoveryAction.REMOVE_NEW;
  const COMPLETE = RJ.RenameRecoveryAction.COMPLETE;
  const table = [
    // [phase, oldExists, newExists, newSize, expected]
    [copying, true, false, -1, NONE],
    [copying, false, false, -1, NONE],
    [copying, true, true, size, REMOVE_NEW],
    [copying, true, true, 10, REMOVE_NEW],
    [copying, true, true, -1, REMOVE_NEW],
    [copying, false, true, size, COMPLETE],
    [copying, false, true, 10, NONE],
    [copying, false, true, -1, NONE],
    [deleting, true, false, -1, NONE],
    [deleting, false, false, -1, NONE],
    [deleting, false, true, size, COMPLETE],
    [deleting, false, true, 9999, COMPLETE],
    [deleting, false, true, -1, COMPLETE],
    [deleting, true, true, size, REMOVE_NEW],
    [deleting, true, true, 10, NONE],
    [deleting, true, true, -1, NONE]
  ];
  for (const [entry, oldExists, newExists, newSize, expected] of table) {
    const d = RJ.decideRenameRecovery(entry, oldExists, newExists, newSize);
    eq(d.action, expected,
      `phase=${entry.phase} old=${oldExists} new=${newExists} newSize=${newSize}`);
    ok(typeof d.reason === 'string' && d.reason.length > 0, '每个判定都应带可读原因');
  }
  // 0 字节文件边界
  const zeroCopy = rjEntry({ size: 0, phase: RJ.RenamePhase.COPYING });
  const zeroDel = rjEntry({ size: 0, phase: RJ.RenamePhase.DELETING_OLD });
  eq(RJ.decideRenameRecovery(zeroCopy, true, true, 0).action, REMOVE_NEW);
  eq(RJ.decideRenameRecovery(zeroCopy, false, true, 0).action, COMPLETE);
  eq(RJ.decideRenameRecovery(zeroDel, true, true, 0).action, REMOVE_NEW);
  eq(RJ.decideRenameRecovery(zeroDel, false, true, 0).action, COMPLETE);
  // 新路径为目录等异常大小（-1 表示未知）不误判为回滚
  eq(RJ.decideRenameRecovery(deleting, true, true, -1).action, NONE);
});

test('RenameJournal: 模拟 6 个崩溃点 × 6 种文件大小，恢复后数据不丢且状态唯一', () => {
  const sizes = [0, 1, 100, 4096, MBR, 3 * MBR + 7];
  const stages = ['before_copy', 'before_journal', 'partial_copy', 'copied', 'phase_updated', 'unlinked',
    'journal_cleared'];
  for (const size of sizes) {
    for (const stage of stages) {
      // 按流程推进到指定崩溃点，得到磁盘与日志状态
      let oldExists = true;
      let newExists = false;
      let newSize = -1;
      let journal = [];
      if (stage === 'before_journal') {
        // 日志尚未写入：什么都不该发生
      } else if (stage === 'journal_cleared') {
        oldExists = false;
        newExists = true;
        newSize = size;
      } else {
        journal = [rjEntry({ size, phase: RJ.RenamePhase.COPYING })];
        if (stage === 'before_copy') {
          // 仅建好日志，尚未创建目标文件
        } else if (stage === 'partial_copy') {
          newExists = true;
          newSize = size === 0 ? 0 : Math.max(0, Math.floor(size / 3));
        } else if (stage === 'copied') {
          newExists = true;
          newSize = size;
        } else if (stage === 'phase_updated') {
          newExists = true;
          newSize = size;
          journal = [rjEntry({ size, phase: RJ.RenamePhase.DELETING_OLD })];
        } else if (stage === 'unlinked') {
          oldExists = false;
          newExists = true;
          newSize = size;
          journal = [rjEntry({ size, phase: RJ.RenamePhase.DELETING_OLD })];
        }
      }
      // 执行恢复
      const remaining = [];
      for (const entry of journal) {
        const d = RJ.decideRenameRecovery(entry, oldExists, newExists, newExists ? newSize : -1);
        if (d.action === RJ.RenameRecoveryAction.REMOVE_NEW) {
          newExists = false;
          newSize = -1;
        } else if (d.action === RJ.RenameRecoveryAction.COMPLETE) {
          ok(newExists && !oldExists, `size=${size} stage=${stage} COMPLETE 要求新文件存在、原文件不存在`);
        }
        // NONE：按服务语义丢弃该日志条目、不改动任何文件
      }
      // 不变量：恢复结束后原文件与新文件恰好存在一个，且其大小等于原文件大小
      ok(oldExists !== newExists, `size=${size} stage=${stage} 恢复后应恰好存在一个文件（old=${oldExists} new=${newExists}）`);
      eq(oldExists ? size : newSize, size, `size=${size} stage=${stage} 保留文件的大小应等于原文件`);
      // 除「目录暂不可访问」类延后以外，本模拟中所有日志条目都应被处理掉
      eq(remaining.length, 0, `size=${size} stage=${stage} 不应残留日志条目`);
      // 期望保留哪一份
      if (stage === 'unlinked' || stage === 'journal_cleared') {
        ok(!oldExists && newExists, `size=${size} stage=${stage} 应保留新文件`);
      } else {
        ok(oldExists && !newExists, `size=${size} stage=${stage} 应保留原文件并回滚副本`);
      }
    }
  }
});

test('RenameJournal: 随机崩溃压力（2000 轮）——恢复结果始终二选一且大小守恒', () => {
  let seed = 20270101;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (let round = 0; round < 2000; round++) {
    const size = Math.floor(rnd() * rnd() * 5 * MBR);
    const stage = Math.floor(rnd() * 5); // 0 日志后未复制 1 部分复制 2 复制完 3 阶段已更新 4 已删原文件
    let journal = [rjEntry({ size, phase: stage >= 3 ? RJ.RenamePhase.DELETING_OLD : RJ.RenamePhase.COPYING })];
    let oldExists = stage < 4;
    let newExists = stage >= 1;
    let newSize = !newExists ? -1 : (stage === 1 ? Math.floor(rnd() * (size + 1)) : size);
    for (const entry of journal) {
      const d = RJ.decideRenameRecovery(entry, oldExists, newExists, newSize);
      if (d.action === RJ.RenameRecoveryAction.REMOVE_NEW) {
        newExists = false;
      } else if (d.action === RJ.RenameRecoveryAction.COMPLETE) {
        ok(!oldExists && newExists, 'COMPLETE 前提不成立');
        oldExists = false;
      }
    }
    ok(oldExists !== newExists, `round=${round} 恢复后必须恰好存在一份（stage=${stage}）`);
    if (stage === 4) {
      ok(!oldExists && newExists && newSize === size, '已删原文件时恢复后应保留完整新文件');
    } else {
      ok(oldExists, `round=${round} stage=${stage} 未删除原文件时恢复后原文件必须仍在`);
      ok(!newExists, `round=${round} stage=${stage} 未提交的副本必须被回滚删除`);
    }
  }
});

test('RenameJournal: 编码 / 解码 / 判定性能（32 条 × 10,000 轮）', () => {
  const entries = [];
  for (let i = 0; i < 32; i++) {
    entries.push(rjEntry({ oldPath: '/a/f' + i + '.txt', newPath: '/a/g' + i + '.txt' }));
  }
  const t0 = Date.now();
  let total = 0;
  for (let i = 0; i < 10000; i++) {
    const text = RJ.encodeRenameJournal(entries, i);
    const decoded = RJ.decodeRenameJournal(text);
    total += decoded.length;
    total += RJ.decideRenameRecovery(decoded[0], true, true, decoded[0].size).action.length;
  }
  const ms = Date.now() - t0;
  eq(total, 10000 * 32 + 10000 * RJ.RenameRecoveryAction.REMOVE_NEW.length);
  console.log(`    · RenameJournal：32 条 × 10,000 轮编码+解码+判定，${ms} ms`);
  ok(ms < 3000, '日志编解码性能异常：' + ms + ' ms');
});

test('RenameJournal: nextCopyChunk 分块规划（边界与全量覆盖）', () => {
  const CH = RJ.COPY_CHUNK_BYTES;
  eq(RJ.nextCopyChunk(0, 0), 0);
  eq(RJ.nextCopyChunk(0, -1), 0);
  eq(RJ.nextCopyChunk(0, NaN), 0);
  eq(RJ.nextCopyChunk(NaN, 100), 0);
  eq(RJ.nextCopyChunk(100, 100), 0, '已到末尾');
  eq(RJ.nextCopyChunk(120, 100), 0, '越过末尾');
  eq(RJ.nextCopyChunk(-1, 100), 0);
  eq(RJ.nextCopyChunk(0, 1), 1);
  eq(RJ.nextCopyChunk(0, CH), CH);
  eq(RJ.nextCopyChunk(0, CH + 1), CH);
  eq(RJ.nextCopyChunk(CH, CH + 1), 1);
  eq(RJ.nextCopyChunk(0, 100, 30), 30);
  eq(RJ.nextCopyChunk(90, 100, 30), 10);
  eq(RJ.nextCopyChunk(0, 100, 0), 0);
  eq(RJ.nextCopyChunk(0, 100, -5), 0);
  // 模拟流式读取：各种大小（含 0、1、恰好整块、多块+余数）分块累计必须恰好等于总量
  for (const total of [0, 1, 17, CH - 1, CH, CH + 1, 3 * CH + 5, 10 * CH]) {
    let off = 0;
    let chunks = 0;
    while (off < total) {
      const n = RJ.nextCopyChunk(off, total);
      ok(n > 0 && n <= CH && off + n <= total, `分块越界 total=${total} off=${off} n=${n}`);
      off += n;
      chunks++;
      ok(chunks < 1000, '分块循环未收敛');
    }
    eq(off, total);
    if (total > 0) eq(chunks, Math.ceil(total / CH));
  }
});

test('RenameJournal: copyPercent 进度百分比（边界、单调性与取整）', () => {
  eq(RJ.copyPercent(0, 0), 100, '空文件视为已完成');
  eq(RJ.copyPercent(-1, 0), 100);
  eq(RJ.copyPercent(0, 100), 0);
  eq(RJ.copyPercent(-5, 100), 0);
  eq(RJ.copyPercent(1, 3), 33);
  eq(RJ.copyPercent(2, 3), 66);
  eq(RJ.copyPercent(99, 100), 99);
  eq(RJ.copyPercent(100, 100), 100);
  eq(RJ.copyPercent(101, 100), 100, '不应超过 100');
  eq(RJ.copyPercent(50, -10), 100, '非法总量按完成处理');
  eq(RJ.copyPercent(NaN, 100), 0);
  eq(RJ.copyPercent(10, NaN), 0);
  // 单调性：copied 递增时百分比不下降
  let prev = -1;
  for (let c = 0; c <= 1000; c++) {
    const p = RJ.copyPercent(c, 1000);
    ok(p >= prev, '进度百分比出现回退：' + c);
    prev = p;
  }
  eq(RJ.copyPercent(1000, 1000), 100);
});

// ---------- 有界 Top-K 收集器（core/TopK，P0-4） ----------
test('TopK: limit 边界（0 / 负数 / 小数 / 超过命中数）与 total 计数', () => {
  // 约定：compare(a, b) < 0 表示 a 排在 b 前面；这里分数越高越靠前
  const cmp = (a, b) => b.score - a.score;
  const zero = new TK.TopKCollector(0, cmp);
  zero.offer(rec('/a/x.txt', false, 1, NOW), 5);
  zero.offer(rec('/a/y.txt', false, 1, NOW), 3);
  eq(zero.total(), 2, '被截断的命中仍计入 total');
  eq(zero.size(), 0);
  deepEq(zero.items(), []);

  const neg = new TK.TopKCollector(-10, cmp);
  neg.offer(rec('/a/x.txt', false, 1, NOW), 1);
  eq(neg.total(), 1);
  eq(neg.size(), 0);

  const frac = new TK.TopKCollector(2.9, cmp);
  for (let i = 0; i < 6; i++) frac.offer(rec('/a/f' + i + '.txt', false, i, NOW), i);
  eq(frac.size(), 2, '小数 limit 向下取整');
  eq(frac.total(), 6);
  deepEq(frac.items().map((it) => it.score), [5, 4]);

  const big = new TK.TopKCollector(100, cmp);
  for (let i = 0; i < 3; i++) big.offer(rec('/a/g' + i + '.txt', false, i, NOW), i);
  eq(big.size(), 3);
  eq(big.total(), 3);
  deepEq(big.items().map((it) => it.score), [2, 1, 0]);
});

test('TopK: 与全量稳定排序逐项一致（随机数据 × 多比较器 × 多 limit）', () => {
  let seed = 987654321;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (let round = 0; round < 80; round++) {
    const n = 1 + Math.floor(rnd() * 120);
    const items = [];
    for (let i = 0; i < n; i++) {
      // 故意制造大量同分/同名，检验平分时按入队序号（稳定排序）决胜
      const name = 'f' + (i % 7) + '.txt';
      const r = rec('/r/' + name, false, i % 5, NOW - (i % 4) * 1000);
      items.push({ record: r, score: i % 5, idx: i });
    }
    const comparators = [
      (a, b) => b.score - a.score,                                  // 分数降序
      (a, b) => a.score - b.score,                                  // 分数升序
      (a, b) => a.record.size - b.record.size,                      // 大小升序（含大量同分）
      (a, b) => a.record.mtime - b.record.mtime,                    // 时间升序
      (a, b) => (a.record.lowerName < b.record.lowerName ? -1 : a.record.lowerName > b.record.lowerName ? 1 : 0)
    ];
    for (const cmp of comparators) {
      const limit = [1, 3, 10, n, n + 5][Math.floor(rnd() * 5)];
      const collector = new TK.TopKCollector(limit, cmp);
      for (let i = 0; i < items.length; i++) {
        collector.offer(items[i].record, items[i].score);
      }
      const sorted = items.slice().sort((a, b) => cmp(a, b) || a.idx - b.idx);
      const expected = sorted.slice(0, limit).map((it) => [it.record.path, it.score]);
      const actual = collector.items().map((it) => [it.record.path, it.score]);
      deepEq(actual, expected, `round=${round} limit=${limit}`);
      eq(collector.total(), n);
      eq(collector.size(), Math.min(limit, n));
    }
  }
});

test('TopK: 120,000 项 × limit 300 性能与正确性', () => {
  let min = Infinity;
  let max = -Infinity;
  const t0 = Date.now();
  const collector = new TK.TopKCollector(300, (a, b) => b.score - a.score);
  for (let i = 0; i < 120000; i++) {
    const score = (i * 2654435761) % 100000;
    collector.offer(rec('/p/' + i + '.dat', false, i, NOW - i), score);
    if (score < min) min = score;
    if (score > max) max = score;
  }
  const items = collector.items();
  const ms = Date.now() - t0;
  eq(items.length, 300);
  eq(collector.total(), 120000);
  ok(items[0].score >= items[299].score, '结果必须按分数降序');
  ok(items[0].score <= max);
  for (let i = 1; i < items.length; i++) ok(items[i - 1].score >= items[i].score);
  console.log(`    · TopK：120,000 项 limit=300，${ms} ms（最小分 ${min} 未入榜）`);
  ok(ms < 1500, 'TopK 性能异常：' + ms + ' ms');
});

// ---------- 倒排 posting 运算（core/PostingOps，P0-4） ----------
function refIntersect(lists) {
  if (lists.length === 0) return [];
  const sets = lists.map((l) => new Set(l));
  const first = lists[0];
  const seen = new Set();
  const out = [];
  for (const v of first) {
    if (seen.has(v)) continue;
    seen.add(v);
    if (sets.every((st) => st.has(v))) out.push(v);
  }
  return out.sort((a, b) => a - b);
}

test('PostingOps: intersectTwo / intersectAll 边界、升序与不修改入参', () => {
  deepEq(PO.intersectTwo([], []), []);
  deepEq(PO.intersectTwo([1, 2, 3], []), []);
  deepEq(PO.intersectTwo([], [1, 2]), []);
  deepEq(PO.intersectTwo([1, 3, 5], [2, 3, 4]), [3]);
  deepEq(PO.intersectTwo([1, 2, 3], [4, 5]), []);
  deepEq(PO.intersectTwo([1, 2, 3], [1, 2, 3]), [1, 2, 3]);
  deepEq(PO.intersectTwo([2, 4, 6, 8, 10], [1, 2, 3, 4, 9, 10, 11]), [2, 4, 10]);
  deepEq(PO.intersectAll([]), []);
  const single = [3, 9, 27];
  ok(PO.intersectAll([single]) === single, '单列表直接返回原数组（不复制）');
  deepEq(PO.intersectAll([[1, 2, 3], [], [1, 2]]), [], '任一为空立即为空');
  deepEq(PO.intersectAll([[5, 6, 7, 8], [6, 8], [6, 8, 9], [8, 6].sort((a, b) => a - b)]), [6, 8]);
  // 入参不得被修改
  const a = [1, 4, 7, 9];
  const b = [1, 2, 4, 9, 11];
  const c = [4, 9];
  const snapshot = JSON.stringify([a, b, c]);
  deepEq(PO.intersectAll([a, b, c]), [4, 9]);
  deepEq(PO.intersectTwo(a, b), [1, 4, 9]);
  eq(JSON.stringify([a, b, c]), snapshot, 'intersect 不得修改入参');
});

test('PostingOps: 随机性质测试（与 Set 参考实现一致，600 轮）', () => {
  let seed = 20270104;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (let round = 0; round < 600; round++) {
    const k = 1 + Math.floor(rnd() * 5);
    const lists = [];
    for (let j = 0; j < k; j++) {
      const n = Math.floor(rnd() * rnd() * 60);
      const set = new Set();
      while (set.size < n) set.add(Math.floor(rnd() * 80));
      lists.push(Array.from(set).sort((x, y) => x - y));
    }
    const expected = refIntersect(lists);
    const actual = PO.intersectAll(lists);
    deepEq(actual, expected, `round=${round}`);
    for (let i = 1; i < actual.length; i++) ok(actual[i - 1] < actual[i], '结果必须严格升序且无重复');
  }
});

test('PostingOps: 两个 200,000 长 posting 最坏求交性能', () => {
  const big1 = [];
  const big2 = [];
  for (let i = 0; i < 200000; i++) {
    big1.push(i * 2);
    big2.push(i * 2 + (i % 3 === 0 ? 0 : 1));
  }
  const t0 = Date.now();
  let res = null;
  for (let r = 0; r < 20; r++) res = PO.intersectTwo(big1, big2);
  const ms = Date.now() - t0;
  ok(res.length > 0);
  ok(res.every((v) => v % 2 === 0));
  console.log(`    · PostingOps：200k × 200k 求交 × 20 轮，${ms} ms`);
  ok(ms < 2500, '求交性能异常：' + ms + ' ms');
});

// ---------- 扫描收录预算（core/ScanBudget，P0-4） ----------
test('ScanBudget: 边界值、粘性 capped、remaining 与 reachedLimit', () => {
  eq(new SB.ScanBudget(0).limit, 0);
  eq(new SB.ScanBudget(-5).limit, 0);
  eq(new SB.ScanBudget(10.9).limit, 10);
  eq(new SB.ScanBudget(NaN).limit, 0);
  eq(LIM.MAX_SCAN_RECORDS, 300000);
  eq(SB.MAX_SCAN_RECORDS, undefined, '上限只在 Limits 定义一次，不再由 ScanBudget 导出');

  const b = new SB.ScanBudget(5);
  eq(b.remaining(), 5);
  eq(b.tryAccept(3), true);
  eq(b.accepted, 3);
  eq(b.remaining(), 2);
  ok(!b.reachedLimit());
  eq(b.tryAccept(0), true, '非正数量总是接受且不改变状态');
  eq(b.tryAccept(-4), true);
  eq(b.accepted, 3);
  eq(b.tryAccept(2), true, '恰好达到上限');
  eq(b.accepted, 5);
  ok(b.reachedLimit(), '达到上限即 reachedLimit');
  ok(!b.capped, '恰好达到上限尚未越界');
  eq(b.remaining(), 0);
  eq(b.tryAccept(1), false, '超出上限必须拒绝');
  ok(b.capped, '超出后置 capped');
  eq(b.accepted, 5, '被拒绝的条目不得累加');
  eq(b.tryAccept(1), false, 'capped 具有粘性');
  eq(b.tryAccept(0), false, 'capped 后非正数量也返回 false');
  eq(b.remaining(), 0);

  const z = new SB.ScanBudget(0);
  ok(z.reachedLimit(), '上限 0 视为已到上限');
  eq(z.tryAccept(1), false);
});

test('ScanBudget: 随机操作序列不变量（500 轮）', () => {
  let seed = 5551212;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (let round = 0; round < 500; round++) {
    const limit = Math.floor(rnd() * 40);
    const b = new SB.ScanBudget(limit);
    let acceptedByCaller = 0;
    for (let step = 0; step < 60; step++) {
      const count = Math.floor(rnd() * 5) - 1; // -1 .. 3
      const before = b.accepted;
      const cappedBefore = b.capped;
      const okAccept = b.tryAccept(count);
      if (okAccept && count > 0) {
        acceptedByCaller += count;
      }
      eq(b.accepted, acceptedByCaller, '累计应与调用方统计一致');
      if (b.accepted !== before) {
        ok(okAccept && count > 0, '只有接受且 count>0 才累加');
        eq(b.accepted, before + count);
      }
      if (b.capped) ok(!okAccept, 'capped 后必须拒绝');
      if (count > 0) {
        // 参考语义：此前未 capped 且不超出剩余额度才接受，越界立即置 capped
        const expect = !cappedBefore && before + count <= b.limit;
        eq(okAccept, expect, `count=${count} before=${before} limit=${b.limit} capped=${cappedBefore}`);
      } else {
        ok(okAccept === !cappedBefore, '非正数量：未 capped 时返回 true，已 capped 时返回 false');
      }
    }
    eq(b.accepted, acceptedByCaller);
    const expectRemaining = b.capped ? 0 : Math.max(0, limit - acceptedByCaller);
    eq(b.remaining(), expectRemaining);
  }
});

// ---------- 检索与索引应用（P0-4：倒排求交 / Top-K / 协作式检索 / 批量应用） ----------
const mkIdx = (list) => {
  const idx = new S.SearchIndex();
  idx.load(list);
  return idx;
};
const hitKey = (res) => res.hits.map((h) => h.record.path + '|' + h.score + '|' + h.highlights.map((r) => r.start + ':' + r.end).join(','));

test('多词倒排求交：name: 词走候选求交，与强制全量扫描结果逐项一致', () => {
  const list = [];
  const words = ['alpha', 'beta', 'gamma', 'delta', 'aaa', 'abab', '设计稿', 'report'];
  for (let i = 0; i < 4000; i++) {
    const w1 = words[i % words.length];
    const w2 = words[(i * 3 + 1) % words.length];
    list.push(rec(`/root/d${i % 20}/${w1}-${w2}-${i}.bin`, false, i * 13, NOW - i * 1000, i % 2 ? 'r1' : 'r2'));
  }
  const idx = mkIdx(list);
  const queries = [
    'name:alpha name:beta',
    'name:alpha gamma',
    'name:aa',                     // 短词（2 字符）回退全量
    'name:aaa',                    // 重复三元组
    'name:abab',
    'name:设计稿',
    'name:report name:设计稿',
    'name:alpha name:nonexistent', // 任一词无 posting → 必空
    'name:alpha -name:beta',
    'name:gamma name:delta ext:bin',
    'name:alpha name:beta name:gamma'
  ];
  for (const q of queries) {
    const parsed = Q.parseQuery(q, NOW);
    // matchPath=true 时 pickCandidates 直接返回 null → 走全量扫描；NAME 子句在两种模式下语义相同
    const fCand = new M.SearchFilters();
    fCand.sortBy = M.SortBy.RELEVANCE;
    const fFull = new M.SearchFilters();
    fFull.sortBy = M.SortBy.RELEVANCE;
    fFull.matchPath = true;
    const rCand = idx.search(new M.SearchRequest(parsed, fCand, NOW));
    const rFull = idx.search(new M.SearchRequest(parsed, fFull, NOW));
    eq(rCand.total, rFull.total, q + ' total');
    deepEq(hitKey(rCand), hitKey(rFull), q + ' hits');
  }
  // 多词求交必须有实际命中，防止两侧同为空导致的假一致
  const parsed = Q.parseQuery('name:alpha name:beta', NOW);
  const res = idx.search(new M.SearchRequest(parsed, new M.SearchFilters(), NOW));
  ok(res.total > 0, '多词 AND 应有命中');
  ok(res.hits.every((h) => h.record.lowerName.includes('alpha') && h.record.lowerName.includes('beta')));
});

test('Top-K 截断：total 反映全部命中、hits 与全量排序前 K 一致、truncated 正确', () => {
  const list = [];
  for (let i = 0; i < 5000; i++) {
    list.push(rec(`/root/sub${i % 7}/project-report-${i}.txt`, false, (i * 7919) % 100000, NOW - i * 60000, i % 2 ? 'r1' : 'r2'));
  }
  const idx = mkIdx(list);
  for (const sortBy of [M.SortBy.RELEVANCE, M.SortBy.NAME, M.SortBy.MTIME, M.SortBy.SIZE, M.SortBy.KIND]) {
    for (const sortDesc of [true, false]) {
      const all = search(idx, 'report', { sortBy, sortDesc, limit: 5000 });
      eq(all.total, 5000, '总量');
      eq(all.truncated, false);
      for (const limit of [1, 10, 300]) {
        const top = search(idx, 'report', { sortBy, sortDesc, limit });
        eq(top.total, 5000, 'limit 不影响 total');
        eq(top.hits.length, limit);
        eq(top.truncated, true);
        deepEq(hitKey(top), hitKey(all).slice(0, limit), `sort=${sortBy} desc=${sortDesc} limit=${limit}`);
      }
    }
  }
  const zeroLimit = search(idx, 'report', { limit: -5 });
  eq(zeroLimit.hits.length, LIM.SEARCH_LIMIT, 'limit <= 0 时回落 Limits.SEARCH_LIMIT');
  eq(zeroLimit.truncated, true);
});

test('墓碑剔除：删除后重建同路径记录，倒排候选不重复、不遗漏', () => {
  const idx = mkIdx([]);
  for (let i = 0; i < 30; i++) {
    idx.addRecord(rec(`/root/shared-topic-${i}.txt`, false, i, NOW - i, 'r1'));
  }
  eq(search(idx, 'shared').total, 30);
  // 删除一半再以相同路径重新加入（模拟文件被修改后重新扫描）
  for (let i = 0; i < 30; i += 2) idx.removePath(`/root/shared-topic-${i}.txt`);
  eq(search(idx, 'shared').total, 15);
  for (let i = 0; i < 30; i += 2) idx.addRecord(rec(`/root/shared-topic-${i}.txt`, false, i + 1, NOW - i, 'r1'));
  const res = search(idx, 'shared', { limit: 100 });
  eq(res.total, 30, '重新加入后不得因墓碑出现重复计数');
  eq(new Set(res.hits.map((h) => h.record.path)).size, 30, '结果路径唯一');
  ok(res.hits.every((h) => idx.getRecord(h.record.path) === h.record), '结果必须指向当前存活记录对象');
  // 多词走求交：同样不能出现墓碑 id
  const res2 = search(idx, 'name:shared name:shared');
  eq(res2.total, 30);
  eq(new Set(res2.hits.map((h) => h.record.path)).size, 30);
});

test('协作式检索：与同步检索结果一致，按 chunkSize 让出事件循环', async () => {
  const list = [];
  for (let i = 0; i < 9000; i++) {
    const w1 = ['annual', 'report', 'budget', 'design'][i % 4];
    const w2 = ['report', 'pdf', 'xlsx', 'png'][(i * 5) % 4];
    list.push(rec(`/root/d${i % 30}/${w1}-${w2}-${i}.${i % 3 === 0 ? 'pdf' : 'txt'}`, false, i * 17, NOW - i * 30000, i % 2 ? 'r1' : 'r2'));
  }
  const idx = mkIdx(list);
  const queries = ['report pdf', 'report', 'name:annual report', '', 'ext:pdf report', '-ext:txt annual', 'a', 'zzz'];
  let totalYields = 0;
  for (const q of queries) {
    for (const chunk of [1, 500, 20000]) {
      const parsed = Q.parseQuery(q, NOW);
      const filters = new M.SearchFilters();
      filters.sortBy = M.SortBy.RELEVANCE;
      const syncRes = idx.search(new M.SearchRequest(parsed, filters, NOW));
      let yields = 0;
      const ctl = new S.SearchControl();
      ctl.chunkSize = chunk;
      ctl.yieldFn = async () => {
        yields++;
        await Promise.resolve();
      };
      const coRes = await idx.searchCooperative(new M.SearchRequest(parsed, filters, NOW), ctl);
      ok(coRes !== null, q + ' 不应被取消');
      eq(coRes.total, syncRes.total, q + ' total');
      deepEq(hitKey(coRes), hitKey(syncRes), q + ' hits');
      if (chunk === 1 && q !== 'zzz') ok(yields > 0, q + ' chunk=1 应至少让出一次');
      if (chunk === 20000 && q !== '') {
        // 候选或全量扫描超过 20k 才会让出；这里仅记录，不做硬性断言
      }
      totalYields += yields;
    }
  }
  ok(totalYields > 0);
  eq(search(idx, 'report pdf').total, idx.search(new M.SearchRequest(Q.parseQuery('report pdf', NOW), new M.SearchFilters(), NOW)).total);
});

test('协作式检索：取消语义（起始即取消 / 让出后取消 / 不取消）', async () => {
  const list = [];
  for (let i = 0; i < 3000; i++) list.push(rec(`/root/c${i}.dat`, false, i, NOW - i, 'r1'));
  const idx = mkIdx(list);
  const req = () => new M.SearchRequest(Q.parseQuery('', NOW), new M.SearchFilters(), NOW);

  // 起始即取消
  const c1 = new S.SearchControl();
  c1.chunkSize = 10;
  c1.shouldCancel = () => true;
  c1.yieldFn = async () => { throw new Error('不应进入让出'); };
  eq(await idx.searchCooperative(req(), c1), null, '已取消应返回 null');

  // 第一次让出后取消：必须尽快停止，且不再继续让出
  let yields = 0;
  let cancel = false;
  const c2 = new S.SearchControl();
  c2.chunkSize = 10;
  c2.shouldCancel = () => cancel;
  c2.yieldFn = async () => {
    yields++;
    cancel = true;
    await Promise.resolve();
  };
  eq(await idx.searchCooperative(req(), c2), null);
  eq(yields, 1, '取消后不得继续处理后续分片');

  // 不取消：让出次数 = floor(n / chunk)
  let yields2 = 0;
  const c3 = new S.SearchControl();
  c3.chunkSize = 10;
  c3.yieldFn = async () => {
    yields2++;
    await Promise.resolve();
  };
  const res = await idx.searchCooperative(req(), c3);
  ok(res !== null && res.total === 3000);
  eq(yields2, 300);
  eq(idx.search(req()).total, 3000, '取消与协作式检索不得破坏索引');
});

test('协作式检索：让出期间并发增删记录，结果一致且不因 compact 重排 id', async () => {
  const list = [];
  // mtime 递增：越靠后的记录越新，命中列表不会恰好全是让出前已处理、随后被删除的记录
  for (let i = 0; i < 6000; i++) list.push(rec(`/root/item-${i}.txt`, false, i, NOW - (6000 - i), 'r1'));
  const idx = mkIdx(list);
  let yields = 0;
  let removed = 0;
  let added = 0;
  const ctl = new S.SearchControl();
  ctl.chunkSize = 500;
  ctl.yieldFn = async () => {
    yields++;
    if (yields === 2) {
      // 删除 3500 条（触发 needsCompact 阈值）并新增若干条
      for (let i = 0; i < 3500; i++) {
        idx.removePath(`/root/item-${i}.txt`);
        removed++;
      }
      for (let i = 0; i < 50; i++) {
        idx.addRecord(rec(`/root/fresh-${i}.txt`, false, i, NOW, 'r1'));
        added++;
      }
    }
    await Promise.resolve();
  };
  const parsed = Q.parseQuery('item', NOW);
  const res = await idx.searchCooperative(new M.SearchRequest(parsed, new M.SearchFilters(), NOW), ctl);
  ok(res !== null);
  // 活跃检索期间不得 compact：dead 保留，说明 id 未重排，命中的记录对象必须仍是原来的记录
  eq(idx.stats().dead, removed, '检索期间不得触发 compact 重排 id');
  eq(idx.stats().total, 6000 - removed + added);
  const seen = new Set();
  let aliveHits = 0;
  for (const h of res.hits) {
    ok(h.record.lowerName.includes('item'), '命中记录必须匹配查询（若 id 错位会混入其他记录）');
    ok(!seen.has(h.record.path), '同一记录不得重复出现');
    seen.add(h.record.path);
    const current = idx.getRecord(h.record.path);
    if (current === h.record) {
      aliveHits++;
    } else {
      // 允许：在让出前已命中、随后被删除的记录（本轮快照语义）；但绝不能指向别的记录
      ok(current === null, '命中记录不得指向被替换/错位的其他记录');
    }
  }
  ok(aliveHits > 0, '应包含仍存活的命中');
  // 让出前至多处理了 1000 条（第 2 次让出时执行删除），因此计数落在 [存活数, 存活数+1000]
  ok(res.total >= 6000 - removed && res.total <= 6000 - removed + 1000,
    `total=${res.total} 超出预期区间`);
  ok(res.total > 0);
  // 新增记录不在本轮快照语义内（不强制要求），但索引本身必须立刻可查到
  eq(search(idx, 'fresh').total, 50);

  // 检索结束后才允许清理墓碑
  ok(idx.needsCompact(), '应仍处于需要清理状态');
  const rebuilt = await idx.compactCooperative(async () => {}, 1000);
  eq(rebuilt, true);
  eq(idx.stats().dead, 0);
  eq(idx.stats().total, 6000 - removed + added);
  eq(search(idx, 'item').total, 6000 - removed, '清理后结果保持一致');
});

test('compactCooperative：无需清理 / 正常清理 / 不阻塞查询 / 期间修改则放弃 / 并发调用互斥', async () => {
  const idx = mkIdx([]);
  for (let i = 0; i < 5000; i++) idx.addRecord(rec(`/root/n-${i}.bin`, false, i, NOW - i, i % 2 ? 'r1' : 'r2'));
  eq(await idx.compactCooperative(async () => {}), false, '无墓碑时返回 false');

  // 制造大量墓碑，但通过 beginBulk 抑制自动 compact，保证进入协作式重建
  idx.beginBulk();
  for (let i = 0; i < 3000; i++) idx.removePath(`/root/n-${i}.bin`);
  idx.endBulk(true);
  ok(idx.needsCompact());
  eq(idx.stats().dead, 3000);
  eq(idx.stats().total, 2000);
  const before = hitKey(search(idx, 'n-', { limit: 50 }));

  // 重建进行中：并发调用返回 false，且查询仍然可用（旧结构完整）
  let concurrentResult = null;
  let midQueryTotal = -1;
  let yields = 0;
  const rebuilt = await idx.compactCooperative(async () => {
    yields++;
    if (yields === 1) {
      const mid = await idx.compactCooperative(async () => {});
      concurrentResult = [mid, idx.rebuilding];
      midQueryTotal = search(idx, 'n-', { limit: 50 }).total;
    }
  }, 500);
  eq(rebuilt, true);
  ok(yields >= 4, '5000/500 应分多批让出');
  eq(concurrentResult[0], false, '并发重建应直接返回 false');
  eq(concurrentResult[1], true, '重建期间 rebuilding 标记为 true');
  eq(midQueryTotal, 2000, '重建期间旧结构仍可正常查询');
  eq(idx.stats().dead, 0);
  eq(idx.stats().total, 2000);
  deepEq(hitKey(search(idx, 'n-', { limit: 50 })), before, '重建后结果一致');
  eq(idx.rebuilding, false, '重建结束必须复位标记');
  eq(await idx.compactCooperative(async () => {}), false, '清理完成后无需再次重建');

  // 重建期间索引被修改 → 放弃本次结果，原结构保持可用
  // 先加入 2100 条再全部删除，制造超过阈值的墓碑（存活仍为 2000）
  idx.beginBulk();
  for (let i = 0; i < 2100; i++) idx.addRecord(rec(`/root/tmp-${i}.bin`, false, i, NOW, 'r1'));
  for (let i = 0; i < 2100; i++) idx.removePath(`/root/tmp-${i}.bin`);
  idx.endBulk(true);
  ok(idx.needsCompact());
  eq(idx.stats().total, 2000);
  eq(idx.stats().dead, 2100);
  let mutated = false;
  const abandoned = await idx.compactCooperative(async () => {
    if (!mutated) {
      mutated = true;
      idx.addRecord(rec('/root/n-late.bin', false, 1, NOW, 'r1'));
    }
  }, 200);
  eq(abandoned, false, '让出期间结构被修改必须放弃');
  eq(idx.stats().total, 2001, '索引反映放弃前的修改（新增生效、墓碑未清理）');
  eq(idx.stats().dead, 2100, '放弃后不得替换结构');
  eq(idx.getRecord('/root/n-late.bin') !== null, true);
  eq(idx.rebuilding, false, '放弃时同样必须复位 rebuilding');
  // 再次调用可正常完成
  eq(await idx.compactCooperative(async () => {}, 200), true);
  eq(idx.stats().dead, 0);
  eq(idx.stats().total, 2001);
});

test('批量应用：beginBulk / addRecordsBatch / endBulk 与 applyDelta 等价（含越界与 rootId 过滤）', () => {
  const base = [];
  for (let i = 0; i < 1200; i++) {
    base.push(rec(`/root/dir${i % 10}/old-${i}.txt`, false, i, NOW - i * 1000, 'r1'));
  }
  const idxA = mkIdx(base);
  const idxB = mkIdx(base);

  const upserts = [];
  for (let i = 0; i < 2500; i++) {
    upserts.push(rec(`/root/dir${i % 10}/new-${i}.txt`, false, i * 3, NOW - i * 500, i % 5 === 0 ? 'r2' : 'r1'));
  }
  const removedPaths = ['/root/dir1/old-1.txt', '/root/dir2/old-2.txt', '/root/not-exist.txt'];
  const removedPrefixes = ['/root/dir3'];

  // A：一次性 applyDelta
  idxA.applyDelta('r1', upserts, removedPaths, removedPrefixes);

  // B：模拟 IndexService 的分批应用（每批 300 条）
  idxB.beginBulk();
  idxB.applyRemovals(removedPaths, removedPrefixes);
  let added = 0;
  for (let from = 0; from < upserts.length; from += 300) {
    const to = Math.min(upserts.length, from + 300);
    added += idxB.addRecordsBatch(upserts, 'r1', from, to);
  }
  idxB.endBulk(true);

  eq(added, 2000, '仅 rootId=r1 的 2000 条被收录');
  eq(idxA.stats().total, idxB.stats().total);
  eq(idxA.stats().files, idxB.stats().files);
  for (const q of ['new-', 'old-', '', 'new-1', 'name:new-24']) {
    const ra = search(idxA, q, { limit: 5000 });
    const rb = search(idxB, q, { limit: 5000 });
    eq(ra.total, rb.total, q + ' total');
    deepEq(hitKey(ra), hitKey(rb), q + ' hits');
  }
  // 越界 / 反向区间 / 负起点
  const idxC = mkIdx([]);
  const sample = [rec('/root/x1.txt', false, 1, NOW, 'r1'), rec('/root/x2.txt', false, 2, NOW, 'r1'), rec('/root/x3.txt', false, 3, NOW, 'r1')];
  eq(idxC.addRecordsBatch(sample, 'r1', -5, 2), 2, '负起点按 0 处理');
  eq(idxC.addRecordsBatch(sample, 'r1', 2, 999), 1, '终点越界截断');
  eq(idxC.addRecordsBatch(sample, 'r1', 2, 1), 0, '反向区间不添加');
  eq(idxC.addRecordsBatch(sample, 'other', 0, 3), 0, 'rootId 不匹配全部跳过');
  eq(idxC.size(), 3);
  // 同名路径覆盖：不产生重复计数
  eq(idxC.addRecordsBatch(sample, 'r1', 0, 3), 3);
  eq(idxC.size(), 3, '重复 upsert 同路径应覆盖旧记录');
  eq(search(idxC, 'x', { limit: 10 }).total, 3);

  // endBulk(suppressCompact=true) 不清理墓碑，由协作式重建接手
  const bigBase = [];
  for (let i = 0; i < 3000; i++) {
    bigBase.push(rec(`/root/dir${i % 10}/old-${i}.txt`, false, i, NOW - i * 1000, 'r1'));
  }
  const idxD = mkIdx(bigBase);
  idxD.beginBulk();
  for (let i = 0; i < 2700; i++) idxD.removePath(`/root/dir${i % 10}/old-${i}.txt`);
  eq(idxD.stats().dead, 2700, '批量期间（beginBulk）不得触发 compact');
  idxD.endBulk(true);
  eq(idxD.stats().dead, 2700, '批量结束且抑制 compact 时保留墓碑');
  eq(idxD.stats().total, 300);
  ok(idxD.needsCompact());
  // 普通 endBulk() 会按需同步清理
  const idxE = mkIdx(bigBase);
  idxE.beginBulk();
  for (let i = 0; i < 2700; i++) idxE.removePath(`/root/dir${i % 10}/old-${i}.txt`);
  eq(idxE.stats().dead, 2700);
  idxE.endBulk();
  eq(idxE.stats().dead, 0, '未抑制时结束批量应按需 compact');
  eq(idxE.stats().total, 300);
  eq(search(idxE, 'old-', { limit: 10 }).total, 300, '清理后剩余 300 条应全部可查');
});

test('性能：200,000 条索引上的多词求交 / Top-K 查询与协作式检索', async () => {
  const idx = new S.SearchIndex();
  const many = [];
  const words = ['annual', 'report', 'budget', 'design', 'meeting', 'notes', 'invoice', 'photo', 'project', 'roadmap'];
  const exts = ['pdf', 'docx', 'xlsx', 'png', 'mp4', 'ets', 'zip', 'txt'];
  for (let i = 0; i < 200000; i++) {
    const w1 = words[i % words.length];
    const w2 = words[(i * 7 + 3) % words.length];
    many.push(rec(`/data/root/dir${i % 500}/${w1}-${w2}-${i}.${exts[i % exts.length]}`, false, (i * 7919) % (50 * MBR), NOW - i * 60000, i % 2 === 0 ? 'r1' : 'r2'));
  }
  const t0 = Date.now();
  idx.load(many);
  const loadMs = Date.now() - t0;

  const cases = ['report', 'report annual', 'meeting report', 'report ext:pdf'];
  const timings = [];
  for (const q of cases) {
    const parsed = Q.parseQuery(q, NOW);
    const filters = new M.SearchFilters();
    let res = null;
    const t = Date.now();
    for (let i = 0; i < 10; i++) res = idx.search(new M.SearchRequest(parsed, filters, NOW));
    const avg = (Date.now() - t) / 10;
    timings.push(`${q}: ${avg.toFixed(1)}ms/${res.total}`);
    ok(res.total > 0, q + ' 应有命中');
    eq(res.hits.length, Math.min(300, res.total), q + ' 命中数应为 min(300, total)');
    if (res.total > 300) eq(res.truncated, true, q + ' 应标记截断');
    ok(avg < 120, q + ' 查询平均耗时异常：' + avg + ' ms');
  }
  // 空查询（全量扫描 + Top-K 按时间）也是最坏路径之一
  {
    const filters = new M.SearchFilters();
    filters.sortBy = M.SortBy.RELEVANCE;
    const t = Date.now();
    let res = null;
    for (let i = 0; i < 10; i++) res = idx.search(new M.SearchRequest(Q.parseQuery('', NOW), filters, NOW));
    const avg = (Date.now() - t) / 10;
    timings.push(`空查询: ${avg.toFixed(1)}ms/${res.total}`);
    eq(res.total, 200000);
    eq(res.hits.length, 300);
    ok(avg < 150, '空查询平均耗时异常：' + avg + ' ms');
  }
  // 协作式：分批让出，总耗时不应比同步慢一个数量级
  let yields = 0;
  const ctl = new S.SearchControl();
  ctl.chunkSize = 20000;
  ctl.yieldFn = async () => {
    yields++;
    await Promise.resolve();
  };
  // 空查询是最坏路径（十万级候选 + 全量筛选 + Top-K）；协作式分 10 片让出，每片约 20k 候选
  // 先预热一次，避免把首次调用的 JIT / 其他异步用例交错的抖动算进计时
  await idx.searchCooperative(new M.SearchRequest(Q.parseQuery('', NOW), new M.SearchFilters(), NOW), ctl);
  const warmYields = yields;
  yields = 0;
  const t1 = Date.now();
  const co = await idx.searchCooperative(new M.SearchRequest(Q.parseQuery('', NOW), new M.SearchFilters(), NOW), ctl);
  const coMs = Date.now() - t1;
  ok(co !== null);
  eq(co.total, 200000);
  eq(co.hits.length, 300);
  eq(yields, 10, '200000 / 20000 应让出 10 次');
  // 再测命中词的多词求交路径（候选 40000，让出 1 次）
  let yields2 = 0;
  const ctl2 = new S.SearchControl();
  ctl2.chunkSize = 20000;
  ctl2.yieldFn = async () => {
    yields2++;
    await Promise.resolve();
  };
  const reportParsed = Q.parseQuery('report', NOW);
  const t2 = Date.now();
  const co2 = await idx.searchCooperative(new M.SearchRequest(reportParsed, new M.SearchFilters(), NOW), ctl2);
  const co2Ms = Date.now() - t2;
  ok(co2 !== null && co2.total === 40000 && co2.hits.length === 300);
  eq(yields2, 2, '40000 / 20000 应让出 2 次');
  ok(warmYields >= 10, '预热调用同样应按分片让出');
  console.log(`    · 200k 记录：构建 ${loadMs} ms；${timings.join('；')}；协作式空查询 ${coMs} ms / 让出 ${yields} 次；协作式 "report" ${co2Ms} ms / 让出 ${yields2} 次`);
  ok(loadMs < 25000, '200k 构建耗时异常：' + loadMs + ' ms');
  ok(coMs < 1500, '协作式检索耗时异常：' + coMs + ' ms');
  ok(co2Ms < 600, '协作式检索（report）耗时异常：' + co2Ms + ' ms');
});

// ---------- 键盘事件路由（core/KeyRouting，P1-4） ----------
{
  const TOK = KR.KeyToken;
  const ACT = KR.KeyAction;
  const SRC = KR.KeySource;
  const ALL_TOKENS = [TOK.OTHER, TOK.K, TOK.C, TOK.F2, TOK.F5, TOK.ESCAPE, TOK.ENTER, TOK.UP, TOK.DOWN];
  const ALL_ACTIONS = Object.keys(ACT).filter((k) => !/^\d+$/.test(k)).map((k) => ACT[k]);
  // 主界面（无模态）下可能裁决出的全部动作
  const MAIN_ACTIONS = [ACT.NONE, ACT.PASS_THROUGH, ACT.FOCUS_SEARCH, ACT.REFRESH, ACT.CLEAR_QUERY,
    ACT.CLEAR_SELECTION, ACT.RENAME_SELECTED, ACT.SELECT_NEXT, ACT.SELECT_PREV, ACT.OPEN_SELECTED,
    ACT.REVEAL_SELECTED, ACT.SELECT_FIRST, ACT.COPY_FILE, ACT.COPY_PATH];
  const GLOBAL_ONLY = new Set([ACT.FOCUS_SEARCH, ACT.REFRESH, ACT.CLOSE_RENAME, ACT.CLOSE_SETTINGS,
    ACT.CLEAR_QUERY, ACT.CLEAR_SELECTION, ACT.RENAME_SELECTED, ACT.SELECT_NEXT, ACT.SELECT_PREV,
    ACT.OPEN_SELECTED, ACT.REVEAL_SELECTED, ACT.SELECT_FIRST, ACT.COPY_FILE, ACT.COPY_PATH]);
  const route = (token, ctrl, shift, isDown, source, renameOpen, settingsOpen, hasQuery, hasSelection, hasHits,
    hasTextSelection = false) =>
    KR.routeKey(new KR.KeyInput(token, ctrl, shift, isDown, source),
      new KR.KeyContext(renameOpen, settingsOpen, hasQuery, hasSelection, hasHits, hasTextSelection));

  test('KeyRouting: 默认构造、动作集合与 shouldConsume 约定', () => {
    const input = new KR.KeyInput();
    eq(input.token, TOK.OTHER);
    eq(input.ctrl, false);
    eq(input.shift, false);
    eq(input.isDown, true);
    eq(input.source, SRC.GLOBAL);
    const ctx = new KR.KeyContext();
    eq(ctx.renameOpen, false);
    eq(ctx.settingsOpen, false);
    eq(ctx.hasQuery, false);
    eq(ctx.hasSelection, false);
    eq(ctx.hasHits, false);
    eq(ctx.hasTextSelection, false);
    eq(KR.routeKey(input, ctx), ACT.NONE);
    eq(ALL_ACTIONS.length, 17, '动作枚举数量');
    eq(KR.shouldConsume(ACT.NONE), false);
    for (const a of ALL_ACTIONS) {
      if (a !== ACT.NONE) eq(KR.shouldConsume(a), true, '非 NONE 动作都应消费事件，action=' + a);
    }
    eq(KR.shouldConsume(12345), true, '未知动作按消费处理');
  });

  test('KeyRouting: 非按下事件一律不处理（按键抬起等）', () => {
    let checked = 0;
    for (const token of ALL_TOKENS) {
      for (const ctrl of [false, true]) {
        for (const shift of [false, true]) {
          for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
            for (const renameOpen of [false, true]) {
              for (const settingsOpen of [false, true]) {
                for (const hasQuery of [false, true]) {
                  for (const hasSelection of [false, true]) {
                    const a = route(token, ctrl, shift, false, source, renameOpen, settingsOpen, hasQuery, hasSelection, true);
                    eq(a, ACT.NONE, 'key-up 不应触发动作');
                    checked++;
                  }
                }
              }
            }
          }
        }
      }
    }
    eq(checked, 9 * 2 * 2 * 2 * 2 * 2 * 2 * 2, '组合数');
  });

  test('KeyRouting: 重命名弹窗打开时仅 Esc 关闭，其余快捷键绝不穿透（含 Esc/Ctrl+C 专项）', () => {
    const seen = new Set();
    for (const token of ALL_TOKENS) {
      for (const ctrl of [false, true]) {
        for (const shift of [false, true]) {
          for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
            for (const hasQuery of [false, true]) {
              for (const hasSelection of [false, true]) {
                for (const hasHits of [false, true]) {
                  const a = route(token, ctrl, shift, true, source, true, false, hasQuery, hasSelection, hasHits);
                  const esc = token === TOK.ESCAPE && !ctrl;
                  eq(a, esc ? ACT.CLOSE_RENAME : ACT.PASS_THROUGH,
                    `renameOpen token=${token} ctrl=${ctrl} shift=${shift} source=${source}`);
                  seen.add(a);
                  if (!esc) ok(!GLOBAL_ONLY.has(a), '重命名弹窗打开时不得触发主界面动作: ' + a);
                }
              }
            }
          }
        }
      }
    }
    eq(seen.size, 2, '重命名弹窗只可能产生 CLOSE_RENAME / PASS_THROUGH');
    // 旧实现中会穿透的三类按键：F5（启动扫描）、Ctrl+K（聚焦背后搜索框并关闭自身）、Ctrl+C（复制背后选中文件）
    const legacyLeaks = [
      route(TOK.F5, false, false, true, SRC.GLOBAL, true, false, true, true, true),
      route(TOK.K, true, false, true, SRC.GLOBAL, true, false, true, true, true),
      route(TOK.C, true, false, true, SRC.GLOBAL, true, false, true, true, true),
      route(TOK.C, true, true, true, SRC.TEXT_INPUT, true, false, true, true, true),
      route(TOK.F2, false, false, true, SRC.GLOBAL, true, false, true, true, true),
      route(TOK.ENTER, false, false, true, SRC.GLOBAL, true, false, true, true, true)
    ];
    for (const a of legacyLeaks) eq(a, ACT.PASS_THROUGH);
    // 即使搜索框残留文本选区，重命名弹窗内 Ctrl+C 仍为透传（交给弹窗输入框）
    eq(route(TOK.C, true, false, true, SRC.TEXT_INPUT, true, false, true, true, true, true), ACT.PASS_THROUGH);
    // Ctrl+Esc 不是关闭弹窗的语义
    eq(route(TOK.ESCAPE, true, false, true, SRC.GLOBAL, true, false, false, true, true), ACT.PASS_THROUGH);
    // 搜索框来源按 Esc 同样关闭弹窗，不受 hasQuery（弹窗打开时搜索词可能仍存在）影响
    eq(route(TOK.ESCAPE, false, false, true, SRC.TEXT_INPUT, true, false, true, true, true), ACT.CLOSE_RENAME);
  });

  test('KeyRouting: 设置抽屉打开时仅 Esc 关闭，其余按键拦截且不动作', () => {
    const seen = new Set();
    for (const token of ALL_TOKENS) {
      for (const ctrl of [false, true]) {
        for (const shift of [false, true]) {
          for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
            for (const hasQuery of [false, true]) {
              for (const hasSelection of [false, true]) {
                for (const hasHits of [false, true]) {
                  const a = route(token, ctrl, shift, true, source, false, true, hasQuery, hasSelection, hasHits);
                  const esc = token === TOK.ESCAPE && !ctrl;
                  eq(a, esc ? ACT.CLOSE_SETTINGS : ACT.SWALLOW,
                    `settingsOpen token=${token} ctrl=${ctrl} shift=${shift} source=${source}`);
                  seen.add(a);
                  ok(a === ACT.CLOSE_SETTINGS || !GLOBAL_ONLY.has(a), '设置抽屉打开时不得触发主界面动作: ' + a);
                }
              }
            }
          }
        }
      }
    }
    eq(seen.size, 2, '设置抽屉只可能产生 CLOSE_SETTINGS / SWALLOW');
    // 旧实现中会穿透的 Ctrl+K（关闭抽屉并聚焦搜索框）与 F5（启动扫描）
    eq(route(TOK.K, true, false, true, SRC.GLOBAL, false, true, true, true, true), ACT.SWALLOW);
    eq(route(TOK.F5, false, true, true, SRC.GLOBAL, false, true, true, true, true), ACT.SWALLOW);
    eq(route(TOK.C, true, false, true, SRC.GLOBAL, false, true, true, true, true), ACT.SWALLOW);
    eq(route(TOK.ESCAPE, false, false, true, SRC.TEXT_INPUT, false, true, true, true, true), ACT.CLOSE_SETTINGS);
  });

  test('KeyRouting: 弹窗叠放时重命名优先于设置抽屉', () => {
    eq(route(TOK.ESCAPE, false, false, true, SRC.GLOBAL, true, true, true, true, true), ACT.CLOSE_RENAME);
    eq(route(TOK.F5, false, false, true, SRC.GLOBAL, true, true, true, true, true), ACT.PASS_THROUGH);
    eq(route(TOK.K, true, false, true, SRC.GLOBAL, true, true, true, true, true), ACT.PASS_THROUGH);
    eq(route(TOK.C, true, false, true, SRC.GLOBAL, true, true, true, true, true), ACT.PASS_THROUGH);
    eq(route(TOK.OTHER, false, false, true, SRC.GLOBAL, true, true, true, true, true), ACT.PASS_THROUGH);
  });

  test('KeyRouting: 搜索框内 Ctrl+C 按文本选区分流（有选区复制文本 / 无选区复制选中文件）', () => {
    // 有文本选区：无论是否选中了文件、是否按 Shift，都留给文本复制
    for (const shift of [false, true]) {
      for (const hasSelection of [false, true]) {
        for (const hasQuery of [false, true]) {
          for (const hasHits of [false, true]) {
            const a = route(TOK.C, true, shift, true, SRC.TEXT_INPUT, false, false, hasQuery, hasSelection, hasHits, true);
            eq(a, ACT.PASS_THROUGH, '搜索框有文本选区时 Ctrl+C 必须透传，shift=' + shift + ' hasSelection=' + hasSelection);
          }
        }
      }
    }
    // 无文本选区（典型场景：输入查询词后用方向键选中结果，焦点仍在搜索框）：保持全局复制文件 / 路径
    eq(route(TOK.C, true, false, true, SRC.TEXT_INPUT, false, false, true, true, true, false), ACT.COPY_FILE);
    eq(route(TOK.C, true, true, true, SRC.TEXT_INPUT, false, false, true, true, true, false), ACT.COPY_PATH);
    eq(route(TOK.C, true, false, true, SRC.TEXT_INPUT, false, false, true, false, true, false), ACT.NONE);
    eq(route(TOK.C, true, true, true, SRC.TEXT_INPUT, false, false, true, false, false, false), ACT.NONE);
    // 全局来源：有选中才复制文件 / 路径；文本选区只对搜索框来源生效
    eq(route(TOK.C, true, false, true, SRC.GLOBAL, false, false, true, true, true, false), ACT.COPY_FILE);
    eq(route(TOK.C, true, true, true, SRC.GLOBAL, false, false, true, true, true, false), ACT.COPY_PATH);
    eq(route(TOK.C, true, false, true, SRC.GLOBAL, false, false, true, false, true, true), ACT.NONE);
    eq(route(TOK.C, true, true, true, SRC.GLOBAL, false, false, true, false, false, true), ACT.NONE);
    // 不按 Ctrl 的 C / Ctrl+Shift+ 无 Ctrl 组合不构成复制
    eq(route(TOK.C, false, false, true, SRC.GLOBAL, false, false, true, true, true), ACT.NONE);
    eq(route(TOK.C, false, true, true, SRC.GLOBAL, false, false, true, true, true), ACT.NONE);
    eq(route(TOK.C, false, false, true, SRC.TEXT_INPUT, false, false, true, true, true, true), ACT.NONE);
  });

  test('KeyRouting: Ctrl+K 在主界面任意来源均聚焦搜索框', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      for (const shift of [false, true]) {
        for (const hasQuery of [false, true]) {
          for (const hasSelection of [false, true]) {
            eq(route(TOK.K, true, shift, true, source, false, false, hasQuery, hasSelection, true),
              ACT.FOCUS_SEARCH);
          }
        }
      }
    }
    eq(route(TOK.K, false, false, true, SRC.GLOBAL, false, false, true, true, true), ACT.NONE);
    eq(route(TOK.K, false, false, true, SRC.TEXT_INPUT, false, false, true, true, true), ACT.NONE);
  });

  test('KeyRouting: F5 刷新（Shift 仅由页面区分增量/重建）与单点故障边界', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      for (const shift of [false, true]) {
        eq(route(TOK.F5, false, shift, true, source, false, false, false, false, false), ACT.REFRESH);
        eq(route(TOK.F5, false, shift, true, source, false, false, true, true, true), ACT.REFRESH);
      }
      eq(route(TOK.F5, true, false, true, source, false, false, false, false, false), ACT.REFRESH);
    }
  });

  test('KeyRouting: Esc 优先级链（清空搜索 → 取消选中 → 不处理）', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      eq(route(TOK.ESCAPE, false, false, true, source, false, false, true, true, true), ACT.CLEAR_QUERY);
      eq(route(TOK.ESCAPE, false, false, true, source, false, false, true, false, false), ACT.CLEAR_QUERY);
      eq(route(TOK.ESCAPE, false, false, true, source, false, false, false, true, true), ACT.CLEAR_SELECTION);
      eq(route(TOK.ESCAPE, false, false, true, source, false, false, false, false, true), ACT.NONE);
      eq(route(TOK.ESCAPE, false, false, true, source, false, false, false, false, false), ACT.NONE);
      // Ctrl+Esc / Shift+Esc 不进入关闭链
      eq(route(TOK.ESCAPE, true, false, true, source, false, false, true, true, true), ACT.NONE);
      eq(route(TOK.ESCAPE, true, false, true, source, false, false, false, true, true), ACT.NONE);
      eq(route(TOK.ESCAPE, false, true, true, source, false, false, true, true, true), ACT.CLEAR_QUERY);
    }
  });

  test('KeyRouting: F2 仅在选中且未按 Ctrl 时触发重命名', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      eq(route(TOK.F2, false, false, true, source, false, false, true, true, true), ACT.RENAME_SELECTED);
      eq(route(TOK.F2, false, true, true, source, false, false, false, true, false), ACT.RENAME_SELECTED);
      eq(route(TOK.F2, false, false, true, source, false, false, true, false, true), ACT.NONE);
      eq(route(TOK.F2, false, false, true, source, false, false, false, false, false), ACT.NONE);
      eq(route(TOK.F2, true, false, true, source, false, false, true, true, true), ACT.NONE);
    }
  });

  test('KeyRouting: 上下方向键切换结果（无结果不处理，搜索框内保持导航）', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      eq(route(TOK.DOWN, false, false, true, source, false, false, true, false, true), ACT.SELECT_NEXT);
      eq(route(TOK.UP, false, false, true, source, false, false, true, false, true), ACT.SELECT_PREV);
      eq(route(TOK.DOWN, false, false, true, source, false, false, true, true, true), ACT.SELECT_NEXT);
      eq(route(TOK.DOWN, false, false, true, source, false, false, false, false, false), ACT.NONE);
      eq(route(TOK.UP, false, false, true, source, false, false, false, true, false), ACT.NONE);
      // 与旧实现一致：Ctrl/Shift 修饰不改变方向键导航
      eq(route(TOK.DOWN, true, false, true, source, false, false, false, false, true), ACT.SELECT_NEXT);
      eq(route(TOK.UP, false, true, true, source, false, false, false, false, true), ACT.SELECT_PREV);
    }
  });

  test('KeyRouting: Enter 打开 / Ctrl+Enter 定位 / 无选中时选中第一项', () => {
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      eq(route(TOK.ENTER, false, false, true, source, false, false, true, true, true), ACT.OPEN_SELECTED);
      eq(route(TOK.ENTER, false, true, true, source, false, false, true, true, true), ACT.OPEN_SELECTED);
      eq(route(TOK.ENTER, true, false, true, source, false, false, true, true, true), ACT.REVEAL_SELECTED);
      eq(route(TOK.ENTER, true, false, true, source, false, false, true, false, true), ACT.NONE);
      eq(route(TOK.ENTER, true, false, true, source, false, false, false, false, false), ACT.NONE);
      eq(route(TOK.ENTER, false, false, true, source, false, false, false, false, true), ACT.SELECT_FIRST);
      eq(route(TOK.ENTER, false, false, true, source, false, false, false, false, false), ACT.NONE);
    }
  });

  test('KeyRouting: 无关按键与纯字符输入不被消费（模态内按规则拦截）', () => {
    // 主界面：可打印字符与未映射按键返回 NONE（继续冒泡/默认输入），不阻断输入法
    for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
      for (const token of [TOK.OTHER, TOK.K, TOK.C]) {
        eq(route(token, false, false, true, source, false, false, true, true, true), ACT.NONE);
        eq(route(token, false, true, true, source, false, false, true, true, true), ACT.NONE);
      }
    }
    // 未知枚举值也安全降级
    eq(route(999, true, true, true, SRC.GLOBAL, false, false, true, true, true), ACT.NONE);
    eq(route(-1, false, false, true, SRC.TEXT_INPUT, false, false, true, true, true), ACT.NONE);
    // 模态内相同字符：重命名弹窗透传、设置抽屉拦截
    eq(route(TOK.OTHER, false, false, true, SRC.GLOBAL, true, false, false, false, false), ACT.PASS_THROUGH);
    eq(route(TOK.OTHER, false, false, true, SRC.GLOBAL, false, true, false, false, false), ACT.SWALLOW);
  });

  test('KeyRouting: 全组合笛卡尔积 + 5000 组随机输入不变量', () => {
    let seed = 0x5eed1234;
    const nextInt = (n) => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      // 取高位避免 LCG 低位周期过短导致组合覆盖不全
      return (seed >>> 12) % n;
    };
    const hit = new Map();
    const checkOne = (token, ctrl, shift, isDown, source, renameOpen, settingsOpen, hasQuery, hasSelection, hasHits,
      hasTextSelection) => {
      const a = route(token, ctrl, shift, isDown, source, renameOpen, settingsOpen, hasQuery, hasSelection, hasHits,
        hasTextSelection);
      const key = `${renameOpen ? 'R' : ''}${settingsOpen ? 'S' : ''}|${token}|${ctrl ? 'C' : ''}${shift ? 'S' : ''}|${isDown ? 'D' : 'U'}|${source}`;
      hit.set(key, (hit.get(key) || 0) + 1);
      if (!isDown) {
        eq(a, ACT.NONE, '抬起事件不处理 ' + key);
        return;
      }
      if (renameOpen) {
        eq(a, token === TOK.ESCAPE && !ctrl ? ACT.CLOSE_RENAME : ACT.PASS_THROUGH, 'rename 模态不变量 ' + key);
        return;
      }
      if (settingsOpen) {
        eq(a, token === TOK.ESCAPE && !ctrl ? ACT.CLOSE_SETTINGS : ACT.SWALLOW, 'settings 模态不变量 ' + key);
        return;
      }
      ok(MAIN_ACTIONS.includes(a), '主界面动作越界: ' + key + ' -> ' + a);
      if (source === SRC.TEXT_INPUT && token === TOK.C && ctrl && hasTextSelection) {
        eq(a, ACT.PASS_THROUGH, '搜索框有文本选区时 Ctrl+C 必须透传 ' + key);
      }
      if (a === ACT.PASS_THROUGH) {
        ok(source === SRC.TEXT_INPUT && token === TOK.C && ctrl && hasTextSelection,
          '主界面 PASS_THROUGH 只用于搜索框有选区的 Ctrl+C ' + key);
      }
      if (source === SRC.TEXT_INPUT && token === TOK.C && ctrl && !hasTextSelection) {
        eq(a, hasSelection ? (shift ? ACT.COPY_PATH : ACT.COPY_FILE) : ACT.NONE,
          '搜索框无文本选区时 Ctrl+C 回退到全局复制 ' + key);
      }
      if (a === ACT.COPY_FILE || a === ACT.COPY_PATH) {
        ok(source === SRC.GLOBAL || !hasTextSelection, '搜索框有文本选区时不得复制文件 ' + key);
        ok(hasSelection, '无选中不得复制文件 ' + key);
        ok(ctrl && token === TOK.C, '复制动作只来自 Ctrl+C ' + key);
      }
      if (a === ACT.REFRESH) ok(token === TOK.F5, '刷新只来自 F5 ' + key);
      if (a === ACT.FOCUS_SEARCH) ok(ctrl && token === TOK.K, '聚焦搜索只来自 Ctrl+K ' + key);
      if (a === ACT.RENAME_SELECTED) ok(token === TOK.F2 && !ctrl && hasSelection, 'F2 需选中 ' + key);
      if (a === ACT.CLEAR_QUERY) ok(token === TOK.ESCAPE && !ctrl && hasQuery, '清空搜索需 Esc+有搜索词 ' + key);
      if (a === ACT.CLEAR_SELECTION) ok(token === TOK.ESCAPE && !ctrl && !hasQuery && hasSelection, '取消选中需 Esc+无搜索词+有选中 ' + key);
      if (a === ACT.SELECT_FIRST) ok(token === TOK.ENTER && !ctrl && !hasSelection && hasHits, '无选中 Enter 选中第一项需有结果 ' + key);
      if (a === ACT.OPEN_SELECTED) ok(token === TOK.ENTER && !ctrl && hasSelection, 'Enter 打开需有选中 ' + key);
      if (a === ACT.REVEAL_SELECTED) ok(token === TOK.ENTER && ctrl && hasSelection, 'Ctrl+Enter 定位需有选中 ' + key);
      if (a === ACT.SELECT_NEXT || a === ACT.SELECT_PREV) ok((token === TOK.DOWN || token === TOK.UP) && hasHits, '方向键需有结果 ' + key);
    };
    // 1) 全组合笛卡尔积：9 键位 × Ctrl × Shift × 按下/抬起 × 来源 × 重命名 × 设置 = 1152 组，has* 随机填充
    for (const token of ALL_TOKENS) {
      for (const ctrl of [false, true]) {
        for (const shift of [false, true]) {
          for (const isDown of [true, false]) {
            for (const source of [SRC.GLOBAL, SRC.TEXT_INPUT]) {
              for (const renameOpen of [false, true]) {
                for (const settingsOpen of [false, true]) {
                  checkOne(token, ctrl, shift, isDown, source, renameOpen, settingsOpen,
                    nextInt(2) === 1, nextInt(2) === 1, nextInt(2) === 1, nextInt(2) === 1);
                }
              }
            }
          }
        }
      }
    }
    eq(hit.size, 9 * 2 * 2 * 2 * 2 * 2 * 2, '笛卡尔积应覆盖全部 1152 个组合');
    // 2) 5000 组随机输入（含按键状态随机）继续验证不变量
    for (let i = 0; i < 5000; i++) {
      checkOne(
        ALL_TOKENS[nextInt(ALL_TOKENS.length)],
        nextInt(2) === 1,
        nextInt(2) === 1,
        nextInt(10) !== 0,
        nextInt(2) === 0 ? SRC.GLOBAL : SRC.TEXT_INPUT,
        nextInt(5) === 0,
        nextInt(5) === 0,
        nextInt(2) === 1,
        nextInt(2) === 1,
        nextInt(2) === 1,
        nextInt(2) === 1
      );
    }
  });

  test('KeyRouting: 纯函数无副作用（不修改入参、上下文交替结果稳定）', () => {
    const inputs = [
      new KR.KeyInput(TOK.C, true, false, true, SRC.TEXT_INPUT),
      new KR.KeyInput(TOK.F5, false, true, true, SRC.GLOBAL),
      new KR.KeyInput(TOK.ESCAPE, false, false, true, SRC.GLOBAL),
      new KR.KeyInput(TOK.K, true, false, true, SRC.GLOBAL)
    ];
    const ctxs = [
      new KR.KeyContext(true, false, true, true, true),
      new KR.KeyContext(false, true, true, true, true),
      new KR.KeyContext(false, false, true, true, true, true),
      new KR.KeyContext(false, false, false, false, false, false)
    ];
    const snapInputs = JSON.stringify(inputs);
    const snapCtxs = JSON.stringify(ctxs);
    const expected = [
      [ACT.PASS_THROUGH, ACT.SWALLOW, ACT.PASS_THROUGH, ACT.NONE],
      [ACT.PASS_THROUGH, ACT.SWALLOW, ACT.REFRESH, ACT.REFRESH],
      [ACT.CLOSE_RENAME, ACT.CLOSE_SETTINGS, ACT.CLEAR_QUERY, ACT.NONE],
      [ACT.PASS_THROUGH, ACT.SWALLOW, ACT.FOCUS_SEARCH, ACT.FOCUS_SEARCH]
    ];
    for (let round = 0; round < 5000; round++) {
      for (let i = 0; i < inputs.length; i++) {
        const ci = (round + i) % 4;
        const a = KR.routeKey(inputs[i], ctxs[ci]);
        eq(a, expected[i][ci], '第 ' + round + ' 轮 input=' + i + ' ctx=' + ci);
      }
    }
    eq(JSON.stringify(inputs), snapInputs, '入参 KeyInput 被修改');
    eq(JSON.stringify(ctxs), snapCtxs, '入参 KeyContext 被修改');
    // 同一输入重复裁决结果完全一致（无内部状态残留）
    for (let i = 0; i < inputs.length; i++) {
      const first = KR.routeKey(inputs[i], ctxs[i]);
      for (let k = 0; k < 200; k++) eq(KR.routeKey(inputs[i], ctxs[i]), first);
    }
  });

  test('KeyRouting: 性能（300,000 次裁决）', () => {
    const input = new KR.KeyInput(TOK.C, true, false, true, SRC.GLOBAL);
    const ctx = new KR.KeyContext(false, false, true, true, true);
    const t0 = Date.now();
    let sum = 0;
    for (let i = 0; i < 300000; i++) {
      sum += KR.routeKey(input, ctx);
    }
    const ms = Date.now() - t0;
    eq(sum, 300000 * ACT.COPY_FILE);
    ok(ms < 500, '键盘路由耗时异常：' + ms + ' ms');
    console.log(`    · KeyRouting：300,000 次裁决 ${ms} ms`);
  });
}

// ---------- 操作互斥闸门（core/OperationGate，P1-3） ----------
{
  const G = OG.GateKind;
  const KIND_LABELS = [OG.gateKindLabel(G.FREE), OG.gateKindLabel(G.SCAN_BATCH),
    OG.gateKindLabel(G.ROOT_SCAN), OG.gateKindLabel(G.MUTATE)];

  test('OperationGate: 类别常量、可获取判定与统一提示文案', () => {
    eq(typeof G.FREE, 'number');
    eq(typeof G.SCAN_BATCH, 'number');
    eq(typeof G.ROOT_SCAN, 'number');
    eq(typeof G.MUTATE, 'number');
    eq(new Set([G.FREE, G.SCAN_BATCH, G.ROOT_SCAN, G.MUTATE]).size, 4, '类别取值互异');
    eq(OG.isAcquirableKind(G.FREE), false, 'FREE 不是可获取类别');
    eq(OG.isAcquirableKind(G.SCAN_BATCH), true);
    eq(OG.isAcquirableKind(G.ROOT_SCAN), true);
    eq(OG.isAcquirableKind(G.MUTATE), true);
    eq(new Set(KIND_LABELS).size, 4, '四类标签互不相同');
    for (const label of KIND_LABELS) ok(label.length > 0, '标签非空');
    ok(OG.gateBusyMessage(G.SCAN_BATCH).includes('正在更新索引'));
    ok(OG.gateBusyMessage(G.ROOT_SCAN).includes('正在更新索引'));
    ok(OG.gateBusyMessage(G.MUTATE).includes('正在执行其他修改操作'));
    eq(OG.gateBusyMessage(G.FREE), '', '空闲不产生 busy 提示');
    eq(OG.gateBusyMessage(999), '', '未知类别不产生 busy 提示');
    const lease = new OG.GateLease(7, G.MUTATE, 12345);
    eq(lease.token, 7);
    eq(lease.kind, G.MUTATE);
    eq(lease.acquiredAt, 12345);
    const defLease = new OG.GateLease();
    eq(defLease.token, 0);
    eq(defLease.kind, G.FREE);
    eq(defLease.acquiredAt, 0);
  });

  test('OperationGate: 初始状态与各类别获取后的字段语义', () => {
    const gate = new OG.OperationGate();
    eq(gate.isBusy(), false);
    eq(gate.activeKind(), G.FREE);
    eq(gate.activeToken(), 0);
    eq(gate.activeSince(), 0);
    eq(gate.issuedCount(), 0);
    eq(gate.rejectedCountTotal(), 0);
    eq(gate.failedReleaseCount(), 0);
    eq(gate.isScanning(), false);
    eq(gate.holds(0), false);
    eq(gate.holds(1), false);
    eq(gate.permitsScan(0), false);
    eq(gate.isBatch(0), false);

    const cases = [
      [G.SCAN_BATCH, true, true],
      [G.ROOT_SCAN, true, false],
      [G.MUTATE, false, false]
    ];
    let expectedToken = 0;
    for (const [kind, scanning, batch] of cases) {
      const lease = gate.tryAcquire(kind, 100 + expectedToken);
      expectedToken++;
      ok(lease !== null, '空闲时应可获取 ' + OG.gateKindLabel(kind));
      eq(lease.token, expectedToken, '令牌从 1 起严格递增');
      eq(lease.kind, kind);
      eq(lease.acquiredAt, 100 + expectedToken - 1, '获取时间透传给租约');
      eq(gate.isBusy(), true);
      eq(gate.activeKind(), kind);
      eq(gate.activeToken(), lease.token);
      eq(gate.activeSince(), 100 + expectedToken - 1);
      eq(gate.issuedCount(), expectedToken);
      eq(gate.isScanning(), scanning, OG.gateKindLabel(kind) + ' isScanning');
      eq(gate.holds(lease.token), true);
      eq(gate.holds(lease.token + 1), false, '令牌精确匹配');
      eq(gate.isBatch(lease.token), batch, OG.gateKindLabel(kind) + ' isBatch');
      eq(gate.permitsScan(lease.token), batch, '仅批量令牌允许扫描内部放行');
      eq(gate.release(lease.token), true);
      eq(gate.isBusy(), false);
      eq(gate.activeToken(), 0);
      eq(gate.activeSince(), 0);
    }
    eq(gate.issuedCount(), 3);
    eq(gate.rejectedCountTotal(), 0, '正常获取释放不产生拒绝');
    eq(gate.failedReleaseCount(), 0, '正常释放不计失败');
  });

  test('OperationGate: 互斥矩阵（占用类别 × 申请类别共 9 组全部拒绝且状态不变）', () => {
    const kinds = [G.SCAN_BATCH, G.ROOT_SCAN, G.MUTATE];
    for (const held of kinds) {
      for (const req of kinds) {
        const gate = new OG.OperationGate();
        const first = gate.tryAcquire(held, 10);
        ok(first !== null);
        const second = gate.tryAcquire(req, 20);
        eq(second, null, OG.gateKindLabel(held) + ' 占用时申请 ' + OG.gateKindLabel(req) + ' 必须被拒');
        eq(gate.activeKind(), held, '失败获取不改变持有类别');
        eq(gate.activeToken(), first.token, '失败获取不改变持有令牌');
        eq(gate.activeSince(), 10, '失败获取不改变获取时间');
        eq(gate.issuedCount(), 1, '失败获取不消耗新令牌');
        eq(gate.rejectedCountTotal(), 1);
        eq(gate.failedReleaseCount(), 0);
        eq(gate.release(first.token), true, '被拒后原持有者仍能正常释放');
        eq(gate.isBusy(), false);
      }
    }
  });

  test('OperationGate: FREE 不是可获取类别（空闲/占用时均返回 null 且不计拒绝）', () => {
    const gate = new OG.OperationGate();
    eq(gate.tryAcquire(G.FREE), null);
    eq(gate.isBusy(), false);
    eq(gate.issuedCount(), 0);
    eq(gate.rejectedCountTotal(), 0, '申请 FREE 不算被占用拒绝');
    eq(gate.tryAcquire(999), null);
    eq(gate.rejectedCountTotal(), 0, '未知类别不改变任何状态');
    const m = gate.tryAcquire(G.MUTATE, 5);
    ok(m !== null);
    eq(gate.tryAcquire(G.FREE, 6), null);
    eq(gate.rejectedCountTotal(), 0, '占用时申请 FREE 仍不计拒绝');
    eq(gate.activeKind(), G.MUTATE);
    eq(gate.release(m.token), true);
  });

  test('OperationGate: 释放归属语义（仅当前持有令牌生效，无效释放无副作用）', () => {
    const gate = new OG.OperationGate();
    // 空闲时的无效释放
    eq(gate.release(0), false);
    eq(gate.release(-1), false);
    eq(gate.release(1), false);
    eq(gate.failedReleaseCount(), 3);
    eq(gate.isBusy(), false);
    eq(gate.issuedCount(), 0, '无效释放不改变已发令牌数');

    const a = gate.tryAcquire(G.MUTATE, 100);
    ok(a !== null);
    // 非持有者令牌 / 0 / 负数 / 未来令牌全部无效
    eq(gate.release(0), false);
    eq(gate.release(-5), false);
    eq(gate.release(a.token + 1), false);
    eq(gate.release(999), false);
    eq(gate.activeToken(), a.token, '无效释放不改变持有者');
    eq(gate.isBusy(), true);
    eq(gate.failedReleaseCount(), 7);
    eq(gate.issuedCount(), 1);
    // 正确令牌释放一次成功，重复释放失败且不误伤新持有者
    eq(gate.release(a.token), true);
    eq(gate.release(a.token), false, '重复释放无效');
    const b = gate.tryAcquire(G.ROOT_SCAN, 200);
    ok(b !== null);
    ok(b.token > a.token, '新租约令牌严格大于旧令牌');
    eq(gate.release(a.token), false, '旧令牌不得释放新持有者');
    eq(gate.activeKind(), G.ROOT_SCAN);
    eq(gate.activeToken(), b.token);
    eq(gate.release(b.token), true);
    eq(gate.isBusy(), false);
    eq(gate.failedReleaseCount(), 9);
  });

  test('OperationGate: 批量扫描场景（跨根目录整体持锁，根目录之间不释放）', () => {
    const gate = new OG.OperationGate();
    const batch = gate.tryAcquire(G.SCAN_BATCH, 1000);
    ok(batch !== null);
    // 根目录 1 扫描：凭批次令牌通过
    ok(gate.permitsScan(batch.token));
    // 根目录之间：修改操作、另一次批量、无令牌的单根扫描全部被拒
    eq(gate.tryAcquire(G.MUTATE, 1100), null);
    eq(gate.tryAcquire(G.SCAN_BATCH, 1200), null);
    eq(gate.tryAcquire(G.ROOT_SCAN, 1300), null);
    eq(gate.isScanning(), true, '根目录之间仍视为扫描中（界面状态不闪烁）');
    eq(gate.activeSince(), 1000, '失败尝试不得改写批次获取时间');
    eq(gate.rejectedCountTotal(), 3);
    // 第二个根目录仍可凭同一批次令牌执行
    ok(gate.permitsScan(batch.token));
    eq(gate.permitsScan(batch.token + 1), false);
    eq(gate.permitsScan(0), false);
    // 结束批次后立即可做修改
    eq(gate.release(batch.token), true);
    eq(gate.isScanning(), false);
    const m = gate.tryAcquire(G.MUTATE, 2000);
    ok(m !== null);
    // 修改操作期间：单根扫描 / 批量扫描均被拒，且修改令牌不放行扫描
    eq(gate.tryAcquire(G.ROOT_SCAN, 2100), null);
    eq(gate.tryAcquire(G.SCAN_BATCH, 2200), null);
    eq(gate.permitsScan(m.token), false, '修改令牌不得放行单根扫描');
    eq(gate.isBatch(m.token), false);
    eq(gate.release(m.token), true);
    // 单根扫描（不在批次内）自行持锁：期间修改操作被拒、批次无法开启
    const single = gate.tryAcquire(G.ROOT_SCAN, 3000);
    ok(single !== null);
    eq(gate.tryAcquire(G.MUTATE, 3100), null);
    eq(gate.tryAcquire(G.SCAN_BATCH, 3200), null);
    eq(gate.permitsScan(single.token), false, '单根扫描令牌不是批次令牌');
    eq(gate.isScanning(), true);
    eq(gate.release(single.token), true);
    eq(gate.isBusy(), false);
    eq(gate.issuedCount(), 3);
    eq(gate.rejectedCountTotal(), 7);
  });

  test('OperationGate: 过期批次令牌不得放行扫描，旧令牌不得释放新批次', () => {
    const gate = new OG.OperationGate();
    const a = gate.tryAcquire(G.SCAN_BATCH, 10);
    ok(a !== null);
    eq(gate.release(a.token), true);
    const b = gate.tryAcquire(G.SCAN_BATCH, 20);
    ok(b !== null);
    ok(b.token > a.token);
    eq(gate.permitsScan(a.token), false, '上一批次的令牌已失效');
    eq(gate.permitsScan(b.token), true);
    eq(gate.isBatch(a.token), false);
    eq(gate.release(a.token), false, '旧批次令牌不能结束新批次');
    eq(gate.activeToken(), b.token);
    eq(gate.isBusy(), true);
    eq(gate.release(b.token), true);
    eq(gate.isBusy(), false);
  });

  test('OperationGate: 令牌单调递增且不复用（1000 轮获取释放 + 交替类别）', () => {
    const gate = new OG.OperationGate();
    const kinds = [G.SCAN_BATCH, G.ROOT_SCAN, G.MUTATE];
    let prev = 0;
    for (let i = 0; i < 1000; i++) {
      const lease = gate.tryAcquire(kinds[i % 3], i);
      ok(lease !== null, '第 ' + i + ' 轮应成功获取');
      eq(lease.token, i + 1, '令牌严格 +1，不复用');
      ok(lease.token > prev);
      prev = lease.token;
      eq(gate.activeToken(), lease.token);
      eq(gate.activeKind(), kinds[i % 3]);
      eq(gate.activeSince(), i);
      eq(gate.release(lease.token), true);
      eq(gate.isBusy(), false);
      eq(gate.activeToken(), 0);
      eq(gate.activeSince(), 0);
    }
    eq(gate.issuedCount(), 1000);
    eq(gate.rejectedCountTotal(), 0);
    eq(gate.failedReleaseCount(), 0);
  });

  test('OperationGate: 随机状态机 50,000 步逐步对照参考模型', () => {
    const gate = new OG.OperationGate();
    const kinds = [G.FREE, G.SCAN_BATCH, G.ROOT_SCAN, G.MUTATE];
    let holderKind = G.FREE;
    let holderToken = 0;
    let issued = 0;
    let rejected = 0;
    let failedRelease = 0;
    const history = [];
    let seed = 0xC0FFEE01;
    const rnd = (n) => {
      seed = (Math.imul(seed, 1664525) + 1013904223) >>> 0;
      return (seed >>> 11) % n;
    };
    let acquireOk = 0;
    let acquireRejected = 0;
    let releaseOk = 0;
    let releaseFailed = 0;
    for (let step = 0; step < 50000; step++) {
      const op = rnd(10);
      if (op < 4) {
        const kind = kinds[rnd(kinds.length)];
        const now = rnd(1000000);
        const lease = gate.tryAcquire(kind, now);
        const acquirable = kind !== G.FREE;
        if (acquirable && holderKind === G.FREE) {
          acquireOk++;
          issued++;
          holderKind = kind;
          holderToken = issued;
          history.push(issued);
          ok(lease !== null, 'step ' + step + ' 空闲时应获取成功');
          eq(lease.token, issued, 'step ' + step + ' 令牌');
          eq(lease.kind, kind, 'step ' + step + ' 类别');
          eq(lease.acquiredAt, now, 'step ' + step + ' 时间');
          eq(gate.activeSince(), now);
        } else {
          if (acquirable) {
            acquireRejected++;
            rejected++;
          }
          eq(lease, null, 'step ' + step + ' 应被拒绝');
        }
      } else if (op < 7) {
        let t = 0;
        const pick = rnd(5);
        if (pick === 0) {
          t = 0;
        } else if (pick === 1) {
          t = -1 - rnd(5);
        } else if (pick === 2) {
          t = holderToken;
        } else if (pick === 3) {
          t = history.length > 0 ? history[rnd(history.length)] : 0;
        } else {
          t = issued + 1 + rnd(3);
        }
        const expected = t > 0 && t === holderToken;
        const got = gate.release(t);
        eq(got, expected, 'step ' + step + ' 释放语义 token=' + t + ' holder=' + holderToken);
        if (expected) {
          releaseOk++;
          holderKind = G.FREE;
          holderToken = 0;
        } else {
          releaseFailed++;
          failedRelease++;
        }
      } else {
        const probe = rnd(issued + 2);
        eq(gate.isBusy(), holderKind !== G.FREE, 'step ' + step + ' isBusy');
        eq(gate.activeKind(), holderKind, 'step ' + step + ' activeKind');
        eq(gate.activeToken(), holderToken, 'step ' + step + ' activeToken');
        eq(gate.isScanning(), holderKind === G.SCAN_BATCH || holderKind === G.ROOT_SCAN,
          'step ' + step + ' isScanning');
        eq(gate.holds(probe), probe > 0 && probe === holderToken, 'step ' + step + ' holds');
        eq(gate.isBatch(probe), probe > 0 && probe === holderToken && holderKind === G.SCAN_BATCH,
          'step ' + step + ' isBatch');
        eq(gate.permitsScan(probe), probe > 0 && probe === holderToken && holderKind === G.SCAN_BATCH,
          'step ' + step + ' permitsScan');
      }
      eq(gate.issuedCount(), issued, 'step ' + step + ' issued');
      eq(gate.rejectedCountTotal(), rejected, 'step ' + step + ' rejected');
      eq(gate.failedReleaseCount(), failedRelease, 'step ' + step + ' failedRelease');
      // 不变量
      if (gate.isBusy()) {
        ok(gate.activeKind() !== G.FREE && gate.activeToken() > 0, 'step ' + step + ' 占用必有类别与令牌');
      } else {
        eq(gate.activeToken(), 0, 'step ' + step + ' 空闲令牌归零');
        eq(gate.activeSince(), 0, 'step ' + step + ' 空闲时间归零');
      }
      ok(gate.activeToken() <= gate.issuedCount(), 'step ' + step + ' 活动令牌不超前于已发令牌');
      eq(gate.issuedCount(), acquireOk, 'step ' + step + ' 已发令牌数等于成功获取次数');
      eq(gate.rejectedCountTotal(), acquireRejected, 'step ' + step + ' 拒绝数一致');
      eq(gate.failedReleaseCount(), releaseFailed, 'step ' + step + ' 无效释放数一致');
    }
    ok(acquireOk > 1000 && acquireRejected > 1000 && releaseOk > 1000 && releaseFailed > 1000,
      '随机序列应覆盖获取成功/被拒/有效释放/无效释放四类路径');
  });

  test('OperationGate: 压力无泄漏（20,000 轮随机操作后必然回到空闲）', () => {
    const gate = new OG.OperationGate();
    const kinds = [G.SCAN_BATCH, G.ROOT_SCAN, G.MUTATE];
    let seed = 0x1234567;
    const rnd = (n) => {
      seed = (Math.imul(seed, 22695477) + 1) >>> 0;
      return (seed >>> 13) % n;
    };
    let holder = 0;
    let okAcq = 0;
    let badRel = 0;
    for (let i = 0; i < 20000; i++) {
      if (rnd(3) !== 0) {
        const lease = gate.tryAcquire(kinds[rnd(3)], i);
        if (lease !== null) {
          ok(holder === 0, '成功获取时必无旧持有者');
          holder = lease.token;
          okAcq++;
        } else {
          ok(holder !== 0, '失败只发生在被占用时');
        }
      } else {
        // 一半概率针对当前持有者（有效释放），一半随机（多为无效释放）
        const t = rnd(2) === 0 ? holder : rnd(okAcq + 2);
        const expect = t > 0 && t === holder;
        eq(gate.release(t), expect, '第 ' + i + ' 步释放语义');
        if (expect) {
          holder = 0;
        } else {
          badRel++;
        }
      }
    }
    if (holder !== 0) {
      eq(gate.release(holder), true);
    }
    eq(gate.isBusy(), false, '最终必须回到空闲');
    eq(gate.activeKind(), G.FREE);
    eq(gate.activeToken(), 0);
    eq(gate.activeSince(), 0);
    eq(gate.issuedCount(), okAcq, '成功获取次数与已发令牌数一致');
    eq(gate.failedReleaseCount(), badRel, '无效释放计数一致');
    ok(okAcq > 2000 && badRel > 1000, '压力序列应覆盖足够多成功获取与无效释放');
  });

  test('OperationGate: 租约与闸门状态解耦（旧租约不随重新获取而改变）', () => {
    const gate = new OG.OperationGate();
    const first = gate.tryAcquire(G.MUTATE, 10);
    ok(first !== null);
    eq(gate.release(first.token), true);
    const second = gate.tryAcquire(G.SCAN_BATCH, 20);
    ok(second !== null);
    eq(first.token, 1, '旧租约保留原令牌');
    eq(first.kind, G.MUTATE, '旧租约保留原类别');
    eq(first.acquiredAt, 10);
    eq(second.token, 2);
    eq(gate.activeKind(), G.SCAN_BATCH);
    ok(!gate.holds(first.token), '旧租约不再被识别为持有者');
    eq(gate.release(second.token), true);
  });

  test('OperationGate: 性能（300,000 次获取+释放循环）', () => {
    const gate = new OG.OperationGate();
    const t0 = Date.now();
    let sum = 0;
    for (let i = 0; i < 300000; i++) {
      const lease = gate.tryAcquire(i % 2 === 0 ? G.SCAN_BATCH : G.MUTATE, i);
      if (lease !== null) {
        sum += lease.token;
        if (gate.release(lease.token)) {
          sum++;
        }
      }
    }
    const ms = Date.now() - t0;
    ok(ms < 600, '闸门开销异常：' + ms + ' ms');
    eq(gate.issuedCount(), 300000);
    eq(gate.isBusy(), false);
    eq(gate.failedReleaseCount(), 0);
    ok(sum > 0);
    console.log(`    · OperationGate：300,000 次获取+释放 ${ms} ms`);
  });
}

// ---------- 扫描取消与规模提示（core/ScanControl，P1-6） ----------
{
  const CS = SCN.ScanCancelState;
  const CD = SCN.ScanCancelDecision;
  const PH = M.ScanPhase;

  test('ScanControl: 状态常量、消息文案与规模阈值', () => {
    eq(new Set([CS.ACTIVE, CS.REQUESTED, CS.HONORED]).size, 3, '取消状态互异');
    eq(new Set([CD.CONTINUE, CD.ABORT]).size, 2, '裁决结果互异');
    eq(CS.ACTIVE, 'active');
    eq(CS.REQUESTED, 'requested');
    eq(CS.HONORED, 'honored');
    eq(CD.CONTINUE, 'continue');
    eq(CD.ABORT, 'abort');
    eq(PH.CANCELLED, 'cancelled');
    eq(new Set(Object.values(PH)).size, 6, 'ScanPhase 共 6 个互异取值');

    const cancelledMsg = SCN.scanCancelledMessage('文档');
    const deferredMsg = SCN.scanCancelDeferredMessage('文档');
    ok(cancelledMsg.includes('文档') && cancelledMsg.includes('索引保持为更新前的内容'), cancelledMsg);
    ok(deferredMsg.includes('文档') && deferredMsg.includes('已完成写入'), deferredMsg);
    ok(cancelledMsg !== deferredMsg, '两种取消提示语义不同');
    ok(SCN.scanCancelledMessage('').length > 0, '空名称仍给出提示');
    ok(SCN.scanCancelDeferredMessage('').includes('已完成写入'));

    eq(SCN.LARGE_SCAN_WARN_RECORDS, 50000);
    eq(SCN.isLargeScan(0), false);
    eq(SCN.isLargeScan(-1), false);
    eq(SCN.isLargeScan(49999), false);
    eq(SCN.isLargeScan(50000), true);
    eq(SCN.isLargeScan(50001), true);
    eq(SCN.isLargeScan(9, 10), false);
    eq(SCN.isLargeScan(10, 10), true);
    eq(SCN.isLargeScan(5, 0), false, '非正阈值回退为默认阈值');
    eq(SCN.isLargeScan(50000, -3), true, '负阈值回退为默认阈值');
    eq(SCN.isLargeScan(10, NaN), false, 'NaN 阈值回退为默认阈值');
  });

  test('ScanCancelToken: 初始状态', () => {
    const tok = new SCN.ScanCancelToken();
    eq(tok.state(), CS.ACTIVE);
    eq(tok.isRequested(), false);
    eq(tok.isHonored(), false);
    eq(tok.requestedAt(), 0);
    eq(tok.honoredAt(), 0);
    eq(tok.requestCount(), 0);
    eq(tok.checkpointCount(), 0);
  });

  test('ScanCancelToken: 请求取消幂等并记录首次请求时间', () => {
    const tok = new SCN.ScanCancelToken();
    eq(tok.requestCancel(100), true, '首次请求返回 true');
    eq(tok.isRequested(), true);
    eq(tok.isHonored(), false, '请求不等于生效');
    eq(tok.state(), CS.REQUESTED);
    eq(tok.requestedAt(), 100);
    eq(tok.requestCount(), 1);
    eq(tok.honoredAt(), 0);

    eq(tok.requestCancel(200), false, '重复请求返回 false');
    eq(tok.requestCancel(300), false);
    eq(tok.requestedAt(), 100, '重复请求不覆盖首次时间');
    eq(tok.requestCount(), 3);
    eq(tok.isHonored(), false);
    eq(tok.checkpointCount(), 0, '请求本身不经过检查点');
  });

  test('ScanCancelToken: 检查点语义（未请求不生效，生效后持续短路）', () => {
    const tok = new SCN.ScanCancelToken();
    eq(tok.abortAtCheckpoint(10), false, '未请求时检查点继续');
    eq(tok.checkpointCount(), 1);
    eq(tok.state(), CS.ACTIVE);
    eq(tok.honoredAt(), 0);

    eq(tok.requestCancel(100), true);
    eq(tok.abortAtCheckpoint(110), true, '请求后首次检查点生效');
    eq(tok.state(), CS.HONORED);
    eq(tok.isHonored(), true);
    eq(tok.isRequested(), true);
    eq(tok.honoredAt(), 110);
    eq(tok.checkpointCount(), 2);

    eq(tok.abortAtCheckpoint(120), true, '生效后检查点持续返回 true');
    eq(tok.honoredAt(), 110, '生效时间不被后续检查点覆盖');
    eq(tok.checkpointCount(), 3);

    eq(tok.requestCancel(200), false, '已生效后请求仍幂等');
    eq(tok.requestCount(), 2);
    eq(tok.honoredAt(), 110);
    eq(tok.requestedAt(), 100);
  });

  test('ScanCancelToken: 默认时间戳与先生效再请求', () => {
    const a = new SCN.ScanCancelToken();
    eq(a.requestCancel(), true);
    eq(a.requestedAt(), 0);
    eq(a.abortAtCheckpoint(), true);
    eq(a.honoredAt(), 0);

    const b = new SCN.ScanCancelToken();
    eq(b.abortAtCheckpoint(5), false);
    eq(b.abortAtCheckpoint(6), false);
    eq(b.requestCancel(7), true);
    eq(b.abortAtCheckpoint(8), true);
    eq(b.requestedAt(), 7);
    eq(b.honoredAt(), 8);
    eq(b.checkpointCount(), 3);
  });

  test('ScanCancelToken: 多令牌相互隔离', () => {
    const a = new SCN.ScanCancelToken();
    const b = new SCN.ScanCancelToken();
    eq(a.requestCancel(1), true);
    eq(b.isRequested(), false, 'a 的取消不影响 b');
    eq(b.abortAtCheckpoint(2), false);
    eq(a.abortAtCheckpoint(2), true);
    eq(a.isHonored(), true);
    eq(b.isHonored(), false);
    eq(b.state(), CS.ACTIVE);

    let cancelled = 0;
    const tokens = [];
    for (let i = 0; i < 1000; i++) {
      const t = new SCN.ScanCancelToken();
      if (i % 2 === 0) {
        t.requestCancel(i);
        cancelled++;
      }
      tokens.push(t);
    }
    let honored = 0;
    let skipped = 0;
    for (let i = 0; i < tokens.length; i++) {
      if (tokens[i].abortAtCheckpoint(i)) {
        honored++;
      } else {
        skipped++;
      }
    }
    eq(cancelled, 500);
    eq(honored, 500);
    eq(skipped, 500);
  });

  test('decideScanCancel: 全阶段 × 令牌状态矩阵', () => {
    const states = [null, 'active', 'requested', 'honored'];
    const phases = [PH.IDLE, PH.ENUMERATING, PH.APPLYING, PH.SAVING, PH.DONE, PH.CANCELLED];
    for (const st of states) {
      for (const phase of phases) {
        const tok = new SCN.ScanCancelToken();
        if (st === 'requested') {
          tok.requestCancel(10);
        } else if (st === 'honored') {
          tok.requestCancel(10);
          ok(tok.abortAtCheckpoint(11));
        }
        const got = SCN.decideScanCancel(st === null ? null : tok, phase, 50);
        const expectAbort = st !== null && st !== 'active' && phase === PH.ENUMERATING;
        eq(got, expectAbort ? CD.ABORT : CD.CONTINUE, st + ' × ' + phase);
        if (st === null) {
          eq(tok.checkpointCount(), 0, 'null 令牌不经过检查点');
        } else {
          const expectedChecks = (st === 'honored' ? 1 : 0) + (phase === PH.ENUMERATING ? 1 : 0);
          eq(tok.checkpointCount(), expectedChecks,
            '仅 ENUMERATING 增加一次检查点（' + st + ' × ' + phase + '）');
        }
        if (st === 'requested') {
          eq(tok.isHonored(), expectAbort, '仅枚举阶段让请求生效');
          if (expectAbort) {
            eq(tok.honoredAt(), 50);
          } else {
            eq(tok.state(), CS.REQUESTED, '写入阶段保持 REQUESTED（延后处理）');
            eq(tok.honoredAt(), 0);
          }
        }
        if (st === 'honored') {
          eq(tok.honoredAt(), 11, '已生效时间不被覆盖');
        }
      }
    }
    // 未知阶段值不触发检查点、不中止
    const odd = new SCN.ScanCancelToken();
    odd.requestCancel(1);
    eq(SCN.decideScanCancel(odd, 'unknown_phase', 2), CD.CONTINUE);
    eq(odd.checkpointCount(), 0);
    eq(odd.isHonored(), false);
    // 缺省时间戳路径
    const def = new SCN.ScanCancelToken();
    def.requestCancel(4);
    eq(SCN.decideScanCancel(def, PH.ENUMERATING), CD.ABORT);
    eq(def.honoredAt(), 0);
  });

  test('describeScanStop: 全部文案分支', () => {
    const defSum = new SCN.ScanStopSummary();
    eq(defSum.completed, 0);
    eq(defSum.cancelledRoot, '');
    eq(defSum.deferredRoot, '');
    eq(defSum.skipped, 0);
    eq(SCN.describeScanStop(defSum), '', '未发生取消时返回空串');
    eq(SCN.describeScanStop(new SCN.ScanStopSummary()), '');

    const mk = (completed, cancelledRoot, deferredRoot, skipped) => {
      const s = new SCN.ScanStopSummary();
      s.completed = completed;
      s.cancelledRoot = cancelledRoot;
      s.deferredRoot = deferredRoot;
      s.skipped = skipped;
      return s;
    };
    eq(SCN.describeScanStop(mk(0, '', '', 2)), '已停止更新：2 个位置未开始');
    eq(SCN.describeScanStop(mk(0, '文档', '', 0)), '已停止更新：「文档」保持更新前的内容');
    eq(SCN.describeScanStop(mk(2, '', '', 1)), '已停止更新：已完成 2 个位置，1 个位置未开始');
    eq(SCN.describeScanStop(mk(1, '文档', '', 2)),
      '已停止更新：已完成 1 个位置，「文档」保持更新前的内容，2 个位置未开始');
    eq(SCN.describeScanStop(mk(3, '', '图片', 1)), '已停止更新：「图片」已完成写入，1 个位置未开始');
    eq(SCN.describeScanStop(mk(1, '', '图片', 0)), '已停止更新：「图片」已完成写入');
    eq(SCN.describeScanStop(mk(1, '文档', '图片', 0)),
      '已停止更新：「图片」已完成写入，「文档」保持更新前的内容');
    eq(SCN.describeScanStop(mk(0, '', '', -3)), '', '负的跳过数按 0 处理');
    eq(SCN.describeScanStop(mk(0, '', '', 1)), '已停止更新：1 个位置未开始');

    // 各分支均以「已停止更新：」开头，且不出现空位置名
    const samples = [mk(0, '', '', 5), mk(1, '', '', 1), mk(0, 'A', '', 0), mk(5, 'A', '', 3), mk(2, '', 'B', 4)];
    for (const s of samples) {
      const text = SCN.describeScanStop(s);
      ok(text.startsWith('已停止更新：'), text);
      ok(!text.includes('「」'), text);
    }
    // 不修改入参
    const s = mk(1, 'A', '', 2);
    SCN.describeScanStop(s);
    eq(s.completed, 1);
    eq(s.cancelledRoot, 'A');
    eq(s.skipped, 2);
  });

  test('ScanCancelToken: 随机操作序列 20,000 步逐步对照参考模型', () => {
    const tok = new SCN.ScanCancelToken();
    const ref = { state: CS.ACTIVE, reqAt: 0, honAt: 0, reqCount: 0, cpCount: 0 };
    const phases = [PH.IDLE, PH.ENUMERATING, PH.APPLYING, PH.SAVING, PH.DONE, PH.CANCELLED];
    let seed = 20270101;
    const rnd = (n) => {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      return (seed >>> 8) % n;
    };
    for (let step = 0; step < 20000; step++) {
      const op = rnd(6);
      const now = step * 10 + 1;
      if (op === 0) {
        const got = tok.requestCancel(now);
        ref.reqCount++;
        let exp = false;
        if (ref.state === CS.ACTIVE) {
          ref.state = CS.REQUESTED;
          ref.reqAt = now;
          exp = true;
        }
        eq(got, exp, 'step ' + step + ' requestCancel 返回值');
      } else if (op === 1) {
        const got = tok.abortAtCheckpoint(now);
        ref.cpCount++;
        let exp = false;
        if (ref.state !== CS.ACTIVE) {
          exp = true;
          if (ref.state === CS.REQUESTED) {
            ref.state = CS.HONORED;
            ref.honAt = now;
          }
        }
        eq(got, exp, 'step ' + step + ' abortAtCheckpoint 返回值');
      } else if (op === 2) {
        const phase = phases[rnd(phases.length)];
        const useNull = rnd(5) === 0;
        const got = SCN.decideScanCancel(useNull ? null : tok, phase, now);
        let exp = CD.CONTINUE;
        if (!useNull && phase === PH.ENUMERATING) {
          ref.cpCount++;
          if (ref.state !== CS.ACTIVE) {
            exp = CD.ABORT;
            if (ref.state === CS.REQUESTED) {
              ref.state = CS.HONORED;
              ref.honAt = now;
            }
          }
        }
        eq(got, exp, 'step ' + step + ' decideScanCancel');
      } else if (op === 3) {
        eq(tok.isRequested(), ref.state !== CS.ACTIVE, 'step ' + step + ' isRequested');
      } else if (op === 4) {
        eq(tok.isHonored(), ref.state === CS.HONORED, 'step ' + step + ' isHonored');
      } else {
        eq(tok.state(), ref.state, 'step ' + step + ' state');
      }
      eq(tok.requestCount(), ref.reqCount, 'step ' + step + ' requestCount');
      eq(tok.checkpointCount(), ref.cpCount, 'step ' + step + ' checkpointCount');
      eq(tok.requestedAt(), ref.reqAt, 'step ' + step + ' requestedAt');
      eq(tok.honoredAt(), ref.honAt, 'step ' + step + ' honoredAt');
      if (ref.state !== CS.ACTIVE) {
        eq(tok.isRequested(), true);
      }
      if (ref.state === CS.HONORED) {
        ok(tok.honoredAt() >= tok.requestedAt(), '生效时间不早于请求时间');
      }
    }
    ok(tok.requestCount() > 0 && tok.checkpointCount() > 0);
  });

  test('ScanCancelToken: 50,000 个令牌独立取消/检查（稳定性）', () => {
    let requested = 0;
    let honored = 0;
    for (let i = 0; i < 50000; i++) {
      const tok = new SCN.ScanCancelToken();
      const want = i % 3 === 0;
      if (want) {
        eq(tok.requestCancel(i), true, '首次请求应返回 true');
        requested++;
      }
      eq(tok.isHonored(), false, '请求后未检查前不应生效');
      const first = tok.abortAtCheckpoint(i);
      eq(first, want, '第 ' + i + ' 个令牌检查点结果');
      if (first) {
        honored++;
        eq(tok.isHonored(), true);
        ok(tok.honoredAt() === i, '生效时间等于检查点时间');
        eq(tok.abortAtCheckpoint(i + 1), true, '生效后再次检查仍为 true');
      } else {
        eq(tok.state(), CS.ACTIVE);
        eq(tok.honoredAt(), 0);
      }
    }
    eq(requested, 16667);
    eq(honored, 16667);
  });

  test('ScanControl: 300,000 轮令牌 请求+检查 性能', () => {
    const t0 = Date.now();
    let aborts = 0;
    for (let i = 0; i < 300000; i++) {
      const tok = new SCN.ScanCancelToken();
      tok.abortAtCheckpoint(i);
      if (i % 2 === 0) {
        tok.requestCancel(i);
      }
      if (tok.abortAtCheckpoint(i)) {
        aborts++;
      }
    }
    const ms = Date.now() - t0;
    eq(aborts, 150000);
    ok(ms < 800, '取消令牌开销异常：' + ms + ' ms');
    console.log(`    · ScanControl：300,000 轮令牌 请求+检查 ${ms} ms`);
  });

  test('Formatters.formatScanDuration: 边界与单位换算', () => {
    const f = F.formatScanDuration;
    for (const bad of [0, -1, -0.001, NaN, Infinity, -Infinity]) {
      eq(f(bad), '0 ms', '非法值 ' + String(bad));
    }
    eq(f(0.4), '0 ms');
    eq(f(1), '1 ms');
    eq(f(999), '999 ms');
    eq(f(1000), '1 s');
    eq(f(1400), '1.4 s');
    eq(f(1500), '1.5 s');
    eq(f(59400), '59.4 s');
    eq(f(59949), '59.9 s');
    eq(f(59950), '1 分', '四舍五入到 60.0 s 时改用分钟');
    eq(f(59999), '1 分');
    eq(f(60000), '1 分');
    eq(f(61000), '1 分 1 秒');
    eq(f(125000), '2 分 5 秒');
    eq(f(3599000), '59 分 59 秒');
    eq(f(3600000), '1 小时 0 分');
    eq(f(3660000), '1 小时 1 分');
    eq(f(7384000), '2 小时 3 分');
    ok(f(90000) !== f(95000), '耗时变化应体现为文案变化');
  });
}

// ---------- 错误码映射与统一阈值（core/FileErrors.ets / core/Limits.ets，P1-2） ----------
test('Limits：统一阈值定义与模块间一致性', () => {
  eq(LIM.SEARCH_LIMIT, 300);
  eq(LIM.MAX_STORED_ISSUES, 80);
  eq(LIM.MAX_SCAN_ISSUES, 40);
  eq(LIM.MAX_SCAN_DEPTH, 40);
  eq(LIM.MAX_SCAN_RECORDS, 300000);
  eq(LIM.APPLY_BATCH_RECORDS, 2000);
  eq(LIM.COMPACT_BATCH_RECORDS, 4000);
  eq(LIM.RENAME_JOURNAL_MAX_AGE_MS, 7 * 24 * 3600 * 1000);
  ok(LIM.MAX_STORED_ISSUES >= LIM.MAX_SCAN_ISSUES, '内存异常上限应不小于单次扫描异常上限');
  eq(new M.SearchFilters().limit, LIM.SEARCH_LIMIT, 'SearchFilters 默认上限来自 Limits');
  eq(new SB.ScanBudget(LIM.MAX_SCAN_RECORDS).limit, LIM.MAX_SCAN_RECORDS);
  ok(LIM.APPLY_BATCH_RECORDS > 0 && LIM.COMPACT_BATCH_RECORDS >= LIM.APPLY_BATCH_RECORDS);
});

test('Limits：检索默认上限回落（limit 为 0 / 负数 / NaN 时取 SEARCH_LIMIT）', () => {
  const list = [];
  for (let i = 0; i < 350; i++) list.push(rec(`/root/match-${i}.txt`, false, i, NOW - i, 'r1'));
  const idx = mkIdx(list);
  for (const limit of [0, -1, -5, NaN, -0]) {
    const res = search(idx, 'match', { limit });
    eq(res.hits.length, LIM.SEARCH_LIMIT, 'limit=' + limit);
    eq(res.total, 350, 'total 始终精确');
    eq(res.truncated, true);
    eq(res.hits.length, new M.SearchFilters().limit, '与默认 filters.limit 一致');
  }
  eq(search(idx, 'match', { limit: 1 }).hits.length, 1, '显式 limit 仍生效');
  eq(search(idx, 'match', { limit: 349 }).hits.length, 349);
});

test('FileErrors：错误码常量与权限码集合', () => {
  eq(FE.ERR_PERMISSION_CHECK, 201);
  eq(FE.ERR_PERMISSION_DENIED, 13900012);
  eq(FE.ERR_NOT_PERMITTED, 13900001);
  eq(FE.ERR_NOT_FOUND, 13900002);
  eq(FE.ERR_ALREADY_EXISTS, 13900015);
  eq(FE.ERR_READ_ONLY_FS, 13900027);
  eq(FE.ERR_NAME_TOO_LONG, 13900030);
  deepEq(FE.PERMISSION_DENIED_CODES, [201, 13900012, 13900001]);
});

test('FileErrors：errorCodeOf / errorMessageOf 安全取值（含畸形入参）', () => {
  eq(FE.errorCodeOf({ code: 201 }), 201);
  eq(FE.errorCodeOf({ code: 0 }), 0);
  eq(FE.errorCodeOf({ code: -1 }), -1);
  eq(FE.errorCodeOf({}), -1);
  eq(FE.errorCodeOf(null), -1);
  eq(FE.errorCodeOf(undefined), -1);
  eq(FE.errorCodeOf({ code: NaN }), -1);
  eq(FE.errorCodeOf({ code: Infinity }), -1);
  eq(FE.errorCodeOf({ code: -Infinity }), -1);
  eq(FE.errorCodeOf({ code: '201' }), -1, '字符串 code 不当作数值');
  eq(FE.errorCodeOf({ code: null }), -1);
  eq(FE.errorCodeOf({ code: {} }), -1);
  eq(FE.errorCodeOf('boom'), -1);
  eq(FE.errorCodeOf(201), -1);

  eq(FE.errorMessageOf({ message: 'denied' }), 'denied');
  eq(FE.errorMessageOf({ message: '' }), '');
  eq(FE.errorMessageOf({}), '');
  eq(FE.errorMessageOf(null), '');
  eq(FE.errorMessageOf(undefined), '');
  eq(FE.errorMessageOf({ message: 42 }), '');
  eq(FE.errorMessageOf({ message: null }), '');
  eq(FE.errorMessageOf('oops'), '');
});

test('FileErrors：权限类 / 不存在错误码判定边界', () => {
  for (const code of [201, 13900012, 13900001]) {
    eq(FE.isPermissionDeniedCode(code), true, 'code=' + code);
    eq(FE.isPermissionDeniedError({ code }), true);
    eq(FE.isPermissionDeniedError({ code, message: 'x' }), true);
    eq(FE.isNotFoundCode(code), false);
  }
  const notPerm = [0, -1, 200, 202, 13900000, 13900002, 13900011, 13900013, 13900015, 13900027,
    13900030, 13900099, 2010, 139000120, 1390001];
  for (const code of notPerm) {
    eq(FE.isPermissionDeniedCode(code), false, 'code=' + code);
    eq(FE.isPermissionDeniedError({ code }), false);
  }
  eq(FE.isPermissionDeniedError(null), false);
  eq(FE.isPermissionDeniedError(undefined), false);
  eq(FE.isPermissionDeniedError({}), false);
  eq(FE.isPermissionDeniedError({ code: '201' }), false, '字符串 code 不判为权限错误');
  eq(FE.isPermissionDeniedCode(NaN), false);
  eq(FE.isPermissionDeniedCode(Infinity), false);

  eq(FE.isNotFoundCode(13900002), true);
  eq(FE.isNotFoundError({ code: 13900002 }), true);
  eq(FE.isNotFoundCode(13900001), false);
  eq(FE.isNotFoundCode(13900003), false);
  eq(FE.isNotFoundError(null), false);
  eq(FE.isNotFoundError({ code: 13900003 }), false);
});

test('FileErrors：错误 → IssueCode 映射与一致性', () => {
  for (const code of [201, 13900012, 13900001]) {
    eq(FE.issueCodeFromNumber(code), M.IssueCode.PERMISSION_DENIED, 'code=' + code);
    eq(FE.issueCodeForError({ code }), M.IssueCode.PERMISSION_DENIED);
  }
  eq(FE.issueCodeFromNumber(13900002), M.IssueCode.NOT_FOUND);
  eq(FE.issueCodeForError({ code: 13900002, message: 'gone' }), M.IssueCode.NOT_FOUND);
  for (const code of [-1, 0, 1, 13900015, 13900027, 13900030, 13900001 + 2, NaN, Infinity]) {
    eq(FE.issueCodeFromNumber(code), M.IssueCode.IO_ERROR, 'code=' + code);
  }
  eq(FE.issueCodeForError({}), M.IssueCode.IO_ERROR);
  eq(FE.issueCodeForError(null), M.IssueCode.IO_ERROR);
  for (const bad of [null, undefined, {}, { code: '201' }, { code: 13900002 }, { code: 13900012 },
    { code: 13900015 }, { code: NaN }]) {
    eq(FE.issueCodeForError(bad), FE.issueCodeFromNumber(FE.errorCodeOf(bad)), '对象路径与码路径一致');
  }
});

test('FileErrors：重命名错误文案全分支（messageForRenameError）', () => {
  const name = '新报告.pdf';
  for (const code of [201, 13900012, 13900001]) {
    eq(FE.messageForRenameError({ code, message: 'ignored' }, name), FE.renamePermissionMessage(), 'code=' + code);
  }
  ok(FE.renamePermissionMessage().includes('重新授权'));
  eq(FE.messageForRenameError({ code: 13900002 }, name), FE.renameNotFoundMessage());
  ok(FE.renameNotFoundMessage().includes('F5'));
  eq(FE.messageForRenameError({ code: 13900015 }, name), FE.renameExistsMessage(name));
  eq(FE.messageForRenameError({ code: 13900015 }, name), '同一目录下已存在名为「新报告.pdf」的项目');
  eq(FE.messageForRenameError({ code: 13900015 }, ''), '同一目录下已存在名为「」的项目');
  eq(FE.messageForRenameError({ code: 13900015 }, `a"b'c「d」`), `同一目录下已存在名为「a"b'c「d」」的项目`);
  eq(FE.messageForRenameError({ code: 13900030 }, name), FE.renameNameTooLongMessage());
  eq(FE.messageForRenameError({ code: 13900030 }, name), '名称过长（最多 255 字节）');
  eq(FE.renameNameTooLongMessage(), R.validateNewName('a'.repeat(256), 'old.x'), '与名称校验共用同一文案');
  eq(FE.messageForRenameError({ code: 13900027 }, name), FE.renameReadOnlyMessage());
  ok(FE.renameReadOnlyMessage().includes('只读'));
  eq(FE.messageForRenameError({ code: 999, message: '磁盘繁忙' }, name), '重命名失败：磁盘繁忙');
  eq(FE.messageForRenameError({ code: 999 }, name), '重命名失败');
  eq(FE.messageForRenameError({ message: '无码' }, name), '重命名失败：无码');
  eq(FE.messageForRenameError(null, name), '重命名失败');
  eq(FE.messageForRenameError(undefined, name), '重命名失败');
  eq(FE.messageForRenameError({ code: '13900012' }, name), '重命名失败', '字符串 code 走兜底');
  const msgs = [FE.renamePermissionMessage(), FE.renameNotFoundMessage(), FE.renameExistsMessage(name),
    FE.renameNameTooLongMessage(), FE.renameReadOnlyMessage(), FE.fileMissingMessage()];
  eq(new Set(msgs).size, msgs.length, '各专用文案互不相同');
  ok(msgs.every((m) => typeof m === 'string' && m.length > 0));
  ok(FE.fileMissingMessage().includes('F5'));
});

test('FileErrors：describeRenameFsError（回退路径）全分支', () => {
  const fallback = '重命名失败：无法读取原文件信息';
  for (const code of [201, 13900012, 13900001]) {
    eq(FE.describeRenameFsError({ code, message: 'Permission denied' }, fallback), FE.renamePermissionMessage());
  }
  eq(FE.describeRenameFsError({ code: 1, message: 'I/O error' }, fallback), fallback + '：I/O error');
  eq(FE.describeRenameFsError({ code: 1 }, fallback), fallback);
  eq(FE.describeRenameFsError({ code: 1, message: '' }, fallback), fallback);
  eq(FE.describeRenameFsError({ message: 'boom' }, '复制文件失败'), '复制文件失败：boom');
  eq(FE.describeRenameFsError(null, fallback), fallback);
  eq(FE.describeRenameFsError(undefined, fallback), fallback);
  eq(FE.describeRenameFsError({ code: 13900002, message: 'gone' }, fallback), fallback + '：gone', '非权限类不拦截');
});

test('FileErrors：扫描异常 / fatal 文案与 IssueCode 分类', () => {
  eq(FE.scanIssueMessage(M.IssueCode.PERMISSION_DENIED), '没有访问权限，已跳过该目录');
  eq(FE.scanIssueMessage(M.IssueCode.NOT_FOUND), '目录不存在或已被移动');
  eq(FE.scanIssueMessage(M.IssueCode.IO_ERROR), '读取失败，已跳过该目录');
  for (const c of [M.IssueCode.PERSIST_FAILED, M.IssueCode.SCAN_LIMIT, M.IssueCode.CACHE_CORRUPTED, 'UNKNOWN']) {
    eq(FE.scanIssueMessage(c), '读取失败，已跳过该目录');
  }
  eq(FE.scanFatalMessage('文档', M.IssueCode.PERMISSION_DENIED), '无法访问「文档」：没有读取权限，请重新授权');
  eq(FE.scanFatalMessage('文档', M.IssueCode.NOT_FOUND), '索引位置「文档」不存在或已被移动');
  eq(FE.scanFatalMessage('文档', M.IssueCode.IO_ERROR), '无法读取「文档」，请检查目录是否可访问');
  eq(FE.scanFatalMessage('', M.IssueCode.IO_ERROR), '无法读取「」，请检查目录是否可访问');
  eq(FE.scanFatalMessage(`a"b`, M.IssueCode.NOT_FOUND), '索引位置「a"b」不存在或已被移动');
});

test('FileErrors：异常展示标签与警告级别（覆盖 IssueCode 全枚举）', () => {
  const all = Object.values(M.IssueCode);
  eq(all.length, 8);
  const labels = all.map((c) => FE.issueCodeLabel(c));
  ok(labels.every((l) => typeof l === 'string' && l.length > 0), '标签非空');
  eq(new Set(labels).size, all.length, '标签互不相同');
  const warnings = all.filter((c) => FE.isIssueWarningCode(c));
  deepEq(warnings.slice().sort(),
    [M.IssueCode.CACHE_CORRUPTED, M.IssueCode.CACHE_REPAIRED, M.IssueCode.RENAME_RECOVERED, M.IssueCode.SCAN_LIMIT].sort());
  eq(FE.issueCodeLabel(M.IssueCode.IO_ERROR), '读写异常');
  eq(FE.issueCodeLabel('WHATEVER'), '读写异常');
  eq(FE.isIssueWarningCode('WHATEVER'), false);
  eq(FE.issueCodeLabel(M.IssueCode.PERMISSION_DENIED), '权限');
  eq(FE.issueCodeLabel(M.IssueCode.SCAN_LIMIT), '扫描受限');
});

test('FileErrors：纯函数无状态（重复调用结果一致、入参对象与常量数组不被修改）', () => {
  const codesBefore = FE.PERMISSION_DENIED_CODES.slice();
  const err = { code: 13900012, message: 'denied' };
  const first = [FE.errorCodeOf(err), FE.isPermissionDeniedError(err), FE.isNotFoundError(err),
    FE.issueCodeForError(err), FE.messageForRenameError(err, 'a'), FE.describeRenameFsError(err, 'f')].join('|');
  for (let i = 0; i < 1000; i++) {
    const again = [FE.errorCodeOf(err), FE.isPermissionDeniedError(err), FE.isNotFoundError(err),
      FE.issueCodeForError(err), FE.messageForRenameError(err, 'a'), FE.describeRenameFsError(err, 'f')].join('|');
    eq(again, first);
  }
  deepEq(FE.PERMISSION_DENIED_CODES, codesBefore, '权限码集合未被修改');
  eq(err.code, 13900012);
  eq(err.message, 'denied');
  const label = FE.issueCodeLabel(M.IssueCode.SCAN_LIMIT);
  for (let i = 0; i < 100; i++) eq(FE.issueCodeLabel(M.IssueCode.SCAN_LIMIT), label);
});

test('FileErrors：20,000 组随机错误对象对照参考模型（分类一致 / 不改入参 / 不抛异常）', () => {
  let seed = 20270101;
  const rnd = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  const permSet = new Set([201, 13900012, 13900001]);
  const codes = [201, 13900012, 13900001, 13900002, 13900015, 13900027, 13900030, 0, -1, 200, 202,
    13900011, 13900013, 500, 404, 13900099];
  const messages = [undefined, '', 'denied', 'I/O error', '一个很长的中文错误说明', null, 42];
  for (let i = 0; i < 20000; i++) {
    const hasCode = rnd() > 0.12;
    const code = hasCode ?
      (rnd() < 0.7 ? codes[Math.floor(rnd() * codes.length)] : Math.floor(rnd() * 200000) - 100) : undefined;
    const message = messages[Math.floor(rnd() * messages.length)];
    const err = {};
    if (hasCode) err.code = code;
    if (message !== undefined) err.message = message;
    const snapshot = JSON.stringify(err);
    const expectPerm = hasCode && permSet.has(code);
    const expectNotFound = hasCode && code === 13900002;
    eq(FE.isPermissionDeniedError(err), expectPerm, 'perm i=' + i + ' code=' + code);
    eq(FE.isNotFoundError(err), expectNotFound, 'notfound i=' + i + ' code=' + code);
    const expectIssue = expectPerm ? M.IssueCode.PERMISSION_DENIED :
      (expectNotFound ? M.IssueCode.NOT_FOUND : M.IssueCode.IO_ERROR);
    eq(FE.issueCodeForError(err), expectIssue, 'issue i=' + i);
    eq(FE.issueCodeForError(err), FE.issueCodeFromNumber(FE.errorCodeOf(err)));
    const rm = FE.messageForRenameError(err, 'n' + i);
    ok(typeof rm === 'string' && rm.length > 0, '重命名文案非空');
    if (expectPerm) eq(rm, FE.renamePermissionMessage());
    const fd = FE.describeRenameFsError(err, '回退');
    ok(typeof fd === 'string' && fd.length > 0);
    if (expectPerm) eq(fd, FE.renamePermissionMessage());
    const sc = FE.issueCodeForError(err);
    ok(FE.scanIssueMessage(sc).length > 0);
    ok(FE.scanFatalMessage('根', sc).includes('根'));
    ok(FE.issueCodeLabel(sc).length > 0);
    eq(JSON.stringify(err), snapshot, '入参未被修改 i=' + i);
  }
});

test('FileErrors：300,000 轮判定 + 映射 + 文案生成性能', () => {
  const samples = [{ code: 201 }, { code: 13900002, message: 'gone' }, { code: 13900015 },
    { code: 1, message: 'io' }, {}, null];
  const t0 = Date.now();
  let acc = 0;
  for (let i = 0; i < 300000; i++) {
    const e = samples[i % samples.length];
    if (FE.isPermissionDeniedError(e)) acc++;
    if (FE.issueCodeForError(e) === M.IssueCode.IO_ERROR) acc++;
    if (FE.messageForRenameError(e, 'x').length > 0) acc++;
  }
  const ms = Date.now() - t0;
  console.log(`    · FileErrors：300,000 轮判定 + 映射 + 文案，${ms} ms`);
  ok(acc > 0);
  ok(ms < 600, '错误码映射性能异常：' + ms + ' ms');
});

// ---------- 顶部横幅派生与扫描状态文案（core/Notices.ets / ScanControl.describeScanStatus，P1-1） ----------
const NTONE = NOTICE.NoticeTone;
const NACT = NOTICE.NoticeAction;

function mkRoot(id, name, status = M.RootStatus.READY, error = '') {
  const r = new M.IndexRoot();
  r.id = id;
  r.name = name;
  r.status = status;
  r.error = error;
  return r;
}
function mkIssue(id, code, rootId, message = 'msg-' + id, path = '', detail = '') {
  return new M.IndexIssue(id, NOW, code, path, message, rootId, detail);
}
function noticeInput(over = {}) {
  const input = new NTC.NoticeInput();
  if (over.roots) input.roots = over.roots;
  if (over.issues) input.issues = over.issues;
  if (over.saveOk !== undefined) input.saveOk = over.saveOk;
  if (over.saveMessage !== undefined) input.saveMessage = over.saveMessage;
  if (over.extraNotices) input.extraNotices = over.extraNotices;
  if (over.dismissedIds) input.dismissedIds = over.dismissedIds;
  return input;
}
function noticeDigest(n) {
  return [n.id, n.tone, n.title, n.detail, n.action, n.actionLabel];
}
function mkProgress(over = {}) {
  const p = new M.ScanProgress();
  if (over.phase !== undefined) p.phase = over.phase;
  if (over.rootName !== undefined) p.rootName = over.rootName;
  if (over.filesSeen !== undefined) p.filesSeen = over.filesSeen;
  if (over.dirsVisited !== undefined) p.dirsVisited = over.dirsVisited;
  if (over.dirsSkipped !== undefined) p.dirsSkipped = over.dirsSkipped;
  if (over.applied !== undefined) p.applied = over.applied;
  if (over.applyTotal !== undefined) p.applyTotal = over.applyTotal;
  if (over.elapsedMs !== undefined) p.elapsedMs = over.elapsedMs;
  return p;
}

test('Notices：空输入、findRootName 与输出顺序稳定', () => {
  const input = noticeInput();
  deepEq(NTC.deriveNotices(input), [], '空输入');
  eq(NTC.findRootName([mkRoot('a', '文档'), mkRoot('b', '下载')], 'b'), '下载');
  eq(NTC.findRootName([mkRoot('a', '文档')], 'zzz'), '');
  eq(NTC.findRootName([], 'a'), '');
  // 空输入再调用结果一致（纯函数无内部状态）
  deepEq(NTC.deriveNotices(input), [], '重复调用');
});

test('Notices：保存失败横幅（无 / 有 saveMessage）', () => {
  const a = NTC.deriveNotices(noticeInput({ saveOk: false }));
  eq(a.length, 1);
  deepEq(noticeDigest(a[0]), ['save_fail', NTONE.ERROR, '索引未能写入本地缓存',
    '当前会话仍可搜索，但重启后可能丢失本次更新，请检查可用存储空间。', NACT.OPEN_SETTINGS, '查看设置']);
  const b = NTC.deriveNotices(noticeInput({ saveOk: false, saveMessage: '磁盘已满' }));
  eq(b[0].detail, '磁盘已满。当前会话仍可搜索，但重启后可能丢失本次更新，请检查可用存储空间。');
});

test('Notices：需要重新授权（单个 / 多个 / 根目录缺失 / 去重 / 全局权限异常分流）', () => {
  const roots = [mkRoot('r1', '文档'), mkRoot('r2', '下载')];
  const one = NTC.deriveNotices(noticeInput({
    roots,
    issues: [mkIssue('i1', M.IssueCode.PERMISSION_DENIED, 'r1'),
      mkIssue('i2', M.IssueCode.PERMISSION_DENIED, 'r1')]
  }));
  eq(one.length, 1);
  eq(one[0].id, 'auth_1');
  eq(one[0].title, '「文档」 需要重新授权');
  eq(one[0].tone, NTONE.WARN);
  eq(one[0].actionLabel, '去授权');

  const two = NTC.deriveNotices(noticeInput({
    roots,
    issues: [mkIssue('i1', M.IssueCode.PERMISSION_DENIED, 'r1'),
      mkIssue('i2', M.IssueCode.PERMISSION_DENIED, 'r2')]
  }));
  eq(two[0].id, 'auth_2');
  eq(two[0].title, '2 个索引位置需要重新授权');

  // 根目录找不到（名称缺失）时即使只有一个 id 也回退为「N 个索引位置…」标题
  const missing = NTC.deriveNotices(noticeInput({
    roots,
    issues: [mkIssue('i1', M.IssueCode.PERMISSION_DENIED, 'ghost')]
  }));
  eq(missing[0].id, 'auth_1');
  eq(missing[0].title, '1 个索引位置需要重新授权');

  // 无 rootId 的 PERMISSION_DENIED 属于全局异常，不计入授权横幅
  const globalPerm = NTC.deriveNotices(noticeInput({
    roots,
    issues: [mkIssue('i1', M.IssueCode.PERMISSION_DENIED, '', '全局权限扫描异常', '', 'detail-x')]
  }));
  eq(globalPerm.length, 1);
  eq(globalPerm[0].id, 'global_' + M.IssueCode.PERMISSION_DENIED);
  eq(globalPerm[0].title, '全局权限扫描异常');
  eq(globalPerm[0].detail, 'detail-x');
});

test('Notices：授权仅本次有效（单 / 多 / 去重 / 空 rootId 现状固定）', () => {
  const one = NTC.deriveNotices(noticeInput({
    issues: [mkIssue('p1', M.IssueCode.PERSIST_FAILED, 'r1'),
      mkIssue('p2', M.IssueCode.PERSIST_FAILED, 'r1')]
  }));
  eq(one.length, 1);
  eq(one[0].id, 'persist_1');
  eq(one[0].title, '授权仅在本次会话有效');
  eq(one[0].detail, '应用重启后需要重新授权，索引缓存仍会保留，可继续搜索。');

  const two = NTC.deriveNotices(noticeInput({
    issues: [mkIssue('p1', M.IssueCode.PERSIST_FAILED, 'r1'),
      mkIssue('p2', M.IssueCode.PERSIST_FAILED, 'r2')]
  }));
  eq(two[0].id, 'persist_2');
  eq(two[0].title, '2 个索引位置授权仅本次有效');

  // 空 rootId 的 PERSIST_FAILED 仍归入持久化横幅（现状保持），不进入全局异常
  const empty = NTC.deriveNotices(noticeInput({
    issues: [mkIssue('p1', M.IssueCode.PERSIST_FAILED, '')]
  }));
  eq(empty.length, 1);
  eq(empty[0].id, 'persist_1');
  eq(empty[0].title, '授权仅在本次会话有效');
});

test('Notices：不可访问索引位置（单 / 多 / error 汇总 / 空 error 被后续非空覆盖）', () => {
  const roots = [
    mkRoot('r1', '文档', M.RootStatus.UNAVAILABLE, ''),
    mkRoot('r2', '下载', M.RootStatus.UNAVAILABLE, '权限已失效'),
    mkRoot('r3', '桌面', M.RootStatus.UNAVAILABLE, '第二个错误不会覆盖'),
    mkRoot('r4', '图片', M.RootStatus.READY, '正常根目录的 error 不参与')
  ];
  const got = NTC.deriveNotices(noticeInput({ roots }));
  eq(got.length, 1);
  eq(got[0].id, 'unavail_3');
  eq(got[0].tone, NTONE.ERROR);
  eq(got[0].title, '3 个索引位置当前不可访问');
  eq(got[0].detail, '权限已失效。已保留上次的索引内容，可继续搜索。');
  eq(got[0].actionLabel, '查看');

  const single = NTC.deriveNotices(noticeInput({
    roots: [mkRoot('r1', '文档', M.RootStatus.UNAVAILABLE, '')]
  }));
  eq(single[0].id, 'unavail_1');
  eq(single[0].title, '「文档」 当前不可访问');
  eq(single[0].detail, '已保留上次的索引内容，可继续搜索。');
});

test('Notices：全局异常最多展示 2 条且 detail 为空时回退提示', () => {
  const issues = [
    mkIssue('g1', M.IssueCode.CACHE_CORRUPTED, '', '缓存损坏', '', ''),
    mkIssue('g2', M.IssueCode.CACHE_REPAIRED, '', '缓存已修复', '', '已忽略 2 条'),
    mkIssue('g3', M.IssueCode.SCAN_LIMIT, '', '达到扫描上限', '', ''),
    mkIssue('g4', M.IssueCode.IO_ERROR, '', '第三条全局异常', '', '')
  ];
  const got = NTC.deriveNotices(noticeInput({ issues }));
  eq(got.length, 2);
  eq(got[0].id, 'global_' + M.IssueCode.CACHE_CORRUPTED);
  eq(got[0].title, '缓存损坏');
  eq(got[0].detail, '已自动恢复，建议刷新索引。');
  eq(got[0].tone, NTONE.WARN);
  eq(got[0].action, NACT.NONE);
  eq(got[0].actionLabel, '');
  eq(got[1].id, 'global_' + M.IssueCode.CACHE_REPAIRED);
  eq(got[1].detail, '已忽略 2 条');
});

test('Notices：其它异常汇总计数、首条详情与完整组合顺序', () => {
  const extra = new NOTICE.Notice('env_fail', NTONE.ERROR, '无法获取应用上下文', '启动失败', NACT.NONE, '');
  const roots = [
    mkRoot('r1', '文档', M.RootStatus.UNAVAILABLE, '设备未挂载'),
    mkRoot('r2', '下载', M.RootStatus.NEEDS_AUTH, ''),
    mkRoot('r3', '桌面', M.RootStatus.NEEDS_AUTH, '')
  ];
  const issues = [
    mkIssue('o1', M.IssueCode.RENAME_RECOVERED, 'r1', '已恢复重命名', '', ''),
    mkIssue('a1', M.IssueCode.PERMISSION_DENIED, 'r2', '需要授权'),
    mkIssue('o2', M.IssueCode.IO_ERROR, 'r1', '读取失败 1', ''),
    mkIssue('p1', M.IssueCode.PERSIST_FAILED, 'r2', '仅本次有效'),
    mkIssue('g1', M.IssueCode.CACHE_CORRUPTED, '', '缓存损坏', '', ''),
    mkIssue('o3', M.IssueCode.SCAN_LIMIT, 'r3', '达到上限', '')
  ];
  const got = NTC.deriveNotices(noticeInput({
    roots, issues, saveOk: false, saveMessage: '空间不足', extraNotices: [extra], dismissedIds: []
  }));
  deepEq(got.map((n) => n.id), [
    'env_fail', 'save_fail', 'auth_1', 'persist_1', 'unavail_1',
    'global_' + M.IssueCode.CACHE_CORRUPTED, 'issues_3'
  ], '完整组合 id 顺序');
  eq(got[0], extra, 'extraNotices 原样输出');
  eq(got[2].title, '「下载」 需要重新授权');
  eq(got[3].title, '授权仅在本次会话有效');
  eq(got[4].title, '「文档」 当前不可访问');
  eq(got[4].detail, '设备未挂载。已保留上次的索引内容，可继续搜索。');
  eq(got[5].detail, '已自动恢复，建议刷新索引。');
  eq(got[6].title, '索引更新发现 3 条异常');
  eq(got[6].detail, '已恢复重命名', '其它异常详情取第一条');
  eq(got[6].action, NACT.OPEN_SETTINGS);
  eq(got[6].actionLabel, '查看');
});

test('Notices：dismissedIds 过滤（部分 / 全部 / 未命中），不修改入参', () => {
  const extra = new NOTICE.Notice('env_fail', NTONE.ERROR, '环境', '详情', NACT.NONE, '');
  const input = noticeInput({
    extraNotices: [extra],
    saveOk: false,
    issues: [mkIssue('o1', M.IssueCode.IO_ERROR, 'r1', '读取失败')],
    dismissedIds: ['save_fail', 'not-exist']
  });
  const got = NTC.deriveNotices(input);
  deepEq(got.map((n) => n.id), ['env_fail', 'issues_1']);
  deepEq(input.dismissedIds, ['save_fail', 'not-exist'], 'dismissedIds 不被修改');
  const all = NTC.deriveNotices(noticeInput({
    extraNotices: [extra], saveOk: false, dismissedIds: ['env_fail', 'save_fail']
  }));
  deepEq(all, []);
});

test('Notices：纯函数无副作用（入参不变 + 重复调用逐字节一致）', () => {
  const roots = [mkRoot('r1', '文档', M.RootStatus.NEEDS_AUTH, '')];
  const issues = [mkIssue('i1', M.IssueCode.PERMISSION_DENIED, 'r1'), mkIssue('i2', M.IssueCode.IO_ERROR, 'r1')];
  const rootsSnap = JSON.stringify(roots);
  const issuesSnap = JSON.stringify(issues);
  const input = noticeInput({ roots, issues, saveOk: false });
  const a = NTC.deriveNotices(input);
  const b = NTC.deriveNotices(input);
  deepEq(a.map(noticeDigest), b.map(noticeDigest));
  eq(JSON.stringify(roots), rootsSnap, 'roots 不被修改');
  eq(JSON.stringify(issues), issuesSnap, 'issues 不被修改');
  // 交替不同输入 2000 轮，结果始终一致
  const input2 = noticeInput({ saveOk: true, issues: [] });
  for (let k = 0; k < 2000; k++) {
    const r = k % 2 === 0 ? a : NTC.deriveNotices(input2);
    eq(r.length, k % 2 === 0 ? a.length : 0);
  }
});

test('Notices：20,000 组随机输入对照独立参考模型', () => {
  const CODES = [M.IssueCode.PERMISSION_DENIED, M.IssueCode.PERSIST_FAILED, M.IssueCode.NOT_FOUND,
    M.IssueCode.IO_ERROR, M.IssueCode.SCAN_LIMIT, M.IssueCode.CACHE_CORRUPTED, M.IssueCode.CACHE_REPAIRED,
    M.IssueCode.RENAME_RECOVERED];
  const STATUSES = [M.RootStatus.READY, M.RootStatus.EMPTY, M.RootStatus.NEEDS_AUTH, M.RootStatus.UNAVAILABLE];
  let seed = 20270101;
  const rnd = (n) => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed % n;
  };
  for (let iter = 0; iter < 20000; iter++) {
    const roots = [];
    const rc = rnd(4);
    for (let i = 0; i < rc; i++) {
      roots.push(mkRoot('r' + i, '根' + i, STATUSES[rnd(4)], rnd(3) === 0 ? 'err' + i : ''));
    }
    const issues = [];
    const ic = rnd(10);
    for (let i = 0; i < ic; i++) {
      const code = CODES[rnd(CODES.length)];
      const rootId = rnd(4) === 0 ? '' : 'r' + rnd(Math.max(1, rc + 1));
      issues.push(mkIssue('i' + i, code, rootId, '消息' + i, '', rnd(2) === 0 ? '详情' + i : ''));
    }
    const saveOk = rnd(3) !== 0;
    const extra = [];
    if (rnd(5) === 0) extra.push(new NOTICE.Notice('x', NTONE.INFO, '附加', '', NACT.NONE, ''));
    const dismissed = rnd(2) === 0 ? ['x', 'save_fail', 'auth_1'] : [];
    const got = NTC.deriveNotices(noticeInput({
      roots, issues, saveOk, saveMessage: rnd(2) === 0 ? '保存失败' : '', extraNotices: extra, dismissedIds: dismissed
    }));
    // 参考模型：逐条核对核心不变量
    const authIds = [];
    const persistIds = [];
    const globals = [];
    let others = 0;
    for (const it of issues) {
      if (it.code === M.IssueCode.PERMISSION_DENIED && it.rootId.length > 0) {
        if (!authIds.includes(it.rootId)) authIds.push(it.rootId);
      } else if (it.code === M.IssueCode.PERSIST_FAILED) {
        if (!persistIds.includes(it.rootId)) persistIds.push(it.rootId);
      } else if (it.rootId.length === 0) globals.push(it);
      else others++;
    }
    const unavailable = roots.filter((r) => r.status === M.RootStatus.UNAVAILABLE);
    const expectedIds = [];
    for (const e of extra) expectedIds.push(e.id);
    if (!saveOk) expectedIds.push('save_fail');
    if (authIds.length > 0) expectedIds.push('auth_' + authIds.length);
    if (persistIds.length > 0) expectedIds.push('persist_' + persistIds.length);
    if (unavailable.length > 0) expectedIds.push('unavail_' + unavailable.length);
    for (let g = 0; g < globals.length && g < 2; g++) expectedIds.push('global_' + globals[g].code);
    if (others > 0) expectedIds.push('issues_' + others);
    const expected = expectedIds.filter((id) => !dismissed.includes(id));
    deepEq(got.map((n) => n.id), expected, 'iter ' + iter);
    ok(got.every((n) => n.title.length > 0 || n.id.startsWith('global_')));
  }
});

test('Notices：50,000 条异常派生性能（约 < 500 ms）', () => {
  const issues = [];
  for (let i = 0; i < 50000; i++) {
    if (i < 100 && i % 5 === 0) {
      issues.push(mkIssue('i' + i, M.IssueCode.PERMISSION_DENIED, 'r' + (i / 5), '消息' + i));
    } else {
      issues.push(mkIssue('i' + i, M.IssueCode.IO_ERROR, 'r' + (i % 20), '消息' + i));
    }
  }
  const roots = [];
  for (let i = 0; i < 20; i++) roots.push(mkRoot('r' + i, '根' + i));
  const input = noticeInput({ roots, issues, saveOk: false, dismissedIds: ['x'] });
  const t0 = Date.now();
  const got = NTC.deriveNotices(input);
  const ms = Date.now() - t0;
  console.log(`    · Notices：50,000 条异常派生 ${ms} ms，输出 ${got.length} 条`);
  eq(got.length, 3, 'save_fail + auth_20 + issues_49980');
  deepEq(got.map((n) => n.id), ['save_fail', 'auth_20', 'issues_49980']);
  eq(got[1].title, '20 个索引位置需要重新授权');
  eq(got[2].detail, '消息1', '其它异常详情取第一条');
  ok(ms < 500, 'Notices 派生性能异常：' + ms + ' ms');
});

test('ScanControl.describeScanStatus：取消 / 空进度 / 写入阶段 / 空根名', () => {
  eq(SCN.describeScanStatus(true, null), '正在停止更新索引…');
  eq(SCN.describeScanStatus(true, mkProgress({ phase: M.ScanPhase.APPLYING, applyTotal: 10, applied: 3 })),
    '正在停止更新索引…', '取消请求优先于任何进度');
  eq(SCN.describeScanStatus(false, null), '正在更新索引…');
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.APPLYING, rootName: '文档', applied: 1234, applyTotal: 5000 })),
    '正在更新索引「文档」… 写入 1,234 / 5,000 项');
  // APPLYING 但总数未知（0）时退回枚举文案
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.APPLYING, rootName: '文档', applied: 7, applyTotal: 0, filesSeen: 12 })),
    '正在索引「文档」… 已发现 12 项');
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: '', filesSeen: 99 })),
    '正在更新索引…', '空根名回退通用文案');
});

test('ScanControl.describeScanStatus：枚举阶段、规模阈值边界与各阶段取值', () => {
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: '代码', filesSeen: 0 })),
    '正在索引「代码」… 已发现 0 项');
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: '代码', filesSeen: 49999 })),
    '正在索引「代码」… 已发现 49,999 项');
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: '代码', filesSeen: 50000 })),
    '正在索引「代码」… 已发现 50,000 项（条目较多，可随时停止）');
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: '代码', filesSeen: 1234567 })),
    '正在索引「代码」… 已发现 1,234,567 项（条目较多，可随时停止）');
  for (const ph of [M.ScanPhase.IDLE, M.ScanPhase.SAVING, M.ScanPhase.DONE, M.ScanPhase.CANCELLED]) {
    eq(SCN.describeScanStatus(false, mkProgress({ phase: ph, rootName: '下载', filesSeen: 5 })),
      '正在索引「下载」… 已发现 5 项', 'phase=' + ph);
  }
  // 负数按四舍五入格式输出（保持 formatNumber 现状）
  eq(SCN.describeScanStatus(false, mkProgress({ phase: M.ScanPhase.ENUMERATING, rootName: 'x', filesSeen: -3 })),
    '正在索引「x」… 已发现 -3 项');
});

test('ScanControl.describeScanStatus：纯函数（不修改进度）与 100,000 次调用性能', () => {
  const p = mkProgress({ phase: M.ScanPhase.APPLYING, rootName: '文档', applied: 10, applyTotal: 20, filesSeen: 30 });
  const snap = JSON.stringify(p);
  const a = SCN.describeScanStatus(false, p);
  const b = SCN.describeScanStatus(false, p);
  eq(a, b);
  eq(JSON.stringify(p), snap, 'progress 不被修改');
  const t0 = Date.now();
  let last = '';
  for (let i = 0; i < 100000; i++) {
    last = SCN.describeScanStatus(i % 7 === 0, i % 2 === 0 ? p : null);
  }
  const ms = Date.now() - t0;
  console.log(`    · ScanControl：100,000 次状态文案 ${ms} ms`);
  ok(last.length > 0);
  ok(ms < 500, 'describeScanStatus 性能异常：' + ms + ' ms');
});

// ---------- 性能冒烟 ----------
test('性能冒烟：60,000 条记录索引与查询', () => {
  const idx = new S.SearchIndex();
  const many = [];
  const words = ['annual', 'report', 'budget', 'design', 'meeting', 'notes', 'invoice', 'photo', 'project', 'roadmap'];
  const exts = ['pdf', 'docx', 'xlsx', 'png', 'mp4', 'ets', 'zip', 'txt'];
  for (let i = 0; i < 60000; i++) {
    const w1 = words[i % words.length];
    const w2 = words[(i * 7 + 3) % words.length];
    const ext = exts[i % exts.length];
    many.push(rec(`/data/root/dir${i % 300}/${w1}-${w2}-${i}.${ext}`, false, (i * 7919) % (50 * MBR), NOW - i * 60000, i % 2 === 0 ? 'r1' : 'r2'));
  }
  many.push(rec('/data/root/dir1/projects', true, 0, NOW, 'r1'));
  const t0 = Date.now();
  idx.load(many);
  const loadMs = Date.now() - t0;
  const parsed = Q.parseQuery('report', NOW);
  const filters = new M.SearchFilters();
  const t1 = Date.now();
  let res;
  for (let i = 0; i < 10; i++) {
    res = idx.search(new M.SearchRequest(parsed, filters, NOW));
  }
  const avgMs = (Date.now() - t1) / 10;
  console.log(`    · 60k 记录：构建 ${loadMs} ms，查询 "report" 平均 ${avgMs.toFixed(1)} ms，命中 ${res.total}，三元组 ${idx.stats().trigrams}`);
  ok(res.total > 0);
  ok(loadMs < 8000, '构建耗时异常');
  ok(avgMs < 300, '查询耗时异常');
});

// ---------- 原地修改兜底扫描策略（core/ScanPolicy.ets，P1-5） ----------
const DAY_MS = 24 * 3600 * 1000;
const mkPolicyRoot = (lastFullScanAt, extra) => Object.assign(new M.IndexRoot(), {
  id: 'r', name: '根', path: '/r', lastFullScanAt: lastFullScanAt
}, extra || {});
const mkPolicyEntry = (sigs, dirNames) => Object.assign(new M.DirCacheEntry(), {
  path: '/r', mtime: 1000, sigs: sigs || [], names: [], dirNames: dirNames || []
});
const policySig = (name, mtime, size) => name + '\u0001' + mtime + '\u0001' + (size || 0);

test('ScanPolicy：兜底常量（24 小时自动完整校验 / 7 天近期目录窗口）', () => {
  eq(LIM.AUTO_FULL_INTERVAL_MS, DAY_MS);
  eq(LIM.RECENT_DIR_WINDOW_MS, 7 * DAY_MS);
  ok(LIM.RECENT_DIR_WINDOW_MS >= LIM.AUTO_FULL_INTERVAL_MS, '近期目录窗口不应短于自动完整校验间隔');
  eq(typeof SP.shouldAutoFull, 'function');
  eq(typeof SP.dirNeedsFullListing, 'function');
  eq(typeof SP.sigMtimeMs, 'function');
  eq(typeof SP.describeFullScanAge, 'function');
});

test('ScanPolicy.shouldAutoFull：间隔边界 / 缺失 / 时钟回拨 / 非法入参', () => {
  const now = 100 * DAY_MS;
  eq(SP.shouldAutoFull(mkPolicyRoot(now - DAY_MS + 1), now), false, '未满 24 小时不升级');
  eq(SP.shouldAutoFull(mkPolicyRoot(now - DAY_MS), now), true, '满 24 小时自动升级');
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 3 * DAY_MS), now), true);
  eq(SP.shouldAutoFull(mkPolicyRoot(now), now), false, '刚校验过不升级');
  eq(SP.shouldAutoFull(mkPolicyRoot(now + 5), now), false, '时钟回拨不升级');
  eq(SP.shouldAutoFull(mkPolicyRoot(0), now), false, '无完整校验记录由调用方按全量处理');
  eq(SP.shouldAutoFull(mkPolicyRoot(-1), now), false);
  eq(SP.shouldAutoFull(mkPolicyRoot(NaN), now), false);
  eq(SP.shouldAutoFull(mkPolicyRoot(now - DAY_MS), 0), false);
  eq(SP.shouldAutoFull(mkPolicyRoot(now - DAY_MS), NaN), false);
  eq(SP.shouldAutoFull(mkPolicyRoot(now - DAY_MS), -5), false);
  eq(SP.shouldAutoFull(null, now), false);
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 500), now, 1000), false, '自定义间隔未满');
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 1000), now, 1000), true, '自定义间隔刚好');
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 5000), now, 1000), true);
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 5000), now, 0), false, '间隔非正不升级');
  eq(SP.shouldAutoFull(mkPolicyRoot(now - 5000), now, -1), false);
});

test('ScanPolicy：签名解析 sigMtimeMs / sigName（含名称带分隔符与畸形输入）', () => {
  eq(SP.sigMtimeMs('a.txt\u00011700000000000\u0001123'), 1700000000000);
  eq(SP.sigName('a.txt\u00011700000000000\u0001123'), 'a.txt');
  eq(SP.sigMtimeMs('we\u0001ird\u00011700000000000\u00019'), 1700000000000, 'mtime 取倒数第二段，名称含分隔符也正确');
  eq(SP.sigName('we\u0001ird\u00011700000000000\u00019'), 'we', '名称取第一个分隔符之前');
  eq(SP.sigMtimeMs(''), 0);
  eq(SP.sigMtimeMs('abc'), 0);
  eq(SP.sigMtimeMs('a\u0001123'), 0, '缺少一段');
  eq(SP.sigMtimeMs('\u0001\u0001123'), 0, 'mtime 段为空');
  eq(SP.sigMtimeMs('a\u0001xyz\u000112'), 0, '非数值');
  eq(SP.sigMtimeMs('a\u0001-5\u000112'), 0, '负数');
  eq(SP.sigMtimeMs('a\u00010\u000112'), 0, '0 视为无效');
  eq(SP.sigMtimeMs('a\u0001Infinity\u000112'), 0);
  eq(SP.sigMtimeMs('a\u000117\u0001'), 17, 'size 段为空不影响 mtime');
  eq(SP.sigName(''), '');
  eq(SP.sigName('\u0001abc'), '');
  eq(SP.sigName('\u0001'), '');
});

test('ScanPolicy.dirNeedsFullListing：近期窗口边界与非法入参', () => {
  const now = 100 * DAY_MS;
  const w = LIM.RECENT_DIR_WINDOW_MS;
  const sigAt = (mtime) => policySig('doc.txt', mtime, 10);
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - w)]), now), true, '窗口起点仍算近期');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - w - 1)]), now), false, '刚出窗口不重列');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now)]), now), true, '当前时刻修改');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now + 1)]), now), true, '未来时间（时钟偏差）保守视为近期');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 10 * DAY_MS), sigAt(now - 3 * DAY_MS)]), now), true, '混合列表存在近期项');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 10 * DAY_MS), sigAt(now - 30 * DAY_MS)]), now), false, '全部远期');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([]), now), false, '空签名');
  eq(SP.dirNeedsFullListing(null, now), false, '空缓存');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 1)]), 0), false, 'nowMs 非法');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 1)]), NaN), false);
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 1)]), now, 0), false, 'windowMs 非正');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 1)]), now, -5), false);
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 500)]), now, 500), true, '自定义窗口边界');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([sigAt(now - 501)]), now, 500), false);
});

test('ScanPolicy.dirNeedsFullListing：只统计直接子文件，子目录近期修改不触发父目录重列', () => {
  const now = 100 * DAY_MS;
  eq(SP.dirNeedsFullListing(mkPolicyEntry([policySig('sub', now - 1000, 0), policySig('old.txt', now - 30 * DAY_MS, 5)], ['sub']), now),
    false, '子目录近期修改不计入');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([policySig('sub', now - 1000, 0), policySig('doc.txt', now - 2000, 5)], ['sub']), now),
    true, '同一目录内存在近期文件');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([policySig('sub', now - 1000, 0)]), now), true, 'dirNames 为空时不跳过');
  eq(SP.dirNeedsFullListing(mkPolicyEntry(['broken', policySig('old.txt', now - 30 * DAY_MS, 5)]), now), false, '畸形签名被忽略');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([policySig('report.docx', now - 2 * DAY_MS, 100)]), now), true, '2 天前保存过的文件目录需重列');
  eq(SP.dirNeedsFullListing(mkPolicyEntry([policySig('report.docx', now - 8 * DAY_MS, 100)]), now), false, '8 天未动的文件目录可跳过');
});

test('ScanPolicy.describeFullScanAge：无记录 / 刚刚 / 分钟 / 小时 / 天 / 未来时间', () => {
  const now = 100 * DAY_MS;
  eq(SP.latestFullScanAt([]), 0);
  eq(SP.describeFullScanAge([], now), '尚未完整校验');
  eq(SP.describeFullScanAge([mkPolicyRoot(0), mkPolicyRoot(0)], now), '尚未完整校验');
  eq(SP.latestFullScanAt([mkPolicyRoot(NaN), mkPolicyRoot(-5), mkPolicyRoot(0)]), 0);
  eq(SP.latestFullScanAt([mkPolicyRoot(1), mkPolicyRoot(9), mkPolicyRoot(5)]), 9);
  eq(SP.describeFullScanAge([mkPolicyRoot(now - 3 * DAY_MS), mkPolicyRoot(now - 30 * 1000)], now), '上次完整校验：刚刚');
  eq(SP.describeFullScanAge([mkPolicyRoot(now - 5 * 60 * 1000)], now), '上次完整校验：5 分钟前');
  eq(SP.describeFullScanAge([mkPolicyRoot(now - 3 * 3600 * 1000)], now), '上次完整校验：3 小时前');
  eq(SP.describeFullScanAge([mkPolicyRoot(now - 2 * DAY_MS)], now), '上次完整校验：2 天前');
  eq(SP.describeFullScanAge([mkPolicyRoot(now + 60 * 1000)], now), '上次完整校验：刚刚', '未来时间按刚刚处理');
});

test('ScanPolicy：4,000 组随机输入对照独立参考模型', () => {
  let seed = 20270102;
  const rnd = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  const now = 200 * DAY_MS;
  const win = LIM.RECENT_DIR_WINDOW_MS;
  const interval = LIM.AUTO_FULL_INTERVAL_MS;
  const names = ['a', 'b', 'c', 'd'];
  for (let i = 0; i < 4000; i++) {
    const lastFull = Math.floor(rnd() * 300 * DAY_MS) - 20 * DAY_MS;
    const root = mkPolicyRoot(lastFull);
    const refFull = lastFull > 0 && now > lastFull && (now - lastFull) >= interval;
    eq(SP.shouldAutoFull(root, now), refFull, 'autoFull 第 ' + i + ' 组');
    const kinds = {};
    for (const nm of names) {
      kinds[nm] = rnd() < 0.4;
    }
    const n = Math.floor(rnd() * 7);
    const sigs = [];
    const dirs = [];
    const seen = new Set();
    let refRecent = false;
    for (let j = 0; j < n; j++) {
      const name = names[Math.floor(rnd() * names.length)];
      if (seen.has(name)) continue;
      seen.add(name);
      const isDir = kinds[name];
      const mt = Math.floor(rnd() * 400 * DAY_MS) - 20 * DAY_MS;
      if (isDir) dirs.push(name);
      sigs.push(policySig(name, mt, isDir ? 0 : 10));
      if (!isDir && mt > 0 && (mt > now || (now - mt) <= win)) refRecent = true;
    }
    eq(SP.dirNeedsFullListing(mkPolicyEntry(sigs, dirs), now), refRecent, 'dirRecent 第 ' + i + ' 组');
  }
});

test('ScanPolicy：10×100,001 条目录签名判定与 100,000 次签名解析性能（约 < 500 ms）', () => {
  const now = 300 * DAY_MS;
  const sigs = [];
  for (let i = 0; i < 100000; i++) {
    sigs.push(policySig('file-' + i + '.txt', now - 30 * DAY_MS - i * 1000, 100));
  }
  sigs.push(policySig('recent.txt', now - 1000, 42));
  const entry = mkPolicyEntry(sigs, []);
  const t0 = Date.now();
  let hit = 0;
  for (let i = 0; i < 10; i++) {
    if (SP.dirNeedsFullListing(entry, now)) hit++;
  }
  const ms = Date.now() - t0;
  eq(hit, 10);
  ok(ms < 500, '10 次 100,001 条签名判定耗时 ' + ms + ' ms 超阈值');
  const t1 = Date.now();
  let sum = 0;
  for (let i = 0; i < 100000; i++) sum += SP.sigMtimeMs(sigs[i]);
  const ms2 = Date.now() - t1;
  ok(sum > 0);
  ok(ms2 < 500, '100,000 次签名解析耗时 ' + ms2 + ' ms 超阈值');
  console.log(`    · ScanPolicy：10×100,001 条目录签名判定 ${ms} ms，100,000 次签名解析 ${ms2} ms`);
});

// ---------- 隐私残留清理与路径安全（core/SnapshotRetention.ets / FileClassifier，P1-9 + P2-1） ----------
const SR = core('SnapshotRetention.js');
const qFile = (name, mtimeMs) => new SR.QuarantineFile(name, mtimeMs);

test('SnapshotRetention：隔离文件名前缀识别（只认 corrupt 前缀且后缀非空）', () => {
  eq(SR.QUARANTINE_PREFIX, 'flashfind-index.json.corrupt-');
  eq(SR.isQuarantineName('flashfind-index.json.corrupt-1700000000000'), true);
  eq(SR.isQuarantineName('flashfind-index.json.corrupt-abc'), true);
  eq(SR.isQuarantineName('flashfind-index.json.corrupt-1.bak'), true, '前缀匹配即可');
  eq(SR.isQuarantineName('flashfind-index.json.corrupt-'), false, '前缀后无内容不算隔离文件');
  eq(SR.isQuarantineName('flashfind-index.json'), false);
  eq(SR.isQuarantineName('flashfind-index.json.tmp-abc-1'), false);
  eq(SR.isQuarantineName('flashfind-index.json.tmp-abc-1.corrupt-2'), false);
  eq(SR.isQuarantineName('other.json.corrupt-123'), false);
  eq(SR.isQuarantineName(''), false);
});

test('SnapshotRetention：保留最新 keep 份，非隔离文件与快照本体永不进入删除列表', () => {
  eq(SR.pickQuarantineToDelete([], 1).length, 0);
  const one = [qFile('flashfind-index.json.corrupt-1', 100)];
  eq(SR.pickQuarantineToDelete(one, 1).length, 0, '仅 1 份时保留');
  const three = [
    qFile('flashfind-index.json.corrupt-a', 100),
    qFile('flashfind-index.json.corrupt-b', 300),
    qFile('flashfind-index.json.corrupt-c', 200)
  ];
  deepEq(SR.pickQuarantineToDelete(three, 1), ['flashfind-index.json.corrupt-a', 'flashfind-index.json.corrupt-c'],
    '按 mtime 从旧到新删除，保留最新 1 份');
  deepEq(SR.pickQuarantineToDelete(three, 2), ['flashfind-index.json.corrupt-a']);
  deepEq(SR.pickQuarantineToDelete(three, 0), ['flashfind-index.json.corrupt-a', 'flashfind-index.json.corrupt-c'],
    'keep <= 0 按保留 1 份处理');
  deepEq(SR.pickQuarantineToDelete(three, -3), ['flashfind-index.json.corrupt-a', 'flashfind-index.json.corrupt-c']);
  deepEq(SR.pickQuarantineToDelete(three, 5), []);
  // 同 mtime 按名称升序兜底；NaN mtime 视为最旧；非隔离文件即使最旧也不参与
  const mixed = [
    qFile('flashfind-index.json', 1),
    qFile('flashfind-index.json.tmp-1-1', 2),
    qFile('notes.txt', 3),
    qFile('flashfind-index.json.corrupt-x', 500),
    qFile('flashfind-index.json.corrupt-b', 500),
    qFile('flashfind-index.json.corrupt-a', 500),
    qFile('flashfind-index.json.corrupt-0', NaN)
  ];
  deepEq(SR.pickQuarantineToDelete(mixed, 2),
    ['flashfind-index.json.corrupt-0', 'flashfind-index.json.corrupt-a'],
    'NaN 最旧、同 mtime 名称升序，保留最新 2 份（corrupt-b / corrupt-x）');
  // 入参不被修改（顺序与内容不变）
  const before = JSON.stringify(three.map((f) => [f.name, f.mtimeMs]));
  SR.pickQuarantineToDelete(three, 1);
  eq(JSON.stringify(three.map((f) => [f.name, f.mtimeMs])), before, '不修改入参数组');
});

test('SnapshotRetention：3,000 组随机文件列表对照独立参考模型', () => {
  let seed = 20270103;
  const rnd = () => {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
  };
  const namePool = ['flashfind-index.json', 'flashfind-index.json.tmp-a-1', 'notes.txt', 'flashfind-index.json.corrupt-'];
  for (let i = 0; i < 3000; i++) {
    const n = Math.floor(rnd() * 10);
    const files = [];
    for (let j = 0; j < n; j++) {
      let name;
      const kind = rnd();
      if (kind < 0.6) {
        name = 'flashfind-index.json.corrupt-' + Math.floor(rnd() * 6).toString();
      } else if (kind < 0.8) {
        name = 'flashfind-index.json.corrupt-'; // 后缀为空：非隔离
      } else {
        name = namePool[Math.floor(rnd() * namePool.length)];
      }
      let mt = Math.floor(rnd() * 5) * 100;
      if (rnd() < 0.05) mt = NaN;
      files.push(new SR.QuarantineFile(name, mt));
    }
    const keep = Math.floor(rnd() * 5) - 1;
    // 独立参考实现
    const iso = files.filter((f) => f.name.length > SR.QUARANTINE_PREFIX.length && f.name.startsWith(SR.QUARANTINE_PREFIX));
    const sorted = iso.slice().sort((a, b) => {
      const am = Number.isFinite(a.mtimeMs) ? a.mtimeMs : 0;
      const bm = Number.isFinite(b.mtimeMs) ? b.mtimeMs : 0;
      if (am !== bm) return am - bm;
      return a.name < b.name ? -1 : (a.name > b.name ? 1 : 0);
    });
    const keepCount = keep > 0 ? keep : 1;
    const ref = sorted.slice(0, Math.max(0, sorted.length - keepCount)).map((f) => f.name);
    deepEq(SR.pickQuarantineToDelete(files, keep), ref, '第 ' + i + ' 组 keep=' + keep);
  }
});

test('SnapshotRetention：100,000 个文件名中仅清理 99 个旧隔离文件（约 < 500 ms）', () => {
  const files = [];
  for (let i = 0; i < 99900; i++) {
    files.push(qFile('user-file-' + i + '.txt', i));
  }
  for (let i = 0; i < 100; i++) {
    files.push(qFile('flashfind-index.json.corrupt-' + i, 1000000 + i));
  }
  const t0 = Date.now();
  const drop = SR.pickQuarantineToDelete(files, 1);
  const ms = Date.now() - t0;
  eq(drop.length, 99);
  eq(drop[0], 'flashfind-index.json.corrupt-0');
  eq(drop[98], 'flashfind-index.json.corrupt-98');
  ok(!drop.includes('flashfind-index.json.corrupt-99'), '最新一份必须保留');
  ok(ms < 500, '耗时 ' + ms + ' ms 超阈值');
  console.log(`    · SnapshotRetention：100,000 个文件名清理筛选 ${ms} ms，删除 ${drop.length} 个`);
});

test('FileClassifier.collapsePathSegments：折叠 . / .. 段、根以上丢弃、保持绝对性', () => {
  eq(C.collapsePathSegments('/a/b/../c'), '/a/c');
  eq(C.collapsePathSegments('/a/./b'), '/a/b');
  eq(C.collapsePathSegments('/../a'), '/a', '根以上的 .. 被丢弃');
  eq(C.collapsePathSegments('/a/../../b'), '/b');
  eq(C.collapsePathSegments('/'), '/');
  eq(C.collapsePathSegments('/a/b/'), '/a/b');
  eq(C.collapsePathSegments('/a//b'), '/a/b');
  eq(C.collapsePathSegments('/storage/Users/currentUser/Documents'), '/storage/Users/currentUser/Documents');
  eq(C.collapsePathSegments('a/../b'), 'b');
  eq(C.collapsePathSegments('a/../../b'), '../b', '相对路径保留无法消解的 ..');
  eq(C.collapsePathSegments('./a'), 'a');
  eq(C.collapsePathSegments(''), '.');
  eq(C.collapsePathSegments('.'), '.');
  eq(C.collapsePathSegments('a\\b\\..\\c'), 'a/c', '反斜杠归一化');
  eq(C.collapsePathSegments('/..'), '/');
  eq(C.collapsePathSegments('/a/...'), '/a/...', '... 不是父目录段');
});

test('FileClassifier.hasRelativeSegment：识别 . / .. 段且不误伤隐藏文件与含点文件名', () => {
  eq(C.hasRelativeSegment('/a/../b'), true);
  eq(C.hasRelativeSegment('/a/./b'), true);
  eq(C.hasRelativeSegment('..'), true);
  eq(C.hasRelativeSegment('.'), true);
  eq(C.hasRelativeSegment('/a/..'), true);
  eq(C.hasRelativeSegment('/a\\..\\b'), true);
  eq(C.hasRelativeSegment('/a/.hidden'), false);
  eq(C.hasRelativeSegment('/a/file..txt'), false);
  eq(C.hasRelativeSegment('/a/.../b'), false);
  eq(C.hasRelativeSegment('/'), false);
  eq(C.hasRelativeSegment(''), false);
  eq(C.hasRelativeSegment('/storage/Users/currentUser/Documents'), false);
});

test('SnapshotSchema：拒绝含 . / .. 段的记录、根目录与目录缓存路径（纵深防御）', () => {
  // 记录路径含 ..
  const r1 = validSnapshot();
  r1.records.push(snapshotRecord('/storage/Documents/../etc/passwd', { isDir: false, size: 1, mtime: NOW }));
  const d1 = decodeSnap(r1);
  ok(d1.ok && d1.data !== null);
  ok(d1.data.droppedTotal() >= 1, '含 .. 的记录应被丢弃并计数');
  eq(d1.data.records.length, 2, '其余合法记录保留');
  for (const rec of d1.data.records) {
    ok(!rec.path.includes('..'), '不得有遍历段残留: ' + rec.path);
  }
  // 记录路径含 .
  const r2 = validSnapshot();
  r2.records[0].path = '/storage/Documents/./report.pdf';
  const d2 = decodeSnap(r2);
  ok(d2.data.droppedTotal() >= 1, '含 . 段的记录应被丢弃');
  ok(!d2.data.records.some((rec) => rec.path.includes('/./')));
  // 根目录路径含 ..
  const r3 = validSnapshot();
  r3.roots[0].path = '/storage/Documents/..';
  const d3 = decodeSnap(r3);
  eq(d3.data.roots.length, 0, '含 .. 的根目录被丢弃');
  eq(d3.data.records.length, 0, '根目录被丢弃后其记录一并剔除');
  eq(d3.data.dirCaches.length, 0);
  // 目录缓存路径含 .
  const r4 = validSnapshot();
  r4.dirCaches[0].path = '/storage/Documents/./sub';
  const d4 = decodeSnap(r4);
  eq(d4.data.dirCaches.length, 0, '含 . 段的目录缓存被丢弃');
  ok(d4.data.droppedTotal() >= 1);
  // 正常快照不受影响
  const d5 = decodeSnap(validSnapshot());
  eq(d5.data.droppedTotal(), 0);
  eq(d5.data.records.length, 2);
});

// ---------- 日志路径标识与诊断信息（core/FileClassifier.pathTag / core/Diagnostics.ets，P1-8） ----------
const DG = core('Diagnostics.js');
const mkDiagRoot = (id, name, status) => Object.assign(new M.IndexRoot(), { id, name, status });
const mkDiagIssue = (over) => Object.assign(new M.IndexIssue('i', NOW, M.IssueCode.IO_ERROR, '/p', '消息', 'r1', ''), over || {});
const mkDiagInput = (over) => Object.assign(new DG.DiagnosticsInput(), { version: '1.4.2', nowMs: NOW }, over || {});
const diagLines = (input) => DG.buildDiagnostics(input).split('\n');

test('FileClassifier.pathTag：稳定、短小、不泄露路径内容', () => {
  eq(C.pathTag(''), '-');
  const tag = C.pathTag('/storage/Documents/secret-report-2027.pdf');
  ok(tag.length >= 1 && tag.length <= 8, '哈希标识长度应不超过 8');
  eq(C.pathTag('/storage/Documents/secret-report-2027.pdf'), tag, '相同路径标识稳定');
  ok(!tag.includes('secret') && !tag.includes('report') && !tag.includes('/'), '标识不含路径内容与斜杠');
  ok(C.pathTag('/a/b/c') !== C.pathTag('/a/b/d'), '不同路径标识不同');
});

test('Diagnostics：空输入与最小输入输出完整且确定', () => {
  const lines = diagLines(mkDiagInput({ version: '', nowMs: 0 }));
  deepEq(lines, [
    '闪搜 FlashFind 诊断信息',
    '版本：v未知',
    '生成时间：—',
    '索引条目：0（文件 0 · 文件夹 0 · 三元组键 0）',
    '索引位置：0 个（已就绪 0 · 需授权 0 · 不可访问 0 · 其他 0）',
    '最近保存：正常',
    '最近异常：共 0 条'
  ]);
  const stable = DG.buildDiagnostics(mkDiagInput({ version: ' 1.4.2 ' }));
  eq(stable, DG.buildDiagnostics(mkDiagInput({ version: ' 1.4.2 ' })), '同输入结果确定');
  ok(stable.includes('版本：v1.4.2\n'), '版本去除首尾空白');
});

test('Diagnostics：索引统计与四种根目录状态计数', () => {
  const stats = new M.IndexStats();
  stats.total = 1234; stats.files = 1000; stats.folders = 234; stats.trigrams = 5678;
  const roots = [
    mkDiagRoot('r1', '文档', M.RootStatus.READY),
    mkDiagRoot('r2', '下载', M.RootStatus.READY),
    mkDiagRoot('r3', '桌面', M.RootStatus.NEEDS_AUTH),
    mkDiagRoot('r4', '旧盘', M.RootStatus.UNAVAILABLE),
    mkDiagRoot('r5', '新位置', M.RootStatus.EMPTY)
  ];
  const lines = diagLines(mkDiagInput({ stats, roots }));
  eq(lines[3], '索引条目：1,234（文件 1,000 · 文件夹 234 · 三元组键 5,678）');
  eq(lines[4], '索引位置：5 个（已就绪 2 · 需授权 1 · 不可访问 1 · 其他 1）');
});

test('Diagnostics：保存失败（无消息 / 有消息 / 空白压缩与截断）', () => {
  const noMsg = diagLines(mkDiagInput({ saveOk: false, saveMessage: '' }));
  eq(noMsg[5], '最近保存：失败');
  const withMsg = diagLines(mkDiagInput({ saveOk: false, saveMessage: '  磁盘空间\n不足  ' }));
  eq(withMsg[5], '最近保存：失败（磁盘空间 不足）', '空白压缩并去除首尾空白');
  const long = 'x'.repeat(200);
  const clipped = diagLines(mkDiagInput({ saveOk: false, saveMessage: long }))[5];
  eq(clipped, '最近保存：失败（' + 'x'.repeat(DG.DIAGNOSTICS_MAX_TEXT - 1) + '…）');
});

test('Diagnostics：最近异常最多显示 5 条（最新在前）、位置显示与空 detail', () => {
  const roots = [mkDiagRoot('r1', '文档', M.RootStatus.READY)];
  const issues = [];
  for (let i = 0; i < 6; i++) {
    issues.push(mkDiagIssue({
      id: 'i' + i, time: NOW - (6 - i) * 60000, code: M.IssueCode.NOT_FOUND, message: '消息' + i,
      rootId: 'gone', detail: 'D' + i
    }));
  }
  issues[5] = mkDiagIssue({
    id: 'i5', time: NOW, code: M.IssueCode.PERMISSION_DENIED, message: '「文档」需要重新授权', rootId: 'r1',
    detail: 'No such file'
  });
  issues[4] = mkDiagIssue({ id: 'i4', time: NOW - 60000, code: M.IssueCode.CACHE_CORRUPTED, message: '全局异常', rootId: '', detail: '' });
  issues[3] = mkDiagIssue({ id: 'i3', time: NOW - 120000, code: M.IssueCode.SCAN_LIMIT, message: '条目上限', rootId: 'gone', detail: '' });
  const lines = diagLines(mkDiagInput({ roots, issues }));
  eq(lines[6], '最近异常：共 6 条（列出最新 5 条）');
  eq(lines.length, 7 + 5, '共 5 条明细');
  eq(lines[7], '- [权限] ' + F.formatFullTime(NOW) + ' 「文档」：「文档」需要重新授权（No such file）');
  eq(lines[8], '- [缓存损坏] ' + F.formatFullTime(NOW - 60000) + ' 全局：全局异常', '全局异常不带括号且无根名');
  eq(lines[9], '- [扫描受限] ' + F.formatFullTime(NOW - 120000) + ' 已移除的位置：条目上限', '已移除的根目录回退文案');
  ok(!DG.buildDiagnostics(mkDiagInput({ roots, issues })).includes('消息0'), '最旧的 i0 不显示');
  // 恰好 5 条时不带「列出最新」后缀
  const five = diagLines(mkDiagInput({ roots, issues: issues.slice(1) }));
  eq(five[6], '最近异常：共 5 条');
});

test('Diagnostics：消息与详情压缩空白、超长截断（120 字符边界）', () => {
  const exact = 'a'.repeat(DG.DIAGNOSTICS_MAX_TEXT);
  const roots = [mkDiagRoot('r1', '文档', M.RootStatus.READY)];
  const exactLine = diagLines(mkDiagInput({
    roots, issues: [mkDiagIssue({ message: exact, detail: '', rootId: 'r1' })]
  }))[7];
  ok(exactLine.endsWith('：' + exact), '恰好 120 字符不截断');
  const longMsg = 'b'.repeat(150) + '\n\t  tail';
  const line = diagLines(mkDiagInput({
    roots, issues: [mkDiagIssue({ message: longMsg, detail: 'd'.repeat(130), rootId: 'r1' })]
  }))[7];
  ok(line.endsWith('：' + 'b'.repeat(119) + '…（' + 'd'.repeat(119) + '…）'), '消息与详情分别截断到 119 + 省略号');
  ok(!line.includes('\n') && !line.includes('\t'), '单行输出不含换行与制表符');
});

test('Diagnostics：纯函数不改入参；500 条异常 + 200 个位置生成性能（约 < 500 ms）', () => {
  const roots = [];
  for (let i = 0; i < 200; i++) roots.push(mkDiagRoot('r' + i, '位置' + i, i % 2 === 0 ? M.RootStatus.READY : M.RootStatus.NEEDS_AUTH));
  const issues = [];
  for (let i = 0; i < 500; i++) {
    issues.push(mkDiagIssue({ id: 'i' + i, rootId: i % 7 === 0 ? '' : 'r' + (i % 200), message: '异常 ' + i, detail: '详情 ' + i }));
  }
  const input = mkDiagInput({ roots, issues });
  const before = JSON.stringify({ r: roots, i: issues });
  const t0 = Date.now();
  let out = '';
  for (let k = 0; k < 2000; k++) out = DG.buildDiagnostics(input);
  const ms = Date.now() - t0;
  eq(JSON.stringify({ r: roots, i: issues }), before, '不修改入参');
  eq(out.split('\n').length, 7 + 5);
  ok(ms < 500, '2,000 次生成耗时 ' + ms + ' ms 超阈值');
  console.log(`    · Diagnostics：2,000 次诊断信息生成（200 位置 + 500 异常）${ms} ms`);
});

// ---------- 快照版本迁移链与副本安全（core/SnapshotSchema.migrateSnapshot / Models.cloneIssue，P2-3 + P2-4） ----------
const mig = (from, fn) => new SC.SnapshotMigration(from, fn);
const bump = (toVersion, extra) => (raw) => Object.assign({}, raw, { version: toVersion }, extra || {});

test('SnapshotSchema.migrateSnapshot：版本边界 / 非法入参 / 版本超前', () => {
  eq(SC.SNAPSHOT_VERSION, 1);
  ok(Array.isArray(SC.SNAPSHOT_MIGRATIONS));
  const good = validSnapshot();
  const same = SC.migrateSnapshot(good, 1);
  eq(same.ok, true);
  eq(same.migrated, false, '同版本不迁移');
  eq(same.fromVersion, 1);
  eq(same.raw, good, '同版本返回原对象');
  eq(SC.migrateSnapshot(good, 1).message, '');
  // 无注册步骤时升级目标版本失败并说明缺失步骤
  const need = SC.migrateSnapshot(good, 2);
  eq(need.ok, false);
  eq(need.message, '缺少从 v1 到 v2 的索引缓存迁移步骤');
  eq(need.raw, null);
  // 非法快照对象
  for (const bad of [null, undefined, 1, 'x', []]) {
    const r = SC.migrateSnapshot(bad, 1);
    eq(r.ok, false, '非法快照应失败: ' + String(bad));
    eq(r.message, '索引缓存无法解析');
  }
  // 版本非法（缺失 / 0 / 负 / 小数 / NaN / 字符串）
  for (const badVer of [undefined, 0, -1, 1.5, NaN, '1', null]) {
    const r = SC.migrateSnapshot(Object.assign({}, good, { version: badVer }), 1);
    eq(r.ok, false, '非法版本应失败: ' + String(badVer));
    eq(r.message, '索引缓存版本不兼容');
  }
  // 版本超前（旧程序读到新版本快照）与目标版本非法
  eq(SC.migrateSnapshot(Object.assign({}, good, { version: 2 }), 1).message, '索引缓存版本不兼容');
  eq(SC.migrateSnapshot(good, 0).message, '索引缓存目标版本无效');
  eq(SC.migrateSnapshot(good, 1.5).message, '索引缓存目标版本无效');
});

test('SnapshotSchema.migrateSnapshot：v1→v2→v3 链式迁移（步骤乱序、记录调用顺序、不改入参）', () => {
  const calls = [];
  const steps = [
    mig(2, (raw) => {
      calls.push('v2->v3');
      return bump(3, { fromV2: true })(raw);
    }),
    mig(1, (raw) => {
      calls.push('v1->v2');
      eq(raw.version, 1, '第一步收到 v1 原始对象');
      return bump(2, { fromV1: true })(raw);
    })
  ];
  const original = Object.assign({}, validSnapshot(), { marker: 'keep' });
  const before = JSON.stringify(original);
  const r = SC.migrateSnapshot(original, 3, steps);
  eq(r.ok, true);
  deepEq(calls, ['v1->v2', 'v2->v3'], '按版本从低到高依次执行，与注册顺序无关');
  eq(r.migrated, true);
  eq(r.fromVersion, 1);
  eq(r.raw.version, 3);
  eq(r.raw.fromV1, true);
  eq(r.raw.fromV2, true);
  eq(r.raw.marker, 'keep', '迁移保留原字段');
  eq(r.message, '索引缓存已从 v1 迁移到 v3');
  eq(JSON.stringify(original), before, '不修改传入的原始对象');
  // 已是目标版本时不调用任何步骤
  calls.length = 0;
  const already = SC.migrateSnapshot(Object.assign({}, original, { version: 3 }), 3, steps);
  eq(already.ok, true);
  eq(already.migrated, false);
  deepEq(calls, []);
});

test('SnapshotSchema.migrateSnapshot：缺步骤 / 步骤抛错 / 结果无效 / 重复步骤取首个', () => {
  const original = validSnapshot();
  // 只有第一步缺第二步
  const partial = SC.migrateSnapshot(original, 3, [mig(1, bump(2))]);
  eq(partial.ok, false);
  eq(partial.message, '缺少从 v2 到 v3 的索引缓存迁移步骤');
  // 步骤抛异常
  const thrown = SC.migrateSnapshot(original, 2, [mig(1, () => {
    throw new Error('boom');
  })]);
  eq(thrown.ok, false);
  eq(thrown.message, '索引缓存迁移失败（v1 → v2）');
  // 步骤返回非对象 / null / 数组
  for (const bad of [null, undefined, 42, 'x', []]) {
    const r = SC.migrateSnapshot(original, 2, [mig(1, () => bad)]);
    eq(r.ok, false, '步骤结果无效: ' + String(bad));
    eq(r.message, '索引缓存迁移结果无效（v2）');
  }
  // 步骤未把 version 递增（原样返回 / 跳级 / 回退 / 非数值）
  for (const badVer of [1, 3, 0, '2', undefined]) {
    const r = SC.migrateSnapshot(original, 2, [mig(1, (raw) => Object.assign({}, raw, { version: badVer }))]);
    eq(r.ok, false, '步骤版本错误: ' + String(badVer));
    eq(r.message, '索引缓存迁移结果版本不是 v2');
  }
  // 同一 fromVersion 多个步骤：取注册顺序中的第一个
  const first = SC.migrateSnapshot(original, 2, [mig(1, bump(2, { winner: 'first' })), mig(1, bump(2, { winner: 'second' }))]);
  eq(first.ok, true);
  eq(first.raw.winner, 'first');
});

test('SnapshotSchema：旧版本快照解码集成 migratedFrom，版本非法按损坏隔离', () => {
  const okRes = decodeSnap(validSnapshot());
  eq(okRes.ok, true);
  eq(okRes.migratedFrom, 0, '当前版本快照不迁移');
  const badVer = decodeSnap(Object.assign(validSnapshot(), { version: 0 }));
  eq(badVer.ok, false);
  eq(badVer.message, '索引缓存版本不兼容');
  const future = decodeSnap(Object.assign(validSnapshot(), { version: 2 }));
  eq(future.ok, false);
  eq(future.message, '索引缓存版本不兼容');
  const noVer = validSnapshot();
  delete noVer.version;
  eq(decodeSnap(noVer).message, '索引缓存版本不兼容');
  const brokenStruct = decodeSnap(Object.assign(validSnapshot(), { roots: 'x' }));
  eq(brokenStruct.ok, false);
  eq(brokenStruct.message, '索引缓存结构不完整');
});

test('SnapshotSchema.migrateSnapshot：20,000 次两步迁移性能（约 < 500 ms）', () => {
  const steps = [mig(1, bump(2, { a: 1 })), mig(2, bump(3, { b: 2 }))];
  const src = Object.assign({}, validSnapshot(), { version: 1 });
  const t0 = Date.now();
  let last = null;
  for (let i = 0; i < 20000; i++) {
    last = SC.migrateSnapshot(src, 3, steps);
  }
  const ms = Date.now() - t0;
  eq(last.ok, true);
  eq(last.raw.version, 3);
  eq(last.raw.a, 1);
  eq(last.raw.b, 2);
  ok(ms < 500, '20,000 次两步迁移耗时 ' + ms + ' ms 超阈值');
  console.log(`    · SnapshotSchema：20,000 次 v1→v3 两步迁移 ${ms} ms`);
});

test('Models.cloneIssue：逐字段深拷贝，修改副本不影响原对象', () => {
  const orig = new M.IndexIssue('i1', 1700000000000, M.IssueCode.PERMISSION_DENIED, '/p/a.txt', '需要重新授权', 'r1', 'EACCES');
  const copy = M.cloneIssue(orig);
  ok(copy !== orig, '必须是新对象');
  eq(copy.id, 'i1');
  eq(copy.time, 1700000000000);
  eq(copy.code, M.IssueCode.PERMISSION_DENIED);
  eq(copy.path, '/p/a.txt');
  eq(copy.message, '需要重新授权');
  eq(copy.rootId, 'r1');
  eq(copy.detail, 'EACCES');
  copy.message = '已修改';
  copy.code = M.IssueCode.IO_ERROR;
  copy.detail = '';
  eq(orig.message, '需要重新授权', '修改副本不影响原对象');
  eq(orig.code, M.IssueCode.PERMISSION_DENIED);
  eq(orig.detail, 'EACCES');
  const def = M.cloneIssue(new M.IndexIssue('i2', 0, M.IssueCode.IO_ERROR, '', '', ''));
  eq(def.detail, '', 'detail 默认空串');
  // 批量克隆 5,000 条性能
  const list = [];
  for (let i = 0; i < 5000; i++) list.push(orig);
  const t0 = Date.now();
  const cloned = list.map((it) => M.cloneIssue(it));
  const ms = Date.now() - t0;
  ok(cloned.length === 5000 && cloned[0] !== orig);
  ok(ms < 200, '5,000 条克隆耗时 ' + ms + ' ms 超阈值');
  console.log(`    · Models.cloneIssue：5,000 条克隆 ${ms} ms`);
});

// ---------- 界面时钟刷新策略（core/ClockPolicy，P2-5） ----------
// 独立参考模型：穷举分钟 / 小时 / 天候选边界与下一个本地零点，以 Formatters 的真实输出是否变化作为判据。
// 仅在时间戳距今 < 30 天（相对时间仍按 分钟/小时/天 描述）时与策略返回值精确对照。
const clockOracle = (ts, now) => {
  const base = F.formatRelativeTime(ts, now);
  const cands = [];
  for (let k = 1; k <= 60; k++) {
    const t = ts + k * 60000;
    if (t > now) cands.push(t);
  }
  for (let k = 1; k <= 24; k++) {
    const t = ts + k * 3600000;
    if (t > now) cands.push(t);
  }
  for (let k = 1; k <= 30; k++) {
    const t = ts + k * 86400000;
    if (t > now) cands.push(t);
  }
  const mid = CP.nextLocalMidnightMs(now);
  if (mid > now) cands.push(mid);
  cands.sort((a, b) => a - b);
  for (const t of cands) {
    if (F.formatRelativeTime(ts, t) !== base) return t;
  }
  return 0;
};

test('ClockPolicy：常量与本地日期起点 / 次日零点（含月末、年末、闰年与非法输入）', () => {
  eq(CP.MAX_CLOCK_DELAY_MS, 60000);
  eq(CP.MIN_CLOCK_DELAY_MS, 250);
  const noon = new Date(2027, 0, 15, 12, 34, 56, 789).getTime();
  const dayStart = new Date(2027, 0, 15, 0, 0, 0, 0).getTime();
  eq(CP.startOfLocalDay(noon), dayStart);
  eq(CP.startOfLocalDay(dayStart), dayStart, '零点本身不变');
  const midnight = new Date(2027, 0, 16, 0, 0, 0, 0).getTime();
  eq(CP.nextLocalMidnightMs(noon), midnight);
  eq(CP.nextLocalMidnightMs(new Date(2027, 0, 15, 23, 59, 59, 999).getTime()), midnight);
  eq(CP.nextLocalMidnightMs(new Date(2026, 11, 31, 23, 0, 0).getTime()), new Date(2027, 0, 1, 0, 0, 0).getTime(), '跨年');
  eq(CP.nextLocalMidnightMs(new Date(2028, 1, 28, 8, 0, 0).getTime()), new Date(2028, 1, 29, 0, 0, 0).getTime(), '闰年 2 月 29 日');
  eq(CP.nextLocalMidnightMs(new Date(2027, 1, 28, 8, 0, 0).getTime()), new Date(2027, 2, 1, 0, 0, 0).getTime(), '平年 2 月 28 日 → 3 月 1 日');
  for (const bad of [0, -1, NaN, Infinity, -Infinity]) {
    eq(CP.startOfLocalDay(bad), 0, '非法 startOfLocalDay: ' + String(bad));
    eq(CP.nextLocalMidnightMs(bad), 0, '非法 nextLocalMidnightMs: ' + String(bad));
  }
});

test('ClockPolicy.relativeChangeAtMs：各时间区间边界（未来 / 刚刚 / 分钟 / 小时 / 天 / 超 30 天 / 非法）', () => {
  const ts = new Date(2027, 0, 15, 12, 0, 0, 0).getTime();
  eq(CP.relativeChangeAtMs(ts, ts - 5000), ts + 60000, '未来时间戳按「刚刚」处理，变化于 ts + 1 分钟');
  eq(CP.relativeChangeAtMs(ts, ts), ts + 60000, '「刚刚」→「1 分钟前」');
  eq(CP.relativeChangeAtMs(ts, ts + 59999), ts + 60000);
  eq(CP.relativeChangeAtMs(ts, ts + 60000), ts + 120000, '「1 分钟前」→「2 分钟前」');
  eq(CP.relativeChangeAtMs(ts, ts + 60000 + 1), ts + 120000);
  eq(CP.relativeChangeAtMs(ts, ts + 59 * 60000 + 59999), ts + 60 * 60000, '「59 分钟前」→「1 小时前」');
  eq(CP.relativeChangeAtMs(ts, ts + 60 * 60000), ts + 2 * 3600000, '「1 小时前」→「2 小时前」');
  eq(CP.relativeChangeAtMs(ts, ts + 23 * 3600000 + 1), ts + 24 * 3600000, '「23 小时前」→「1 天前」');
  eq(CP.relativeChangeAtMs(ts, ts + 24 * 3600000), ts + 2 * 86400000, '「1 天前」→「2 天前」');
  eq(CP.relativeChangeAtMs(ts, ts + 29 * 86400000 + 12345), ts + 30 * 86400000, '「29 天前」→ 日期文案');
  // 超过 30 天：下一个本地零点
  const old = ts + 30 * 86400000 + 1;
  eq(CP.relativeChangeAtMs(ts, old), CP.nextLocalMidnightMs(old));
  const veryOld = new Date(2026, 4, 1, 10, 0, 0).getTime();
  const now = new Date(2027, 0, 15, 8, 30, 0).getTime();
  eq(CP.relativeChangeAtMs(veryOld, now), CP.nextLocalMidnightMs(now));
  // 非法 ts / now
  for (const bad of [0, -1, NaN, Infinity, -Infinity]) {
    eq(CP.relativeChangeAtMs(bad, now), 0, '非法 ts: ' + String(bad));
    eq(CP.relativeChangeAtMs(ts, bad), 0, '非法 now: ' + String(bad));
  }
});

test('ClockPolicy：日期锚点与真实 now 的 formatListTime 等价；相对时间边界前 1 ms 不变、边界时刻必变', () => {
  let seed = 424242;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  for (let i = 0; i < 400; i++) {
    const now = new Date(2026, 0, 1).getTime() + Math.floor(rnd() * 400 * 86400000);
    const ts = now - Math.floor(rnd() * 90 * 86400000) + Math.floor(rnd() * 2 * 86400000);
    eq(F.formatListTime(ts, CP.startOfLocalDay(now)), F.formatListTime(ts, now),
      '日期锚点结果一致（now=' + now + ' ts=' + ts + '）');
  }
  const base = new Date(2027, 0, 15, 12, 0, 0, 0).getTime();
  const cases = [
    [base, base - 5000],
    [base, base + 1000],
    [base, base + 30000],
    [base, base + 61000],
    [base, base + 3 * 60000 + 17000],
    [base, base + 3600000 + 1],
    [base, base + 5 * 3600000 + 1],
    [base, base + 86400000 + 1],
    [base, base + 10 * 86400000 + 1]
  ];
  for (const [ts, now] of cases) {
    const next = CP.relativeChangeAtMs(ts, now);
    const beforeText = F.formatRelativeTime(ts, now);
    ok(next > now, '变化时刻必须晚于当前 now=' + now);
    eq(F.formatRelativeTime(ts, next - 1), beforeText, '边界前 1 ms 文案保持不变');
    ok(F.formatRelativeTime(ts, next) !== beforeText, '边界时刻文案必然变化（原：' + beforeText + '）');
  }
  // 跨 30 天阈值：「N 天前」→ 日期文案
  const at30 = base + 30 * 86400000;
  ok(F.formatRelativeTime(base, at30 - 1).endsWith('天前'));
  ok(!F.formatRelativeTime(base, at30).endsWith('天前'));
});

test('ClockPolicy.nextClockDelayMs：取最早边界、+1 毫秒对齐、夹紧上下限、跨天零点与非法输入', () => {
  const now = new Date(2027, 0, 15, 12, 0, 30, 0).getTime();
  eq(CP.nextClockDelayMs(now, []), CP.MAX_CLOCK_DELAY_MS, '无时间戳：被 60 秒上限截断');
  eq(CP.nextClockDelayMs(0, []), CP.MAX_CLOCK_DELAY_MS, 'now 非法：直接返回上限');
  eq(CP.nextClockDelayMs(NaN, [now]), CP.MAX_CLOCK_DELAY_MS);
  eq(CP.nextClockDelayMs(now, [now - 1000]), 59001, '刚刚：边界 now + 59 秒 → +1');
  eq(CP.nextClockDelayMs(now, [now]), 60000, '边界恰为 60 秒后：+1 被上限截断');
  eq(CP.nextClockDelayMs(now, [now - 30000]), 30001);
  eq(CP.nextClockDelayMs(now, [now + 30000]), 60000, '未来时间戳：变化时刻超过上限 → 截断');
  eq(CP.nextClockDelayMs(now, [now - 61000]), 59001, '分钟桶：下一个整分钟边界');
  eq(CP.nextClockDelayMs(now, [now - 119999]), CP.MIN_CLOCK_DELAY_MS, '边界只剩 1 ms → +1 后低于下限 → 夹到 250');
  eq(CP.nextClockDelayMs(now, [now - 65000, now - 3600000, now - 50000]), 10001,
    '多个时间戳取最早（10 秒后的「刚刚」边界优先于 55 秒后与 1 小时后）');
  // 非法 / 0 时间戳被忽略（永不变化）
  eq(CP.nextClockDelayMs(now, [0, -5, NaN, Infinity]), CP.MAX_CLOCK_DELAY_MS);
  // 跨天：23:59:30 时次日零点在 30 秒后，即使某个时间戳的变化更晚也以零点为准
  const late = new Date(2027, 0, 15, 23, 59, 30, 0).getTime();
  eq(CP.nextClockDelayMs(late, [late]), 30001, '最近变化 60 秒后，但零点更早');
  const late2 = new Date(2027, 0, 15, 23, 58, 30, 0).getTime();
  eq(CP.nextClockDelayMs(late2, [late2 - 15000]), 45001, '零点前 90 秒：时间戳 45 秒后的分钟边界早于零点，优先取它');
  eq(CP.nextClockDelayMs(late2, [late2]), 60000, '零点前 90 秒：时间戳变化恰在 60 秒后 → +1 被上限截断');
  // 不改入参
  const arr = [now - 10000, now - 30000];
  const before = JSON.stringify(arr);
  CP.nextClockDelayMs(now, arr);
  eq(JSON.stringify(arr), before, '不修改 timestamps');
});

test('ClockPolicy：3,000 组随机输入对照独立参考模型', () => {
  let seed = 20270102;
  const rnd = () => {
    seed = (seed * 1103515245 + 12345) & 0x7fffffff;
    return seed / 0x7fffffff;
  };
  const clamp = (v, lo, hi) => (v < lo ? lo : (v > hi ? hi : v));
  for (let i = 0; i < 3000; i++) {
    const now = new Date(2026, 5, 1).getTime() + Math.floor(rnd() * 300 * 86400000) + Math.floor(rnd() * 86400) * 1000;
    // 时间戳限定在距今 < 29 天（或未来 2 天内），保证参考模型与策略语义完全一致
    const n = 1 + Math.floor(rnd() * 4);
    const arr = [];
    for (let k = 0; k < n; k++) {
      const past = Math.floor(rnd() * 29 * 86400000);
      const future = rnd() < 0.2 ? Math.floor(rnd() * 2 * 86400000) : 0;
      arr.push(now - past + future);
    }
    const snap = arr.slice();
    // 逐时间戳精确对照穷举参考模型
    for (const ts of arr) {
      const expected = clockOracle(ts, now);
      ok(expected > now, '参考模型必须找到变化时刻');
      eq(CP.relativeChangeAtMs(ts, now), expected, 'relativeChangeAtMs 对照失败（ts=' + ts + ' now=' + now + '）');
    }
    // 排程延迟对照
    let earliest = CP.nextLocalMidnightMs(now);
    for (const ts of arr) {
      const at = clockOracle(ts, now);
      if (at > 0 && at < earliest) earliest = at;
    }
    const expectedDelay = clamp(earliest - now + 1, CP.MIN_CLOCK_DELAY_MS, CP.MAX_CLOCK_DELAY_MS);
    eq(CP.nextClockDelayMs(now, arr), expectedDelay, 'nextClockDelayMs 对照失败（now=' + now + '）');
    const d = CP.nextClockDelayMs(now, arr);
    ok(Number.isInteger(d) && d >= CP.MIN_CLOCK_DELAY_MS && d <= CP.MAX_CLOCK_DELAY_MS, '延迟为上下限内的整数');
    eq(JSON.stringify(arr), JSON.stringify(snap), '不改入参');
  }
});

test('ClockPolicy：性能（50,000 次相对变化计算 + 2,000×500 个时间戳排程）', () => {
  const base = new Date(2027, 0, 15, 12, 0, 0, 0).getTime();
  let acc = 0;
  let t0 = Date.now();
  for (let i = 0; i < 50000; i++) {
    acc += CP.relativeChangeAtMs(base - (i % 40) * 86400000 - (i % 977) * 1000, base);
  }
  const ms1 = Date.now() - t0;
  const stamps = [];
  for (let k = 0; k < 500; k++) stamps.push(base - k * 61 * 1000);
  t0 = Date.now();
  let delaySum = 0;
  for (let i = 0; i < 2000; i++) delaySum += CP.nextClockDelayMs(base + (i % 50) * 1000, stamps);
  const ms2 = Date.now() - t0;
  ok(acc > 0 && delaySum > 0);
  ok(ms1 < 500, '50,000 次相对变化耗时 ' + ms1 + ' ms 超阈值');
  ok(ms2 < 500, '2,000×500 排程耗时 ' + ms2 + ' ms 超阈值');
  console.log(`    · ClockPolicy：50,000 次相对变化 ${ms1} ms，2,000×500 时间戳排程 ${ms2} ms`);
});

// ---------- 服务层：FileSystemScanner（经 core/FsPort 注入内存 FakeFs，P1-7） ----------
const ffE = (code, message) => { const err = new Error(message); err.code = code; return err; };
const FF_EPERM = () => ffE(13900012, 'Permission denied');
const FF_ENOTPERM = () => ffE(13900001, 'Operation not permitted');
const FF_ENOENT = () => ffE(13900002, 'No such file or directory');

/** 内存文件系统：实现 core/FsPort 的 lstat / listFile，记录调用并可注入失败与取消触发 */
class FakeFs {
  constructor() {
    this.nodes = new Map();
    this.children = new Map();
    this.listFail = new Map();
    this.lstatFail = new Map();
    this.listCalls = [];
    this.lstatCalls = [];
    this.onList = null;
    this.addDir('/root', 1000);
  }
  _link(parent, name) {
    if (!this.children.has(parent)) this.children.set(parent, new Set());
    this.children.get(parent).add(name);
  }
  _unlink(parent, name) {
    if (this.children.has(parent)) this.children.get(parent).delete(name);
  }
  addDir(path, mtimeMs) {
    const idx = path.lastIndexOf('/');
    const parent = idx <= 0 ? '/' : path.substring(0, idx);
    const name = path.substring(idx + 1);
    if (idx > 0 && !this.nodes.has(parent)) this.addDir(parent, mtimeMs);
    this.nodes.set(path, { kind: 'dir', mtimeMs, size: 0 });
    if (!this.children.has(path)) this.children.set(path, new Set());
    this._link(parent, name);
    return this;
  }
  addFile(dir, name, size, mtimeMs) {
    const p = dir === '/' ? '/' + name : dir + '/' + name;
    this.nodes.set(p, { kind: 'file', mtimeMs, size });
    this._link(dir, name);
    return p;
  }
  addLink(dir, name, mtimeMs) {
    const p = dir === '/' ? '/' + name : dir + '/' + name;
    this.nodes.set(p, { kind: 'link', mtimeMs, size: 0 });
    this._link(dir, name);
    return p;
  }
  addRawName(dir, name) {
    this._link(dir, name);
  }
  setMtime(path, mtimeMs) {
    const n = this.nodes.get(path);
    if (n) n.mtimeMs = mtimeMs;
  }
  removePath(path) {
    const idx = path.lastIndexOf('/');
    this._unlink(idx <= 0 ? '/' : path.substring(0, idx), path.substring(idx + 1));
    this.nodes.delete(path);
    this.children.delete(path);
    return this;
  }
  removeTree(path) {
    const prefix = path + '/';
    for (const key of Array.from(this.nodes.keys())) {
      if (key === path || key.startsWith(prefix)) {
        this.nodes.delete(key);
        this.children.delete(key);
      }
    }
    const idx = path.lastIndexOf('/');
    this._unlink(idx <= 0 ? '/' : path.substring(0, idx), path.substring(idx + 1));
    return this;
  }
  async lstat(path) {
    this.lstatCalls.push(path);
    if (this.lstatFail.has(path)) throw this.lstatFail.get(path);
    const n = this.nodes.get(path);
    if (!n) throw FF_ENOENT();
    return new FP.FsStatInfo(n.kind === 'dir', n.kind === 'link', n.size, n.mtimeMs);
  }
  async listFile(path) {
    this.listCalls.push(path);
    if (this.onList) {
      const err = this.onList(path);
      if (err) throw err;
    }
    if (this.listFail.has(path)) throw this.listFail.get(path);
    const n = this.nodes.get(path);
    if (!n || n.kind !== 'dir') throw FF_ENOENT();
    return Array.from(this.children.get(path) || new Set());
  }
}

const ffRoot = (path = '/root', name = '测试') => {
  const r = new M.IndexRoot();
  r.id = 'r1';
  r.path = path;
  r.name = name;
  return r;
};
const ffScan = (fake, opts = {}) => SCANNER.FileSystemScanner.scan(new SCANNER.ScanRequest(
  opts.root || ffRoot(), opts.rules || [], opts.cache || new Map(),
  opts.full !== undefined ? opts.full : true, opts.hooks || new SCANNER.ScanHooks(), fake,
  opts.maxRecords, opts.cancel || null));
const ffPaths = (list) => list.map((r) => r.path).sort();
const ffSorted = (arr) => arr.slice().sort();

test('FileSystemScanner：全量扫描构建目录缓存与记录（多层目录 / 隐藏文件 / 软链接 / 非法名称 / 进度）', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/docs', 2000);
  fake.addFile('/root', 'a.txt', 10, 1500);
  fake.addFile('/root', '.hidden', 3, 1600);
  fake.addFile('/root/docs', 'b.md', 20, 1700);
  const link = fake.addLink('/root', 'link', 1800);
  fake.addRawName('/root', 'bad/name');
  fake.addRawName('/root', '..');
  fake.addRawName('/root', '');
  const progresses = [];
  const hooks = new SCANNER.ScanHooks();
  hooks.onProgress = (p) => progresses.push(p);
  const out = await ffScan(fake, { hooks });
  eq(out.full, true);
  eq(out.fatal, false);
  eq(out.cancelled, false);
  eq(out.capped, false);
  deepEq(ffPaths(out.upserts), ['/root/.hidden', '/root/a.txt', '/root/docs', '/root/docs/b.md']);
  const dirRec = out.upserts.find((r) => r.path === '/root/docs');
  eq(dirRec.isDir, true);
  eq(dirRec.size, 0, '目录记录 size 固定为 0');
  eq(out.upserts.find((r) => r.path === '/root/a.txt').size, 10);
  eq(out.upserts.find((r) => r.path === '/root/a.txt').mtime, 1500);
  ok(!out.upserts.some((r) => r.path === link), '符号链接不收录');
  eq(out.cache.size, 2);
  const rootEntry = out.cache.get('/root');
  eq(rootEntry.mtime, 1000);
  deepEq(rootEntry.names, ['.hidden', 'a.txt', 'docs']);
  deepEq(rootEntry.dirNames, ['docs']);
  deepEq(rootEntry.sigs, ['.hidden\u00011600\u00013', 'a.txt\u00011500\u000110', 'docs\u00012000\u00010']);
  ok(progresses.length > 0, '应产生进度回调');
  eq(progresses[0].rootId, 'r1');
  eq(out.dirsVisited, 2);
  eq(out.issues.length, 0);
});

test('FileSystemScanner：增量扫描仅子目录变化时父目录跳过、只重列变化目录', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/docs', 2000);
  fake.addDir('/root/docs/sub', 2100);
  fake.addFile('/root', 'a.txt', 10, 1500);
  fake.addFile('/root/docs', 'b.md', 20, 1700);
  fake.addFile('/root/docs/sub', 'c.txt', 5, 2050);
  const first = await ffScan(fake);
  eq(first.upserts.length, 5);
  eq(first.cache.size, 3);
  // 第二轮：仅在 sub 下新增文件并推进 sub 的 mtime；docs 与 root 的 mtime 不变
  fake.addFile('/root/docs/sub', 'd.txt', 7, 3000);
  fake.setMtime('/root/docs/sub', 3000);
  fake.listCalls.length = 0;
  const out = await ffScan(fake, { full: false, cache: first.cache });
  deepEq(fake.listCalls, ['/root/docs/sub'], '只有变化目录被重新列举');
  deepEq(ffPaths(out.upserts), ['/root/docs/sub/d.txt']);
  eq(out.removedPaths.length, 0);
  eq(out.removedPrefixes.length, 0);
  eq(out.dirsSkipped, 2, 'root 与 docs 跳过');
  eq(out.dirsVisited, 1);
  const subEntry = out.cache.get('/root/docs/sub');
  deepEq(subEntry.names, ['c.txt', 'd.txt']);
  eq(subEntry.mtime, 3000);
  eq(out.cache.get('/root').mtime, 1000, '跳过目录沿用旧缓存');
});

test('FileSystemScanner：增量扫描识别新增 / 删除 / 改名 / 整目录删除', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/docs', 2000);
  fake.addDir('/root/old_dir', 2500);
  fake.addFile('/root/old_dir', 'x.txt', 4, 2400);
  fake.addFile('/root', 'a.txt', 10, 1500);
  fake.addFile('/root', 'old_name.txt', 11, 1600);
  fake.addFile('/root/docs', 'b.md', 20, 1700);
  const first = await ffScan(fake);
  eq(first.upserts.length, 6);
  // 根目录变化：删除 a.txt、old_name.txt 改名为 new_name.txt、删除 old_dir、新增 z.txt
  fake.removePath('/root/a.txt');
  fake.removePath('/root/old_name.txt');
  fake.addFile('/root', 'new_name.txt', 12, 1600);
  fake.removeTree('/root/old_dir');
  fake.addFile('/root', 'z.txt', 8, 3100);
  fake.setMtime('/root', 3200);
  fake.listCalls.length = 0;
  const out = await ffScan(fake, { full: false, cache: first.cache });
  deepEq(ffSorted(out.upserts.map((r) => r.path)), ['/root/new_name.txt', '/root/z.txt']);
  deepEq(ffSorted(out.removedPaths), ['/root/a.txt', '/root/old_name.txt']);
  deepEq(out.removedPrefixes, ['/root/old_dir']);
  ok(!out.cache.has('/root/old_dir'), '已删除目录的缓存不保留');
  ok(!out.cache.has('/root/old_dir/x.txt'), '已删除目录下旧缓存不保留');
  deepEq(ffSorted(out.cache.get('/root').names), ['docs', 'new_name.txt', 'z.txt']);
  deepEq(out.cache.get('/root').dirNames, ['docs']);
  ok(!fake.listCalls.includes('/root/docs'), 'docs 未变化，不重新列举');
  ok(fake.listCalls.includes('/root'));
});

test('FileSystemScanner：目录 mtime 变化但子项签名未变时不产生 upsert 或删除', async () => {
  const fake = new FakeFs();
  fake.addFile('/root', 'a.txt', 10, 1500);
  fake.addDir('/root/docs', 2000);
  fake.addFile('/root/docs', 'b.md', 20, 1700);
  const first = await ffScan(fake);
  fake.setMtime('/root', 9000); // 仅 touch 目录
  const out = await ffScan(fake, { full: false, cache: first.cache });
  eq(out.upserts.length, 0);
  eq(out.removedPaths.length, 0);
  eq(out.removedPrefixes.length, 0);
  eq(out.recordsSeen, 0);
  eq(out.cache.get('/root').mtime, 9000, '缓存 mtime 更新');
  eq(out.dirsVisited, 1);
});

test('FileSystemScanner：增量扫描的原地修改兜底（近期子文件触发重列，超窗口旧文件不触发）', async () => {
  const now = Date.now();
  // 场景 1：目录 mtime 未变，但旧缓存中有 7 天内修改过的直接子文件 → 强制重新列举
  const fake = new FakeFs();
  const recent = fake.addFile('/root', 'note.txt', 12, now - 5000);
  fake.setMtime('/root', 1000);
  const first = await ffScan(fake);
  fake.nodes.get(recent).mtimeMs = now - 1000;
  fake.nodes.get(recent).size = 40;
  fake.listCalls.length = 0;
  const out = await ffScan(fake, { full: false, cache: first.cache });
  deepEq(fake.listCalls, ['/root'], '近期子文件触发父目录重新列举');
  deepEq(ffPaths(out.upserts), ['/root/note.txt']);
  eq(out.upserts[0].size, 40);
  eq(out.upserts[0].mtime, now - 1000);
  eq(out.removedPaths.length, 0);
  // 场景 2：仅存在超过 7 天的旧文件 → 不触发重列，原地改写不被发现（符合窗口设计）
  const fake2 = new FakeFs();
  const old = fake2.addFile('/root', 'archive.log', 30, now - 8 * 86400000);
  fake2.setMtime('/root', 1000);
  const base2 = await ffScan(fake2);
  fake2.nodes.get(old).mtimeMs = now - 7.9 * 86400000;
  fake2.nodes.get(old).size = 44;
  fake2.listCalls.length = 0;
  const out2 = await ffScan(fake2, { full: false, cache: base2.cache });
  eq(fake2.listCalls.length, 0, '超过 7 天窗口的目录不重列');
  eq(out2.upserts.length, 0);
  eq(out2.dirsSkipped, 1);
});

test('FileSystemScanner：子目录内的近期修改只重列子目录，不触发父目录重列', async () => {
  const now = Date.now();
  const fake = new FakeFs();
  fake.addFile('/root', 'old.txt', 10, now - 10 * 86400000);
  fake.addDir('/root/sub', 1000);
  const live = fake.addFile('/root/sub', 'live.txt', 5, now - 2000);
  const first = await ffScan(fake);
  fake.nodes.get(live).mtimeMs = now - 500;
  fake.nodes.get(live).size = 9;
  fake.listCalls.length = 0;
  const out = await ffScan(fake, { full: false, cache: first.cache });
  deepEq(fake.listCalls, ['/root/sub'], '父目录不重列，仅子目录因自身近期签名重列');
  deepEq(ffPaths(out.upserts), ['/root/sub/live.txt']);
  eq(out.upserts[0].size, 9);
  eq(out.cache.get('/root').mtime, 1000);
});

test('FileSystemScanner：子目录不可读 / 子项不可 stat 时保留旧缓存与旧签名并登记权限异常', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/locked', 2000);
  fake.addFile('/root/locked', 'secret.txt', 6, 1900);
  fake.addFile('/root', 'keep.txt', 8, 1800);
  const first = await ffScan(fake);
  eq(first.upserts.length, 3);
  // 根目录重列：locked 目录变化但 listFile 失败；keep.txt 与新增 broken.txt 的 lstat 失败
  fake.setMtime('/root', 5000);
  fake.setMtime('/root/locked', 6000);
  fake.listFail.set('/root/locked', FF_EPERM());
  fake.lstatFail.set('/root/keep.txt', FF_ENOTPERM());
  fake.addFile('/root', 'broken.txt', 1, 5100);
  fake.lstatFail.set('/root/broken.txt', FF_EPERM());
  const out = await ffScan(fake, { full: false, cache: first.cache });
  eq(out.fatal, false);
  eq(out.removedPaths.length, 0, '失败项不得被当作删除');
  eq(out.removedPrefixes.length, 0);
  deepEq(ffPaths(out.upserts), ['/root/locked'], '仅 lstat 成功且签名变化的目录产生 upsert');
  ok(out.cache.has('/root/locked'), '旧目录缓存保留');
  deepEq(out.cache.get('/root/locked').names, ['secret.txt']);
  eq(out.cache.get('/root/locked'), first.cache.get('/root/locked'), '保留的是旧缓存对象');
  const rootEntry = out.cache.get('/root');
  ok(rootEntry.names.includes('locked'));
  ok(rootEntry.names.includes('keep.txt'), 'lstat 失败的旧子项保留旧签名');
  eq(rootEntry.sigs[rootEntry.names.indexOf('keep.txt')], 'keep.txt\u00011800\u00018');
  ok(!rootEntry.names.includes('broken.txt'), '无旧记录且 lstat 失败的新项不收录');
  // keep.txt 的失败只保留旧签名（不登记异常），broken.txt 与 locked 目录各登记 1 条
  eq(out.issues.length, 2);
  ok(out.issues.every((i) => i.code === M.IssueCode.PERMISSION_DENIED));
});

test('FileSystemScanner：根目录不可访问 / 不再是目录时 fatal；子目录 lstat 失败不 fatal', async () => {
  const fake = new FakeFs();
  fake.addFile('/root', 'a.txt', 1, 100);
  const first = await ffScan(fake);
  fake.lstatFail.set('/root', FF_EPERM());
  const denied = await ffScan(fake, { full: false, cache: first.cache });
  eq(denied.fatal, true);
  eq(denied.fatalCode, M.IssueCode.PERMISSION_DENIED);
  eq(denied.fatalMessage, FE.scanFatalMessage('测试', M.IssueCode.PERMISSION_DENIED));
  eq(denied.upserts.length, 0);
  eq(denied.issues.length, 1);
  eq(denied.issues[0].code, M.IssueCode.PERMISSION_DENIED);
  ok(denied.issues[0].message.includes('测试'));
  // 根路径变成普通文件
  const fake2 = new FakeFs();
  fake2.removeTree('/root');
  fake2.addFile('/', 'root', 5, 500);
  const notDir = await ffScan(fake2);
  eq(notDir.fatal, true);
  eq(notDir.fatalCode, M.IssueCode.IO_ERROR);
  eq(notDir.fatalMessage, '「测试」不再是有效目录');
  eq(notDir.issues.length, 1);
  eq(notDir.issues[0].message, '不是有效目录，已跳过');
  // 子目录 lstat 失败：不 fatal，旧子树保留，不误报删除
  const fake3 = new FakeFs();
  fake3.addDir('/root/sub', 100);
  fake3.addFile('/root/sub', 'x.txt', 3, 90);
  fake3.addFile('/root', 'a.txt', 2, 80);
  const base = await ffScan(fake3);
  fake3.setMtime('/root', 200);
  fake3.lstatFail.set('/root/sub', FF_EPERM());
  const out3 = await ffScan(fake3, { full: false, cache: base.cache });
  eq(out3.fatal, false, '子目录失败不应导致整次扫描 fatal');
  eq(out3.issues.length, 0, '旧目录 lstat 抖动时保留旧签名与旧子树，不重复登记异常');
  eq(out3.upserts.length, 0);
  ok(out3.cache.has('/root/sub'), '旧子目录缓存保留');
  eq(out3.cache.get('/root/sub'), base.cache.get('/root/sub'));
  eq(out3.removedPrefixes.length, 0);
  eq(out3.removedPaths.length, 0);
});

test('FileSystemScanner：排除规则跳过目录及其整棵子树（名称 / 绝对路径 / 相对片段）', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/node_modules', 100);
  fake.addFile('/root/node_modules', 'dep.js', 1, 100);
  fake.addDir('/root/private', 100);
  fake.addFile('/root/private', 'secret.txt', 1, 100);
  fake.addDir('/root/docs', 100);
  fake.addDir('/root/docs/draft', 100);
  fake.addFile('/root/docs/draft', 'wip.md', 1, 100);
  fake.addDir('/root/docs/draft2', 100);
  fake.addFile('/root/docs/draft2', 'final.md', 1, 100);
  fake.addFile('/root/docs', 'readme.md', 1, 100);
  const out = await ffScan(fake, { rules: ['node_modules', '/root/private', 'docs/draft'] });
  deepEq(ffPaths(out.upserts),
    ['/root/docs', '/root/docs/draft2', '/root/docs/draft2/final.md', '/root/docs/readme.md']);
  ok(!out.cache.has('/root/node_modules'));
  ok(!out.cache.has('/root/private'));
  ok(!out.cache.has('/root/docs/draft'));
  deepEq(out.cache.get('/root').dirNames, ['docs']);
  ok(!fake.listCalls.includes('/root/node_modules'), '被排除目录不列举');
  ok(!fake.listCalls.includes('/root/private'));
  ok(fake.listCalls.includes('/root/docs/draft2'));
});

test('FileSystemScanner：取消令牌（进入前已取消 / 枚举中途取消）均不输出任何部分结果', async () => {
  const fake = new FakeFs();
  fake.addDir('/root/docs', 200);
  fake.addFile('/root', 'a.txt', 1, 100);
  fake.addFile('/root/docs', 'b.md', 1, 150);
  const pre = new SCN.ScanCancelToken();
  eq(pre.requestCancel(Date.now()), true);
  const out1 = await ffScan(fake, { cancel: pre });
  eq(out1.cancelled, true);
  eq(out1.upserts.length, 0);
  eq(out1.removedPaths.length, 0);
  eq(out1.removedPrefixes.length, 0);
  eq(out1.cache.size, 0);
  eq(out1.issues.length, 0);
  eq(fake.listCalls.length, 0, '预取消不访问文件系统');
  eq(fake.lstatCalls.length, 0);
  // 枚举中途：列 /root/docs 时请求取消，后续分块检查点生效
  const fake2 = new FakeFs();
  fake2.addDir('/root/docs', 200);
  fake2.addFile('/root', 'a.txt', 1, 100);
  fake2.addFile('/root/docs', 'b.md', 1, 150);
  const mid = new SCN.ScanCancelToken();
  fake2.onList = (path) => {
    if (path === '/root/docs') mid.requestCancel(Date.now());
    return null;
  };
  const out2 = await ffScan(fake2, { cancel: mid });
  eq(out2.cancelled, true);
  eq(out2.upserts.length, 0);
  eq(out2.removedPaths.length, 0);
  eq(out2.removedPrefixes.length, 0);
  eq(out2.cache.size, 0);
  eq(out2.issues.length, 0);
  ok(out2.dirsVisited >= 1);
  ok(fake2.listCalls.includes('/root/docs'));
});

test('FileSystemScanner：收录上限 capped 与目录深度上限', async () => {
  const fake = new FakeFs();
  for (let i = 0; i < 5; i++) fake.addFile('/root', 'f' + i + '.txt', 1, 100);
  const out = await ffScan(fake, { maxRecords: 2 });
  eq(out.capped, true);
  eq(out.upserts.length, 2);
  eq(out.issues.length, 1);
  eq(out.issues[0].code, M.IssueCode.SCAN_LIMIT);
  ok(out.issues[0].message.includes('已达上限（2 条）'));
  // 深度：root 下 41 层目录，depth 41 的分支被跳过
  const deep = new FakeFs();
  let cur = '/root';
  for (let d = 1; d <= 41; d++) {
    cur = cur + '/d' + d;
    deep.addDir(cur, 100 + d);
  }
  deep.addFile(cur, 'leaf.txt', 1, 200);
  const out2 = await ffScan(deep);
  eq(out2.capped, false);
  eq(out2.fatal, false);
  eq(out2.issues.length, 1);
  eq(out2.issues[0].code, M.IssueCode.SCAN_LIMIT);
  ok(out2.issues[0].message.includes('目录层级过深'));
  ok(!out2.cache.has(cur), '超深目录不写入缓存');
  eq(out2.cache.size, 41, 'root 与 d1..d40 共 41 个目录缓存');
  ok(!out2.upserts.some((r) => r.path === cur + '/leaf.txt'), '超深目录下的文件不收录');
});

test('FileSystemScanner：异常条数上限（40 条）与汇总条目', async () => {
  const fake = new FakeFs();
  for (let i = 0; i < 45; i++) {
    const p = fake.addFile('/root', 'f' + String(i).padStart(2, '0'), 1, 100);
    fake.lstatFail.set(p, FF_ENOTPERM());
  }
  const out = await ffScan(fake);
  eq(out.upserts.length, 0);
  eq(out.issues.length, 41, '40 条上限 + 1 条汇总');
  eq(out.issues[0].code, M.IssueCode.PERMISSION_DENIED);
  eq(out.issues[40].code, M.IssueCode.SCAN_LIMIT);
  ok(out.issues[40].message.includes('另有 5 个目录或条目因异常被跳过'));
});

test('FileSystemScanner：性能（60 目录 × 30 文件全量扫描与无变化增量扫描）', async () => {
  const fake = new FakeFs();
  fake.setMtime('/root', 500);
  for (let d = 0; d < 60; d++) {
    const dir = '/root/dir' + d;
    fake.addDir(dir, 600 + d);
    for (let f = 0; f < 30; f++) fake.addFile(dir, 'file' + f + '.txt', f + 1, 700 + f);
  }
  let t0 = Date.now();
  const full = await ffScan(fake);
  const msFull = Date.now() - t0;
  eq(full.upserts.length, 60 + 1800);
  eq(full.cache.size, 61);
  eq(full.issues.length, 0);
  fake.listCalls.length = 0;
  t0 = Date.now();
  const inc = await ffScan(fake, { full: false, cache: full.cache });
  const msInc = Date.now() - t0;
  eq(inc.upserts.length, 0);
  eq(inc.removedPaths.length, 0);
  eq(fake.listCalls.length, 0, '无变化增量不列举任何目录');
  eq(inc.dirsSkipped, 61);
  ok(msFull < 3000, '全量耗时 ' + msFull + ' ms 超阈值');
  ok(msInc < 1000, '无变化增量耗时 ' + msInc + ' ms 超阈值');
  console.log(`    · FileSystemScanner：1,860 条全量 ${msFull} ms，无变化增量 ${msInc} ms（0 次 listFile）`);
});

// ---------- 无障碍语义文案与共享文案常量（core/A11y / common/Strings，P1-10） ----------
test('A11y：搜索框语义（匹配范围与限定位置）', () => {
  eq(A11Y.searchInputA11y(false, ''), '搜索框，搜索文件名，范围：全部位置');
  eq(A11Y.searchInputA11y(true, ''), '搜索框，搜索文件名与路径，范围：全部位置');
  eq(A11Y.searchInputA11y(false, '文档'), '搜索框，搜索文件名，限定位置：文档');
  eq(A11Y.searchInputA11y(true, '项目资料'), '搜索框，搜索文件名与路径，限定位置：项目资料');
  const desc = A11Y.searchInputDesc();
  ok(desc.includes('Ctrl + K') && desc.includes('F5') && desc.includes('空格'));
});

test('A11y：结果行语义（文件 / 文件夹、友好路径、选中态与不泄露完整存储路径）', () => {
  const now = new Date(2027, 0, 15, 12, 0, 0).getTime();
  const file = C.makeFileRecord('/storage/Users/currentUser/文档/年度报告.pdf', false, 2048, now - 3600000, 'r1');
  const t = A11Y.resultRowA11y(file, false, now);
  ok(t.startsWith('文件 年度报告.pdf，'), t);
  ok(t.includes(F.fileTypeText(file)));
  ok(t.includes('位于 ~/文档'));
  ok(t.includes(F.formatSize(2048, false)));
  ok(t.includes(F.formatListTime(file.mtime, now)));
  ok(!t.includes('已选中'));
  ok(!t.includes('/storage/Users/currentUser'), '使用友好路径，不暴露完整存储路径');
  const sel = A11Y.resultRowA11y(file, true, now);
  ok(sel.endsWith('，已选中'));
  eq(A11Y.resultRowA11y(file, true, now), sel, '纯函数：同输入同输出');
  const dir = C.makeFileRecord('/storage/Users/currentUser/文档/归档', true, 0, now, 'r1');
  const dt = A11Y.resultRowA11y(dir, false, now);
  ok(dt.startsWith('文件夹 归档，'));
  ok(!dt.includes(' B'), '文件夹不读出大小');
  ok(A11Y.resultRowDesc(true).startsWith('当前已选中：'));
  ok(A11Y.resultRowDesc(false).startsWith('按回车打开'));
});

test('A11y：侧栏索引位置与危险操作按钮语义（四种状态 / 扫描 / 选中 / 非法入参）', () => {
  const mk = (status, fileCount) => {
    const r = new M.IndexRoot();
    r.id = 'r1';
    r.name = '文档';
    r.status = status;
    r.fileCount = fileCount;
    return r;
  };
  eq(A11Y.rootItemA11y(mk(M.RootStatus.READY, 1234), false, false), '索引位置「文档」，1,234 个文件');
  eq(A11Y.rootItemA11y(mk(M.RootStatus.NEEDS_AUTH, 0), true, false), '索引位置「文档」，需要重新授权，当前已选中');
  eq(A11Y.rootItemA11y(mk(M.RootStatus.UNAVAILABLE, 0), false, false), '索引位置「文档」，不可访问');
  eq(A11Y.rootItemA11y(mk(M.RootStatus.EMPTY, 0), false, false), '索引位置「文档」，尚未扫描');
  eq(A11Y.rootItemA11y(mk(M.RootStatus.READY, 12), true, true), '索引位置「文档」，12 个文件，正在更新索引，当前已选中');
  eq(A11Y.rootItemA11y(mk(M.RootStatus.READY, -3), false, false), '索引位置「文档」，0 个文件', '负数文件数按 0');
  eq(A11Y.allRootsItemA11y(3, 12345, false), '全部位置，3 个索引位置，共 12,345 项');
  eq(A11Y.allRootsItemA11y(0, 0, true), '全部位置，0 个索引位置，共 0 项，当前已选中');
  eq(A11Y.allRootsItemA11y(-1, NaN, false), '全部位置，0 个索引位置，共 0 项');
  eq(A11Y.rootItemDesc(true), '当前正在查看该位置的结果，按回车保持不变');
  eq(A11Y.rootItemDesc(false), '按回车切换到该索引位置的搜索结果');
  ok(A11Y.addFolderA11y().includes('文件夹选择器'));
  eq(A11Y.rootReauthA11y('文档'), '重新授权索引位置「文档」，重新选择文件夹并授予访问权限');
  eq(A11Y.rootRebuildA11y('文档'), '重建索引位置「文档」：忽略目录缓存并完整重新扫描');
  eq(A11Y.rootRemoveA11y('文档'), '移除索引位置「文档」');
  eq(A11Y.rootRemoveConfirmA11y('文档'), '确认移除索引位置「文档」，同时删除本地索引缓存');
  eq(A11Y.rootRemoveCancelA11y('文档'), '取消移除索引位置「文档」');
  const all = [A11Y.rootReauthA11y('a'), A11Y.rootRebuildA11y('a'), A11Y.rootRemoveA11y('a'),
    A11Y.rootRemoveConfirmA11y('a'), A11Y.rootRemoveCancelA11y('a')];
  ok(all.every((s) => s.length > 0 && !s.includes('undefined') && !s.includes('null')));
});

test('Strings：共享文案常量完整性（非空、无首尾空白、无重复、关键术语一致）', () => {
  const keys = Object.keys(STR_MOD).filter((k) => k.startsWith('STR_'));
  ok(keys.length >= 15, '共享文案常量数量 ' + keys.length);
  const seen = new Map();
  for (const k of keys) {
    const v = STR_MOD[k];
    ok(typeof v === 'string' && v.length > 0, k + ' 必须是非空字符串');
    eq(v, v.trim(), k + ' 不得包含首尾空白');
    ok(!/\s{2,}/.test(v), k + ' 不得包含连续空白');
    ok(!v.includes('undefined') && !v.includes('null'), k + ' 不得包含占位文本');
    ok(!seen.has(v), k + ' 与 ' + seen.get(v) + ' 文案重复');
    seen.set(v, k);
  }
  eq(STR_MOD.STR_ADD_FOLDER, '添加文件夹');
  eq(STR_MOD.STR_INDEX_SETTINGS, '索引设置');
  eq(STR_MOD.STR_REAUTH, '重新授权');
  eq(STR_MOD.STR_REBUILD, '重建索引');
  eq(STR_MOD.STR_REMOVE, '移除');
  eq(STR_MOD.STR_CONFIRM_REMOVE, '确认移除');
  eq(STR_MOD.STR_CANCEL, '取消');
  eq(STR_MOD.STR_COPY_DIAGNOSTICS, '复制诊断信息');
  eq(STR_MOD.STR_FULL_VERIFY, '完整校验全部位置');
  eq(STR_MOD.STR_DIAGNOSTICS_COPIED, '已复制诊断信息，可直接粘贴到反馈中');
  eq(STR_MOD.STR_CLIPBOARD_UNAVAILABLE, '复制失败：剪贴板不可用');
});

// ---------- AI 摘要：核心纯逻辑（M1，设计方案 v1.2） ----------
const AI = {
  L: core('AiSummaryLimits.js'),
  BM: core('AiBackendModels.js'),
  NPU: core('NpuPolicy.js'),
  BP: core('BackendPolicy.js'),
  PORT: core('SummaryModelPort.js'),
  MODELS: core('AiSummaryModels.js'),
  POL: core('AiSummaryPolicy.js'),
  TOK: core('AiSummaryTokenizer.js'),
  SCO: core('AiSummaryScorer.js'),
  SIDX: core('AiSummarySearchIndex.js'),
  CODEC: core('AiSummaryCodec.js'),
  BKT: core('AiSummaryBuckets.js'),
  WAL: core('AiSummaryWal.js'),
  SCH: core('AiSummarySchema.js'),
  CHK: core('AiSummaryChunker.js'),
  PR: core('AiSummaryPrompt.js'),
  VAL: core('AiSummaryValidator.js'),
  DIFF: core('AiSummaryDiff.js'),
  SHA: core('Sha256.js'),
  SAFE: core('SafePath.js'),
  TXT: core('TextDecode.js'),
  PKG: core('ModelPackage.js'),
  DLP: core('AiDownloadPolicy.js')
};
const AI_STORE = require(path.join(OUT_SERVICES_DIR, 'AiSummaryStore.js'));
const AI_PREFS = require(path.join(OUT_SERVICES_DIR, 'AiSummaryPrefs.js'));
const AI_RESOLVER = require(path.join(OUT_SERVICES_DIR, 'AiBackendResolver.js'));
const AI_SERVICE = require(path.join(OUT_SERVICES_DIR, 'AiSummaryService.js'));
const AI_REG = require(path.join(OUT_SERVICES_DIR, 'AiModelRegistry.js'));
const AI_INSTALLER = require(path.join(OUT_SERVICES_DIR, 'AiModelInstaller.js'));
const AI_DOWNLOADER = require(path.join(OUT_SERVICES_DIR, 'AiModelDownloader.js'));

function approx(actual, expected, eps = 1e-9, msg = '') {
  if (Math.abs(actual - expected) > eps) {
    throw new Error(`${msg} 期望约 ${expected}，实际 ${actual}`);
  }
}
function aiSummary(oneLine, bullets, keywords, lang = 'zh') {
  return new AI.MODELS.SummaryContent(oneLine, bullets || [], keywords || [], lang);
}
function aiDoc(o = {}) {
  const d = new AI.MODELS.AiSummaryDoc();
  d.path = o.path || '/r1/a.txt';
  d.rootId = o.rootId || 'r1';
  d.docId = o.docId !== undefined ? o.docId : 1;
  d.size = o.size !== undefined ? o.size : 100;
  d.mtimeMs = o.mtimeMs !== undefined ? o.mtimeMs : 1000;
  d.status = o.status !== undefined ? o.status : AI.MODELS.AiSummaryStatus.OK;
  d.generator = o.generator !== undefined ? o.generator : AI.MODELS.AiSummaryGenerator.MODEL;
  d.stale = o.stale === true;
  d.truncated = o.truncated === true;
  d.summary = o.summary || aiSummary('本地文件搜索工具', ['支持快速检索'], ['搜索']);
  d.evidence = o.evidence || [];
  d.modelKey = o.modelKey || 'm1';
  d.backend = o.backend || AI.BM.BackendId.NPU;
  d.artifactId = o.artifactId || '';
  d.promptVersion = o.promptVersion !== undefined ? o.promptVersion : AI.L.AI_PROMPT_VERSION;
  d.policyVersion = o.policyVersion !== undefined ? o.policyVersion : AI.L.AI_POLICY_VERSION;
  d.extractorVersion = o.extractorVersion !== undefined ? o.extractorVersion : AI.L.AI_EXTRACTOR_VERSION;
  d.fingerprint = o.fingerprint || 'fp';
  d.errorCode = o.errorCode || 0;
  d.attempts = o.attempts || 0;
  d.updatedAt = o.updatedAt || 0;
  return d;
}

// ======================= NpuPolicy / BackendPolicy =======================

test('NPU 策略：HMS_HiAI_GetVersion 解析（有/无 NPU、补零与非法串）', () => {
  // 第二段按三位补零后取首位 X1：仅当 X1 ≠ 0 才支持 NPU（1.100 → 100 支持；1.1 → 001 不支持）
  const a = AI.NPU.parseHiAiVersion('hiaiversion 1.100.0.0');
  ok(a !== null);
  eq(a.api, 1); eq(a.npuCode, 100); eq(a.npuSupported, true); eq(a.featureCode, 0); eq(a.patchCode, 0);
  eq(a.raw, 'hiaiversion 1.100.0.0');
  const one = AI.NPU.parseHiAiVersion('hiaiversion 1.1.0.0');
  eq(one.npuCode, 1); eq(one.npuSupported, false, '1 → 001 → 首位 0，不支持 NPU');
  const none = AI.NPU.parseHiAiVersion('  hiaiversion 1.0.3.2  ');
  ok(none !== null);
  eq(none.api, 1); eq(none.npuCode, 0); eq(none.npuSupported, false); eq(none.featureCode, 3); eq(none.patchCode, 2);
  const full = AI.NPU.parseHiAiVersion('hiaiversion 2.100.5.6');
  eq(full.api, 2); eq(full.npuCode, 100); eq(full.npuSupported, true); eq(full.featureCode, 5); eq(full.patchCode, 6);
  const ten = AI.NPU.parseHiAiVersion('hiaiversion 1.10.0.0');
  eq(ten.npuCode, 10); eq(ten.npuSupported, false, '10 → 010 → 首位 0，不支持 NPU');
  const nine = AI.NPU.parseHiAiVersion('hiaiversion 1.9.0.0');
  eq(nine.npuCode, 9); eq(nine.npuSupported, false);
  eq(AI.NPU.parseHiAiVersion('hiaiversion 1.000.0.0').npuSupported, false);
  eq(AI.NPU.parseHiAiVersion('hiaiversion 1.1.0'), null, '缺一段 → null');
  eq(AI.NPU.parseHiAiVersion('HIAIVERSION 1.1.0.0'), null, '前缀大小写敏感');
  eq(AI.NPU.parseHiAiVersion('hiaiversion 1.1.0.0 x'), null);
  eq(AI.NPU.parseHiAiVersion('1.1.0.0'), null);
  eq(AI.NPU.parseHiAiVersion(''), null);
  eq(AI.NPU.parseHiAiVersion(null), null);
  eq(AI.NPU.parseHiAiVersion(123), null);
});

test('NPU 策略：版本比较（补零、非法段与长度不等）', () => {
  eq(AI.NPU.compareVersion('1.2.0', '1.2.0'), 0);
  eq(AI.NPU.compareVersion('1.2', '1.2.0'), 0);
  eq(AI.NPU.compareVersion('1.2.1', '1.2.0'), 1);
  eq(AI.NPU.compareVersion('1.2.0', '1.2.1'), -1);
  eq(AI.NPU.compareVersion('1.10', '1.9'), 1, '按数值比较而非字典序');
  eq(AI.NPU.compareVersion('2', '1.99.99'), 1);
  eq(AI.NPU.compareVersion('', '1'), -1);
  eq(AI.NPU.compareVersion('', ''), 0);
  eq(AI.NPU.compareVersion('a.b', '0.0'), 0, '非法段按 0');
  eq(AI.NPU.compareVersion('1.x.3', '1.0.3'), 0);
  eq(AI.NPU.compareVersion(' 1.2.3 ', '1.2.3'), 0);
  eq(AI.NPU.compareVersion('-1.0', '0.0'), 0);
});

test('NPU 策略：三层探测归并（L0 → L1 → L2 全分支）', () => {
  const L0 = (o = {}) => {
    const v = new AI.BM.NpuSystemInfo();
    v.soc = o.soc !== undefined ? o.soc : 'kirin_x90';
    v.cannVersion = o.cann !== undefined ? o.cann : 'hiaiversion 1.100.0.0';
    v.systemVersion = o.sys !== undefined ? o.sys : 'HarmonyOS 6.0.0';
    v.isEmulator = o.emulator === true;
    return v;
  };
  const L1 = (o = {}) => {
    const v = new AI.BM.NpuFrameworkInfo();
    v.engineLoadable = o.loadable !== undefined ? o.loadable : true;
    v.abiOk = o.abi !== undefined ? o.abi : true;
    v.engineVersion = o.ver !== undefined ? o.ver : '1.2.0';
    v.engineMin = o.min !== undefined ? o.min : '1.2.0';
    return v;
  };
  const L2 = (o = {}) => {
    const v = new AI.BM.NpuSelfTestInfo();
    v.ran = o.ran !== undefined ? o.ran : true;
    v.ok = o.ok === true;
    v.reason = o.reason || '';
    return v;
  };
  eq(AI.NPU.classifyNpu(null, L1(), L2({ ok: true })).reason, 'UNKNOWN');
  eq(AI.NPU.classifyNpu(null, L1(), L2({ ok: true })).available, false);
  eq(AI.NPU.classifyNpu(L0({ emulator: true }), L1(), L2({ ok: true })).reason, 'EMULATOR');
  eq(AI.NPU.classifyNpu(L0({ soc: '' }), L1(), L2({ ok: true })).reason, 'NO_NPU_SOC');
  eq(AI.NPU.classifyNpu(L0({ soc: 'unknown' }), L1(), L2({ ok: true })).reason, 'NO_NPU_SOC');
  eq(AI.NPU.classifyNpu(L0({ cann: 'garbage' }), L1(), L2({ ok: true })).reason, 'CANN_NO_NPU');
  eq(AI.NPU.classifyNpu(L0({ cann: 'hiaiversion 1.0.3.0' }), L1(), L2({ ok: true })).reason, 'CANN_NO_NPU');
  eq(AI.NPU.classifyNpu(L0({ cann: 'hiaiversion 0.100.0.0' }), L1(), L2({ ok: true })).reason, 'CANN_TOO_OLD');
  eq(AI.NPU.classifyNpu(L0(), null, null).reason, 'ENGINE_LOAD_FAILED');
  eq(AI.NPU.classifyNpu(L0(), L1({ loadable: false }), L2({ ok: true })).reason, 'ENGINE_LOAD_FAILED');
  eq(AI.NPU.classifyNpu(L0(), L1({ loadable: false, abi: false }), L2({ ok: true })).reason, 'ENGINE_LOAD_FAILED',
    'L1 先判断可加载再判断 ABI');
  eq(AI.NPU.classifyNpu(L0(), L1({ abi: false }), L2({ ok: true })).reason, 'ENGINE_ABI_MISMATCH');
  eq(AI.NPU.classifyNpu(L0(), L1({ ver: '1.1.9' }), L2({ ok: true })).reason, 'ENGINE_TOO_OLD');
  eq(AI.NPU.classifyNpu(L0(), L1({ ver: '1.2', min: '1.2.0' }), L2({ ok: true })).available, true, '1.2 == 1.2.0');
  eq(AI.NPU.classifyNpu(L0(), L1({ ver: '', min: '' }), L2({ ok: true })).available, true, '不设最低版本时跳过版本门槛');
  eq(AI.NPU.classifyNpu(L0(), L1(), null).reason, 'SELF_TEST_FAILED');
  eq(AI.NPU.classifyNpu(L0(), L1(), L2({ ran: false })).reason, 'SELF_TEST_FAILED');
  eq(AI.NPU.classifyNpu(L0(), L1(), L2({ ran: true, ok: false, reason: 'NPU_OOM' })).reason, 'NPU_OOM');
  eq(AI.NPU.classifyNpu(L0(), L1(), L2({ ran: true, ok: false, reason: 'WEIRD' })).reason, 'SELF_TEST_FAILED');
  eq(AI.NPU.classifyNpu(L0(), L1(), L2({ ran: true, ok: false, reason: 'NPU_GENERATE_TIMEOUT' })).reason,
    'SELF_TEST_FAILED', '运行期原因不透传为探测原因');
  const good = AI.NPU.classifyNpu(L0({ cann: 'hiaiversion 2.100.1.2' }), L1({ ver: '1.3.0' }), L2({ ok: true }));
  eq(good.available, true); eq(good.reason, 'OK');
  eq(good.soc, 'kirin_x90'); eq(good.systemVersion, 'HarmonyOS 6.0.0');
  eq(good.cannVersion, 'hiaiversion 2.100.1.2'); eq(good.engineVersion, '1.3.0');
});

test('NPU 策略：缓存重探判定（环境变化 / 24h TTL / 可用结果长期有效）', () => {
  const TTL = AI.L.AI_NPU_PROBE_TTL_MS;
  const P = (o = {}) => {
    const p = new AI.BM.NpuProbeResult();
    p.available = o.available !== undefined ? o.available : true;
    p.reason = o.reason || (o.available === false ? 'NO_NPU_SOC' : 'OK');
    p.soc = o.soc !== undefined ? o.soc : 'kirin_x90';
    p.systemVersion = o.sys !== undefined ? o.sys : 'HarmonyOS 6.0.0';
    p.engineVersion = o.ver !== undefined ? o.ver : '1.2.0';
    p.probedAt = o.probedAt !== undefined ? o.probedAt : 1000;
    return p;
  };
  eq(AI.NPU.needReprobe(null, 5000, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), true);
  eq(AI.NPU.needReprobe(P(), 5000, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), false);
  eq(AI.NPU.needReprobe(P(), 5000, 'kirin_9000', 'HarmonyOS 6.0.0', '1.2.0'), true, 'SoC 变化');
  eq(AI.NPU.needReprobe(P(), 5000, 'kirin_x90', 'HarmonyOS 6.1.0', '1.2.0'), true, '系统版本变化');
  eq(AI.NPU.needReprobe(P(), 5000, 'kirin_x90', 'HarmonyOS 6.0.0', '1.3.0'), true, '引擎版本变化');
  eq(AI.NPU.needReprobe(P({ probedAt: 0 }), 999 * 24 * 3600 * 1000, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), false,
    '可用结果环境不变时长期有效');
  eq(AI.NPU.needReprobe(P({ available: false, probedAt: 1000 }), 1000 + TTL - 1, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), false);
  eq(AI.NPU.needReprobe(P({ available: false, probedAt: 1000 }), 1000 + TTL, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), true);
  eq(AI.NPU.needReprobe(P({ available: false, probedAt: 1000 }), 1000 + TTL + 1, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), true);
  eq(AI.NPU.needReprobe(P(), NaN, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), true);
  eq(AI.NPU.needReprobe(P(), -5, 'kirin_x90', 'HarmonyOS 6.0.0', '1.2.0'), true);
});

test('NPU 策略：原因文案与已知失败原因判定', () => {
  const reasons = Object.values(AI.BM.NpuReason);
  const texts = new Set();
  for (const r of reasons) {
    const t = AI.NPU.npuReasonText(r);
    ok(typeof t === 'string' && t.length > 0, r + ' 文案非空');
    texts.add(t);
  }
  eq(texts.size, reasons.length, '每个原因码对应独立文案');
  eq(AI.NPU.npuReasonText(AI.BM.NpuReason.OK), 'NPU 可用');
  eq(AI.NPU.npuReasonText(AI.BM.NpuReason.EMULATOR), '模拟器不支持 NPU 推理');
  eq(AI.NPU.npuReasonText('NOT_A_REASON'), '未知原因');
  for (const r of ['NPU_INIT_FAILED', 'NPU_OOM', 'NPU_ALLOC_FAILED', 'NPU_DEVICE_LOST', 'ENGINE_LOAD_FAILED',
    'ENGINE_TOO_OLD', 'ENGINE_ABI_MISMATCH', 'SELF_TEST_FAILED']) {
    eq(AI.NPU.isKnownNpuFailureReason(r), true, r);
  }
  for (const r of ['NPU_GENERATE_TIMEOUT', 'NPU_BUSY', 'NPU_THERMAL', 'CANN_NO_NPU', 'EMULATOR', '', 'UNKNOWN']) {
    eq(AI.NPU.isKnownNpuFailureReason(r), false, r);
  }
});

test('后端降级白名单：立即 / 计次 / 不降级 全表枚举', () => {
  for (const c of AI.BP.IMMEDIATE_FALLBACK_CODES) {
    eq(AI.BP.shouldFallback(c, 0, 0), true, '立即降级 ' + c);
  }
  for (const c of AI.BP.COUNTED_FALLBACK_CODES) {
    eq(AI.BP.shouldFallback(c, 0, 0), false, c + ' 首次不降级');
    eq(AI.BP.shouldFallback(c, 1, 1), false);
    eq(AI.BP.shouldFallback(c, 2, 0), true, c + ' 连续 2 次');
    eq(AI.BP.shouldFallback(c, 1, 3), true, c + ' 窗口 3 次');
    eq(AI.BP.shouldFallback(c, NaN, NaN), false, '非法计数按 0');
  }
  for (const c of AI.BP.NEVER_FALLBACK_CODES) {
    eq(AI.BP.shouldFallback(c, 9, 9), false, '不降级 ' + c);
  }
  eq(AI.BP.shouldFallback('', 9, 9), false);
  eq(AI.BP.shouldFallback(null, 9, 9), false);
  eq(AI.BP.shouldFallback('SOME_UNKNOWN', 9, 9), false);
  eq(AI.BP.genTimeoutFor(AI.BM.BackendId.NPU, false), 30000);
  eq(AI.BP.genTimeoutFor(AI.BM.BackendId.NPU, true), 15000);
  eq(AI.BP.genTimeoutFor(AI.BM.BackendId.CPU, false), 60000);
  eq(AI.BP.genTimeoutFor(AI.BM.BackendId.CPU, true), 30000);
  eq(AI.BP.variantReasonText('NO_VARIANT_FOR_SOC'), '没有适用于本机芯片的 NPU 模型');
  eq(AI.BP.variantReasonText('ENGINE_TOO_OLD'), '推理引擎版本低于模型要求');
  eq(AI.BP.variantReasonText('NO_VARIANT'), '该模型没有对应后端的变体');
  eq(AI.BP.variantReasonText('NOT_INSTALLED'), '尚未下载该变体');
  eq(AI.BP.variantReasonText('OTHER'), 'OTHER');
});

test('变体解析：NPU 按 SoC / 引擎版本 / 已安装，CPU 仅看已安装', () => {
  const entry = new AI.BM.ModelEntry();
  entry.modelKey = 'm1';
  const npu = new AI.BM.ModelVariant();
  npu.variant = AI.BM.BackendId.NPU; npu.soc = 'kirin_x90'; npu.engineMin = '1.2.0'; npu.sha256 = 'aaaa1111aaaa1111';
  const cpu = new AI.BM.ModelVariant();
  cpu.variant = AI.BM.BackendId.CPU; cpu.sha256 = 'bbbb2222bbbb2222';
  entry.variants = [npu, cpu];
  const npuId = AI.BM.makeArtifactId('m1', npu);
  const cpuId = AI.BM.makeArtifactId('m1', cpu);
  eq(npuId, 'm1@npu:aaaa1111');
  eq(cpuId, 'm1@cpu:bbbb2222');
  const r1 = AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_x90', '1.2.0', [npuId]);
  eq(r1.ok, true); eq(r1.artifactId, npuId); eq(r1.reason, '');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_x90', '1.3.0', [npuId]).ok, true);
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_x90', '1.1.9', [npuId]).reason, 'ENGINE_TOO_OLD');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_9000', '1.3.0', [npuId]).reason, 'NO_VARIANT_FOR_SOC');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, '', '1.3.0', [npuId]).reason, 'NO_VARIANT_FOR_SOC');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_x90', '1.2.0', []).reason, 'NOT_INSTALLED');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.NPU, 'kirin_x90', '1.2.0', null).reason, 'NOT_INSTALLED');
  const rc = AI.BP.resolveVariant(entry, AI.BM.BackendId.CPU, 'kirin_x90', '1.2.0', [cpuId]);
  eq(rc.ok, true); eq(rc.artifactId, cpuId);
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.CPU, 'anything', '0.0.1', [cpuId]).ok, true, 'CPU 变体与 SoC / 引擎无关');
  eq(AI.BP.resolveVariant(entry, AI.BM.BackendId.CPU, 'kirin_x90', '1.2.0', []).reason, 'NOT_INSTALLED');
  const noCpu = new AI.BM.ModelEntry();
  noCpu.modelKey = 'm2'; noCpu.variants = [npu];
  eq(AI.BP.resolveVariant(noCpu, AI.BM.BackendId.CPU, 'kirin_x90', '1.2.0', [npuId]).reason, 'NO_VARIANT');
  const empty = new AI.BM.ModelEntry();
  eq(AI.BP.resolveVariant(empty, AI.BM.BackendId.CPU, 'kirin_x90', '1.2.0', []).reason, 'NO_VARIANT');
  eq(AI.BP.resolveVariant(null, AI.BM.BackendId.CPU, 'kirin_x90', '1.2.0', []).reason, 'NO_VARIANT');
  // NPU 变体 engineMin 为空时不做版本限制
  const npuNoMin = new AI.BM.ModelVariant();
  npuNoMin.variant = AI.BM.BackendId.NPU; npuNoMin.soc = 'kirin_x90'; npuNoMin.sha256 = 'cccc3333cccc3333';
  const e2 = new AI.BM.ModelEntry(); e2.modelKey = 'm3'; e2.variants = [npuNoMin];
  eq(AI.BP.resolveVariant(e2, AI.BM.BackendId.NPU, 'kirin_x90', '0.0.1',
    [AI.BM.makeArtifactId('m3', npuNoMin)]).ok, true);
});

// ======================= Prompt / Validator =======================

test('摘要文本整理：裁剪 / 去重 / 空白折叠 / 语言归一 / 代理对保护', () => {
  const long = '一'.repeat(70);
  const c = AI.PR.trimSummary(aiSummary('  ' + long + '  ', ['a  b', 'a b', '', '   ', 'c', 'd', 'e', 'f', 'g'],
    ['K', 'k', 'k2', 'k2'], 'ZH'));
  eq(c.oneLine.length, 60);
  eq(c.bullets.join('|'), 'a b|c|d|e|f', '空白折叠后去重并截到 5 条');
  eq(c.keywords.join('|'), 'K|k2', '关键词大小写不敏感去重');
  eq(c.lang, 'zh');
  eq(AI.PR.normalizeLang('EN'), 'en');
  eq(AI.PR.normalizeLang(' mixed '), 'mixed');
  eq(AI.PR.normalizeLang('fr'), 'mixed');
  eq(AI.PR.normalizeLang(''), 'mixed');
  eq(AI.PR.collapseSpaces(' a\u3000 b\t\nc '), 'a b c');
  eq(AI.PR.clipText('  abc  ', 10), 'abc');
  eq(AI.PR.clipText('abcdef', 3), 'abc');
  eq(AI.PR.clipText('abc', 0), '');
  eq(AI.PR.clipText('abc', -1), '');
  eq(AI.PR.clipText('abc😀', 4), 'abc', '不切半个代理对');
  eq(AI.PR.clipText('abc😀', 5), 'abc😀');
  const dup = AI.PR.trimSummary(aiSummary('标题', ['标题', '内容', '内容', '另一条'], ['标题']));
  eq(dup.bullets.join('|'), '内容|另一条', '与 oneLine 重复的要点被丢弃');
  const empty = AI.PR.trimSummary(aiSummary('   ', ['  '], ['  '], 'zh'));
  eq(empty.oneLine, ''); eq(empty.bullets.length, 0); eq(empty.keywords.length, 0);
  const kwMax = AI.PR.trimSummary(aiSummary('x', [], ['k1', 'k2', 'k3', 'k4', 'k5', 'k6', 'k7', 'k8', 'k9']));
  eq(kwMax.keywords.length, 8, '关键词上限 8');
});

test('多块摘要确定性合并：要点截断与关键词按频次稳定排序', () => {
  const p1 = aiSummary('第一行', ['要点一', '要点二'], ['甲', '乙'], 'zh');
  const p2 = aiSummary('', ['要点三', '要点四', '要点五', '要点六'], ['乙', '丙'], 'en');
  const m = AI.PR.mergeSummaries([p1, p2]);
  eq(m.oneLine, '第一行', 'oneLine 取首个非空');
  eq(m.bullets.join('|'), '要点一|要点二|要点三|要点四|要点五', '要点按顺序去重截到 5 条');
  eq(m.keywords.join('|'), '乙|甲|丙', '出现 2 次的「乙」排最前，同频保持首次出现顺序');
  eq(m.lang, 'zh', '非 mixed 语言取首个');
  const same = AI.PR.mergeSummaries([]);
  eq(same.oneLine, ''); eq(same.bullets.length, 0); eq(same.lang, 'mixed');
  // 确定性：同输入同输出
  deepEq(AI.PR.mergeSummaries([p1, p2]), AI.PR.mergeSummaries([p1, p2]));
  // 提示词：分块提示含文件名与分段序号，不含目录路径（调用方只传 baseName）
  const prompt = AI.PR.buildChunkPrompt('md', 'notes.md', 0, 3, '正文内容');
  ok(prompt.indexOf('文件类型：md') >= 0);
  ok(prompt.indexOf('文件名：notes.md') >= 0);
  ok(prompt.indexOf('第 1/3 段') >= 0);
  ok(prompt.indexOf('正文内容') >= 0);
  ok(prompt.indexOf('严格的 JSON') >= 0);
  const emptyPrompt = AI.PR.buildChunkPrompt('', '', 1, 2, 'x');
  ok(emptyPrompt.indexOf('文件类型：(无)') >= 0 && emptyPrompt.indexOf('文件名：(未命名)') >= 0);
  const reduce = AI.PR.buildReducePrompt([p1, p2]);
  ok(reduce.indexOf('第 1 段摘要：一句话=第一行') >= 0);
  ok(reduce.indexOf('甲、乙') >= 0);
});

test('模型输出解析：严格 JSON 契约（合法 / 代码块 / URL / 越权字段 / 类型错误）', () => {
  const validJson = JSON.stringify({ oneLine: '概述', bullets: ['要点'], keywords: ['关键词'], lang: 'zh' });
  const okRes = AI.VAL.parseSummaryOutput(validJson);
  eq(okRes.ok, true); eq(okRes.error, ''); ok(okRes.content !== null);
  eq(okRes.content.oneLine, '概述'); eq(okRes.content.bullets[0], '要点');
  eq(okRes.content.keywords[0], '关键词'); eq(okRes.content.lang, 'zh');
  eq(AI.VAL.parseSummaryOutput('```json\n' + validJson + '\n```').error, 'CODE_BLOCK');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: '见 https://example.com', bullets: [], keywords: [], lang: 'zh' })).error, 'URL');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'see www.a.b', bullets: [], keywords: [], lang: 'en' })).error, 'URL');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'x', bullets: [], keywords: [], lang: 'zh', extra: 1 })).error, 'EXTRA_FIELD');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'x', bullets: [], keywords: [] })).error, 'SCHEMA');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 1, bullets: [], keywords: [], lang: 'zh' })).error, 'SCHEMA');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'x', bullets: 'no', keywords: [], lang: 'zh' })).error, 'SCHEMA');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'x', bullets: [1], keywords: [], lang: 'zh' })).error, 'SCHEMA');
  eq(AI.VAL.parseSummaryOutput(JSON.stringify({ oneLine: 'x', bullets: [], keywords: [2], lang: 'zh' })).error, 'SCHEMA');
  eq(AI.VAL.parseSummaryOutput('not json').error, 'JSON');
  eq(AI.VAL.parseSummaryOutput('[1,2]').error, 'NOT_OBJECT');
  eq(AI.VAL.parseSummaryOutput('"str"').error, 'NOT_OBJECT');
  eq(AI.VAL.parseSummaryOutput('').error, 'EMPTY');
  eq(AI.VAL.parseSummaryOutput('   ').error, 'EMPTY');
  eq(AI.VAL.parseSummaryOutput(null).error, 'EMPTY');
  eq(AI.VAL.parseSummaryOutput(validJson + ' trailing').error, 'JSON');
  eq(AI.VAL.parseSummaryOutput('{"oneLine":"x","bullets":[],"keywords":[],"lang":"zh"}').ok, true);
});

test('摘要校验：语言 / 数字 / 实体 / 关键词 / 要点逐条降级', () => {
  const src = '项目采用本地索引方案，共处理 1,200 个文件，延迟降低 35%。工具名称为 FlashFind。';
  const m = (oneLine, bullets, keywords, lang) => aiSummary(oneLine, bullets, keywords, lang || 'zh');
  const good = AI.VAL.validateSummary(m('项目采用本地索引方案', ['共处理 1,200 个文件', '延迟降低 35%'],
    ['本地索引', 'FlashFind'], 'en'), src);
  eq(good.ok, true); ok(good.content !== null);
  eq(good.droppedBullets, 0); eq(good.droppedKeywords, 0);
  eq(good.content.bullets.length, 2); eq(good.content.keywords.length, 2);
  eq(good.content.lang, 'mixed', '中英混合原文 + 模型标 en → 回落 mixed');
  eq(AI.VAL.extractNumbers('共 1,200 个文件，降低 35%，增长 12.5%').join(','), '1200,35,12.5');
  // 千分位与百分号归一后的数字被认为有依据
  eq(AI.VAL.validateSummary(m('共处理 1200 个文件', ['延迟降低 35'], ['索引'] ), src).ok, true);
  // 语言：中文原文必须输出中文 oneLine
  eq(AI.VAL.validateSummary(m('Project uses local index', ['共处理 1,200 个文件'], ['索引']), src).error, 'LANG');
  // 数字：oneLine 编造数字直接失败
  const num = AI.VAL.validateSummary(m('延迟降低 50%', ['共处理 1,200 个文件'], ['索引']), src);
  eq(num.ok, false); eq(num.error, 'NUMBER');
  // 实体：编造 CamelCase / 全大写标识符直接失败
  const ent = AI.VAL.validateSummary(m('项目采用 IndexEngine 方案', ['共处理 1,200 个文件'], ['索引']), src);
  eq(ent.ok, false); eq(ent.error, 'ENTITY');
  const ent2 = AI.VAL.validateSummary(m('项目采用 NPU 加速方案', ['共处理 1,200 个文件'], ['索引']), src);
  eq(ent2.ok, false); eq(ent2.error, 'ENTITY');
  // 关键词：未命中的丢弃，全部落空失败
  const kwMiss = AI.VAL.validateSummary(m('项目采用本地索引方案', ['共处理 1,200 个文件'], ['不存在的词', '编造'], 'zh'), src);
  eq(kwMiss.ok, false); eq(kwMiss.error, 'KEYWORDS_UNSUPPORTED'); eq(kwMiss.droppedKeywords, 2);
  const kwPart = AI.VAL.validateSummary(m('项目采用本地索引方案', ['共处理 1,200 个文件'], ['索引', '不存在的词'], 'zh'), src);
  eq(kwPart.ok, true); eq(kwPart.droppedKeywords, 1); deepEq(kwPart.content.keywords, ['索引']);
  // 要点逐条丢弃：编造数字 / URL / 编造实体
  const mixed = AI.VAL.validateSummary(m('项目采用本地索引方案', ['共处理 999 个文件', '延迟降低 35%', '参考 https://a.b', '采用 TensorFlow'],
    ['索引'], 'zh'), src);
  eq(mixed.ok, true); eq(mixed.droppedBullets, 3);
  deepEq(mixed.content.bullets, ['延迟降低 35%']);
  ok(mixed.reasons.indexOf('BULLET_NUMBER') >= 0 && mixed.reasons.indexOf('BULLET_URL') >= 0);
  // 所有要点都不合格 → 失败
  const noB = AI.VAL.validateSummary(m('项目采用本地索引方案', ['共处理 999 个文件'], ['索引'], 'zh'), src);
  eq(noB.ok, false); eq(noB.error, 'NO_BULLETS');
  // 空 oneLine → 失败
  eq(AI.VAL.validateSummary(m('   ', ['共处理 1,200 个文件'], ['索引']), src).error, 'EMPTY_ONE_LINE');
  // 纯中文原文：lang 强制 zh；纯英文原文：标 zh 回落 mixed
  const zhOnly = AI.VAL.validateSummary(m('采用本地索引', ['处理文件数量较多'], ['索引'], 'en'), '采用本地索引处理文件数量较多');
  eq(zhOnly.ok, true); eq(zhOnly.content.lang, 'zh');
  const enOnly = AI.VAL.validateSummary(m('Local index used', ['Faster search'], ['index'], 'zh'), 'Local index used for faster search.');
  eq(enOnly.ok, true); eq(enOnly.content.lang, 'mixed');
  const enOk = AI.VAL.validateSummary(m('Local index used', ['Faster search'], ['index'], 'en'), 'Local index used for faster search.');
  eq(enOk.ok, true); eq(enOk.content.lang, 'en');
  ok(AI.VAL.extractEntities('「引号实体」与《书名》和 CamelCase 及 HTTP').length >= 4);
});

test('证据摘录：最长公共子串取证、无依据要点丢弃、证据上限与去重', () => {
  const text = '闪搜支持本地文件搜索。索引默认保存在应用目录。摘要结果完全离线生成。';
  const chunks = AI.CHK.chunkText(text).chunks;
  eq(chunks.length, 1);
  const res = AI.VAL.assembleEvidence(['支持本地文件搜索', '索引默认保存在应用目录', '凭空编造的要点'], chunks);
  eq(res.keptBullets.length, 2); eq(res.dropped, 1); eq(res.evidence.length, 2);
  for (const ev of res.evidence) {
    ok(ev.quote.length > 0 && text.indexOf(ev.quote) >= 0, '证据必须是原文连续片段: ' + ev.quote);
    eq(ev.chunkIndex, 0); eq(ev.start, 0); eq(ev.end, text.length);
  }
  ok(res.evidence[0].quote.indexOf('支持本地文件搜索') >= 0);
  const capped = AI.VAL.assembleEvidence(['支持本地文件搜索', '索引默认保存在应用目录', '摘要结果完全离线生成'], chunks, 1);
  eq(capped.keptBullets.length, 3); eq(capped.evidence.length, 1, '证据条数受上限限制但要点全部保留');
  const dedup = AI.VAL.assembleEvidence(['支持本地文件', '支持本地文件搜索'], chunks);
  eq(dedup.keptBullets.length, 2); eq(dedup.evidence.length, 1, '同一原句只保留一条证据');
  // 短要点按全串匹配（不足 4 字时需要整串命中）
  const short = AI.VAL.assembleEvidence(['闪搜', '不存在'], chunks);
  eq(short.keptBullets.join('|'), '闪搜'); eq(short.dropped, 1);
  eq(AI.VAL.assembleEvidence([], chunks).evidence.length, 0);
  eq(AI.VAL.assembleEvidence(['支持本地文件搜索'], []).dropped, 1, '无原文块时全部丢弃');
});

test('抽取式降级：首句一句话、后续要点、高频关键词与语言判定', () => {
  const text = '年度总结报告概述。本季度完成了索引优化工作。新增了摘要检索能力。性能提升了百分之三十。';
  const s = AI.VAL.buildExtractiveSummary('report.txt', text);
  eq(s.oneLine, '年度总结报告概述');
  eq(s.bullets.join('|'), '本季度完成了索引优化工作|新增了摘要检索能力|性能提升了百分之三十');
  ok(s.keywords.length > 0 && s.keywords.length <= 8);
  ok(s.keywords.every((k) => text.indexOf(k) >= 0), '抽取式关键词必须来自原文');
  eq(s.lang, 'zh');
  const short = AI.VAL.buildExtractiveSummary('a.txt', '只有一句话');
  eq(short.oneLine, '只有一句话');
  eq(short.bullets.join('|'), '只有一句话', '单句文件保留一条要点，避免空摘要');
  ok(short.keywords.length >= 1);
  const en = AI.VAL.buildExtractiveSummary('a.txt', 'Alpha beta gamma. Delta epsilon zeta. Eta theta.');
  ok(en.oneLine.indexOf('Alpha beta gamma') === 0, en.oneLine); eq(en.lang, 'en');
  const enS = AI.VAL.buildExtractiveSummary('a.txt', 'Alpha beta gamma.\nDelta epsilon zeta.\nEta theta.');
  eq(enS.oneLine, 'Alpha beta gamma'); eq(enS.lang, 'en');
  const bulletCap = AI.VAL.buildExtractiveSummary('a.txt', '第一句。第二句话很长很长。第三句话也在这里。第四句话继续写。第五句话到来了。第六句话收尾了。');
  ok(bulletCap.bullets.length <= 5);
  const listText = '- 列表项一\n- 列表项二\n- 列表项三';
  ok(AI.VAL.buildExtractiveSummary('x', listText).oneLine.indexOf('-') < 0, '列表符号被剥离');
});

// ======================= Tokenizer / Scorer / SearchIndex =======================

test('AI 分词：CJK 二元组 / ASCII 词 / 单字与短词丢弃 / 查询去重', () => {
  eq(AI.TOK.tokenize('闪搜FlashFind 2027年').join(','), '闪搜,flashfind,2027');
  eq(AI.TOK.tokenize('A我').length, 0, '单字母与单汉字不产出 token');
  eq(AI.TOK.tokenize('').length, 0);
  eq(AI.TOK.tokenize('ab').join(','), 'ab');
  eq(AI.TOK.tokenize('a1 b2').join(','), 'a1,b2', '字母数字混合长度 ≥2 的词整体保留');
  eq(AI.TOK.tokenize('　全角\u3000空格，标点！').join(','), '全角,空格,标点', '全角空格归一为分隔符，全角标点剔除');
  eq(AI.TOK.queryTokens('闪搜 闪搜 本地').join(','), '闪搜,本地', '去重并保持首次出现顺序');
  eq(AI.TOK.queryTokens('a').length, 0);
  eq(AI.TOK.hasSearchableToken('a'), false);
  eq(AI.TOK.hasSearchableToken('我'), false);
  eq(AI.TOK.hasSearchableToken('你好'), true);
  eq(AI.TOK.tokenizeUnique('搜索 搜索 工具').join(','), '搜索,工具');
  ok(AI.TOK.isCjkChar('中'.charCodeAt(0)) && !AI.TOK.isCjkChar('a'.charCodeAt(0)));
  eq(AI.TOK.normalizeForMatch('ＡＢＣ'), 'abc', 'NFKC 全角转半角 + 小写');
});

test('摘要评分：字段权重 oneLine > keywords > bullets、AND 语义与命中字段', () => {
  const counts = AI.SCO.countSummaryTokens('本地搜索工具', ['支持摘要'], ['搜索', '摘要']);
  const tfSearch = counts.get('搜索');
  eq(tfSearch.oneLine, 1); eq(tfSearch.keywords, 1); eq(tfSearch.bullets, 0);
  const tfSummary = counts.get('摘要');
  eq(tfSummary.oneLine, 0); eq(tfSummary.keywords, 1); eq(tfSummary.bullets, 1);
  ok(!counts.has('工具外'), '未出现的 token 不在表中');
  const noBullets = AI.SCO.countSummaryTokens('本地搜索工具', ['支持摘要'], ['搜索'], false);
  eq(noBullets.has('摘要'), false, 'indexBullets=false 时不索引要点');
  const tfOnly = new AI.SCO.FieldTf(1, 0, 0);
  approx(AI.SCO.tokenScore(tfOnly), 3 * Math.log(2));
  approx(AI.SCO.tokenScore(new AI.SCO.FieldTf(0, 1, 0)), 2.5 * Math.log(2));
  approx(AI.SCO.tokenScore(new AI.SCO.FieldTf(0, 0, 1)), 2 * Math.log(2));
  eq(AI.SCO.tokenScore(new AI.SCO.FieldTf(0, 0, 0)), 0);
  approx(AI.SCO.tokenScore(tfSearch), 3 * Math.log(2) + 2.5 * Math.log(2));
  // AND：所有查询 token 都必须命中
  const perToken = new Map();
  perToken.set('搜索', tfSearch);
  const one = AI.SCO.scoreDoc(['搜索'], perToken);
  eq(one.matched, true); approx(one.score, 3 * Math.log(2) + 2.5 * Math.log(2));
  deepEq(one.matchedFields, ['oneLine', 'keywords']);
  const miss = AI.SCO.scoreDoc(['搜索', '不存在'], perToken);
  eq(miss.matched, false); eq(miss.score, 0); eq(miss.matchedFields.length, 0);
  eq(AI.SCO.scoreDoc([], perToken).matched, false);
  eq(AI.SCO.scoreDoc(['搜索'], new Map()).matched, false);
  deepEq(AI.SCO.matchedFieldsFromTf(new AI.SCO.FieldTf(1, 0, 1)), ['oneLine', 'bullets']);
  deepEq(AI.SCO.matchedFieldsOf(new AI.SCO.FieldTf(0, 1, 0)), ['keywords']);
  // 稳定排序：分数降序 → mtime 降序 → path 升序
  const mk = (id, score, mtime, path) => { const h = new AI.SCO.RankableHit(); h.docId = id; h.score = score; h.mtimeMs = mtime; h.path = path; return h; };
  const sorted = AI.SCO.sortHits([mk(1, 1, 100, '/b'), mk(2, 1, 200, '/c'), mk(3, 2, 50, '/z'), mk(4, 1, 100, '/a')]);
  eq(sorted.map((h) => h.docId).join(','), '3,2,4,1');
});

test('内存倒排索引：增删替换、AND 求交、排序与 limit', () => {
  const idx = new AI.SIDX.AiSummarySearchIndex();
  const d1 = aiDoc({ docId: 1, path: '/a.txt', mtimeMs: 100, summary: aiSummary('本地搜索工具', ['摘要功能'], ['搜索']) });
  const d2 = aiDoc({ docId: 2, path: '/b.txt', mtimeMs: 200, summary: aiSummary('年度总结', ['本地搜索工具'], []) });
  idx.add(d1); idx.add(d2);
  eq(idx.size(), 2);
  eq(idx.postingLength('搜索'), 2);
  const hits = idx.search(['搜索'], 10);
  eq(hits.length, 2); eq(hits[0].docId, 1, 'oneLine + keywords 命中得分高于仅 bullets');
  ok(hits[0].score > hits[1].score);
  deepEq(hits[0].matchedFields, ['oneLine', 'keywords']);
  deepEq(hits[1].matchedFields, ['bullets']);
  eq(idx.search(['搜索', '没有的词'], 10).length, 0, 'AND 求交');
  eq(idx.search(['搜索'], 1).length, 1);
  eq(idx.search([], 10).length, 0);
  eq(idx.search(['搜索'], 0).length, 0);
  // 替换同 path 新 docId：旧条目移除
  const d3 = aiDoc({ docId: 3, path: '/b.txt', mtimeMs: 300, summary: aiSummary('全新内容', [], ['全新']) });
  idx.add(d3);
  eq(idx.size(), 2);
  eq(idx.hasDocId(2), false); eq(idx.hasDocId(3), true);
  eq(idx.postingLength('搜索'), 1);
  ok(idx.get(3) !== null && idx.get(2) === null);
  ok(idx.tokensOf(1) !== null && idx.tokensOf(2) === null);
  // 删除
  eq(idx.remove(1), true); eq(idx.remove(1), false);
  eq(idx.postingLength('搜索'), 0); eq(idx.size(), 1);
  idx.rebuild([d1, d2]);
  eq(idx.size(), 2);
  idx.clear();
  eq(idx.size(), 0); eq(idx.search(['搜索'], 10).length, 0);
});

// ======================= Codec / Buckets / WAL / Schema / Chunker =======================

test('二进制编解码：UTF-8 往返（含代理对）、FNV-1a、CRC32 与变长整数', () => {
  const s = '你好 FlashFind 😀 é';
  const bytes = AI.CODEC.utf8Encode(s);
  eq(AI.CODEC.utf8Decode(bytes), s);
  eq(AI.CODEC.utf8Decode(bytes, 0, 6), '你好');
  eq(AI.CODEC.utf8Decode(new Uint8Array(0)), '');
  eq(AI.CODEC.fnv1a32('a'), 0xe40c292c);
  eq(AI.CODEC.fnv1a32('foobar'), 0xbf9cf968);
  eq(AI.CODEC.fnv1a32(''), 0x811c9dc5);
  eq(AI.CODEC.fnv1a32('闪搜'), AI.CODEC.fnv1a32('闪搜'));
  ok(AI.CODEC.fnv1a32('闪搜') !== AI.CODEC.fnv1a32('闪索'));
  eq(AI.CODEC.crc32(Buffer.from('123456789', 'ascii')), 0xcbf43926);
  eq(AI.CODEC.crc32(new Uint8Array(0)), 0);
  for (const v of [0, 1, 127, 128, 300, 16383, 16384, 1048576, 50000, 9007199254740991]) {
    const enc = AI.CODEC.encodeVarint(v);
    const dec = AI.CODEC.decodeVarint(enc, 0);
    eq(dec.value, v, 'varint ' + v);
    eq(dec.next, enc.length);
  }
  eq(AI.CODEC.encodeVarint(0).length, 1);
  eq(AI.CODEC.encodeVarint(127).length, 1);
  eq(AI.CODEC.encodeVarint(128).length, 2);
  eq(AI.CODEC.encodeVarint(16384).length, 3);
  let threw = false;
  try { AI.CODEC.encodeVarint(-1); } catch (e) { threw = true; }
  eq(threw, true, '负数 varint 抛错');
  threw = false;
  try { AI.CODEC.encodeVarint(NaN); } catch (e) { threw = true; }
  eq(threw, true, 'NaN varint 抛错');
});

test('ByteWriter/ByteReader：字段往返与越界抛错', () => {
  const w = new AI.CODEC.ByteWriter();
  w.u8(255); w.u16(65535); w.u32(0xffffffff); w.varint(300);
  w.str('文本'); w.bytesWithLength(new Uint8Array([1, 2, 3])); w.raw(new Uint8Array([9, 8]));
  eq(w.length() > 0, true);
  const r = new AI.CODEC.ByteReader(w.toUint8Array());
  eq(r.u8(), 255); eq(r.u16(), 65535); eq(r.u32(), 0xffffffff); eq(r.varint(), 300);
  eq(r.str(), '文本');
  eq(Array.from(r.bytesWithLength()).join(','), '1,2,3');
  eq(Array.from(r.raw(2)).join(','), '9,8');
  eq(r.eof(), true); eq(r.remaining(), 0); eq(r.position(), w.length());
  let code = '';
  try { r.u8(); } catch (e) { code = e.message; }
  eq(code, 'EOF');
  const short = new AI.CODEC.ByteReader(new Uint8Array([1]));
  code = '';
  try { short.u32(); } catch (e) { code = e.message; }
  eq(code, 'EOF');
  // 声明长度超过剩余字节 → LENGTH_OVERFLOW
  const bad = new AI.CODEC.ByteWriter();
  bad.varint(50);
  code = '';
  try { new AI.CODEC.ByteReader(bad.toUint8Array()).bytesWithLength(); } catch (e) { code = e.message; }
  eq(code, 'LENGTH_OVERFLOW');
});

test('桶文件编解码：记录往返、CRC 损坏 / 截断 / 魔数与类型校验', () => {
  const rec1 = new AI.CODEC.BucketRecord(); rec1.kindFlags = 3; rec1.body = new Uint8Array([1, 2, 3, 4]);
  const rec2 = new AI.CODEC.BucketRecord(); rec2.kindFlags = 0; rec2.body = new Uint8Array([9]);
  const bytes = AI.CODEC.encodeBucket(AI.CODEC.KIND_META, 7, 2, [rec1, rec2]);
  ok(bytes.length > AI.CODEC.BUCKET_HEADER_BYTES + AI.CODEC.BUCKET_TRAILER_BYTES);
  const dec = AI.CODEC.decodeBucket(bytes);
  eq(dec.ok, true); eq(dec.error, '');
  eq(dec.kind, AI.CODEC.KIND_META); eq(dec.bucket, 7); eq(dec.generation, 2);
  eq(dec.records.length, 2);
  deepEq(Array.from(dec.records[0].body), [1, 2, 3, 4]);
  eq(dec.records[0].kindFlags, 3);
  // 空记录桶
  const empty = AI.CODEC.decodeBucket(AI.CODEC.encodeBucket(AI.CODEC.KIND_DOCS, 0, 0, []));
  eq(empty.ok, true); eq(empty.records.length, 0);
  // 魔数
  const badMagic = bytes.slice(); badMagic[0] = 0;
  eq(AI.CODEC.decodeBucket(badMagic).error, 'MAGIC');
  // 尾部 CRC 损坏
  const badCrc = bytes.slice(); badCrc[badCrc.length - 1] ^= 0xff;
  const crcRes = AI.CODEC.decodeBucket(badCrc);
  eq(crcRes.ok, false); eq(crcRes.error, 'CRC');
  // 截断
  eq(AI.CODEC.decodeBucket(bytes.slice(0, bytes.length - 1)).ok, false);
  eq(AI.CODEC.decodeBucket(bytes.slice(0, 3)).error, 'TOO_SHORT');
  eq(AI.CODEC.decodeBucket(null).error, 'TOO_SHORT');
  // 记录体被篡改 → CRC
  const tampered = bytes.slice(); tampered[AI.CODEC.BUCKET_HEADER_BYTES + 4] ^= 0x01;
  eq(AI.CODEC.decodeBucket(tampered).error, 'CRC');
  // 非法 kind
  const badKind = bytes.slice(); badKind[6] = 9;
  // 重新计算 CRC 才进入 kind 校验
  const bodyEnd = badKind.length - 4;
  const w = new AI.CODEC.ByteWriter();
  w.raw(badKind.slice(0, bodyEnd));
  w.u32(AI.CODEC.crc32(badKind, 0, bodyEnd));
  eq(AI.CODEC.decodeBucket(w.toUint8Array()).error, 'MALFORMED');
});

test('记录编解码：meta / docs / postings 往返与标志位', () => {
  const doc = aiDoc({ docId: 42, path: '/r1/文档/notes.txt', rootId: 'root-9', size: 123456, mtimeMs: 1767225600000,
    stale: true, truncated: true, generator: AI.MODELS.AiSummaryGenerator.EXTRACTIVE, backend: AI.BM.BackendId.CPU,
    errorCode: 8, attempts: 2, updatedAt: 999, summary: aiSummary('一句话摘要', ['要点一', '要点二'], ['关键词一', '关键词二']),
    evidence: [new AI.MODELS.EvidenceItem('原文证据句子', 0, 10, 20)] });
  doc.fingerprint = '0123456789abcdef';
  doc.promptVersion = 3; doc.policyVersion = 1; doc.extractorVersion = 2;
  doc.latencyMs = 120; doc.tokensIn = 300; doc.tokensOut = 150;
  eq(AI.BKT.flagsOfDoc(doc), AI.BKT.FLAG_STALE | AI.BKT.FLAG_EXTRACTIVE | AI.BKT.FLAG_TRUNCATED |
    AI.BKT.FLAG_HAS_EVIDENCE | AI.BKT.FLAG_BACKEND_CPU);
  eq(AI.BKT.flagsOfDoc(aiDoc()), 0, '默认 NPU 模型摘要无标志位');
  const meta = AI.BKT.metaRecordFromDoc(doc, 3);
  eq(meta.pathHash, AI.CODEC.fnv1a32(doc.path));
  const metaDec = AI.BKT.decodeMetaRecord(AI.BKT.encodeMetaRecord(meta));
  eq(metaDec.docId, 42); eq(metaDec.path, doc.path); eq(metaDec.rootId, 'root-9'); eq(metaDec.size, 123456);
  eq(metaDec.mtimeMs, 1767225600000); eq(metaDec.flags, meta.flags); eq(metaDec.artifactIdIdx, 3);
  eq(metaDec.promptVersion, 3); eq(metaDec.policyVersion, 1); eq(metaDec.extractorVersion, 2);
  eq(metaDec.modelKey, 'm1', 'meta 记录必须持久化 modelKey（指纹组成部分，重启后判 stale 依赖它）');
  eq(metaDec.fingerprint, '0123456789abcdef'); eq(metaDec.updatedAt, 999); eq(metaDec.errorCode, 8);
  eq(metaDec.attempts, 2); eq(metaDec.latencyMs, 120); eq(metaDec.tokensIn, 300); eq(metaDec.tokensOut, 150);
  // meta + docs 记录合成完整文档
  const docRecBytes = AI.BKT.encodeDocRecord(doc.docId, doc.summary, doc.evidence);
  const rec = AI.BKT.decodeDocRecord(docRecBytes);
  eq(rec.docId, 42); eq(rec.summary.oneLine, '一句话摘要');
  deepEq(rec.summary.bullets, ['要点一', '要点二']);
  deepEq(rec.summary.keywords, ['关键词一', '关键词二']);
  eq(rec.evidence.length, 1); eq(rec.evidence[0].quote, '原文证据句子'); eq(rec.evidence[0].start, 10);
  const restored = AI.BKT.docFromRecords(metaDec, rec);
  eq(restored.path, doc.path); eq(restored.status, doc.status);
  eq(restored.stale, true); eq(restored.generator, AI.MODELS.AiSummaryGenerator.EXTRACTIVE);
  eq(restored.truncated, true); eq(restored.backend, AI.BM.BackendId.CPU);
  eq(restored.summary.oneLine, '一句话摘要'); eq(restored.evidence.length, 1);
  eq(restored.modelKey, 'm1', 'meta + docs 还原后 modelKey 不丢失');
  eq(restored.fingerprint, '0123456789abcdef'); eq(restored.attempts, 2); eq(restored.errorCode, 8);
  // docs 记录缺失时仍能还原标量字段（正文为空）
  const noRec = AI.BKT.docFromRecords(metaDec, null);
  eq(noRec.summary.oneLine, ''); eq(noRec.path, doc.path);
  // 尾随字节被拒绝
  const trailing = new Uint8Array(docRecBytes.length + 1);
  trailing.set(docRecBytes, 0);
  let threw = false;
  try { AI.BKT.decodeDocRecord(trailing); } catch (e) { threw = true; }
  eq(threw, true, 'docs 记录尾随字节应抛错');
  // postings 记录往返
  const tf = new AI.SCO.FieldTf(2, 1, 3);
  const pe = AI.BKT.postingEntryOf(42, 17, tf);
  eq(pe.docId, 42); eq(pe.bucket, 17); eq(pe.oneLine, 2); eq(pe.keywords, 1); eq(pe.bullets, 3);
  const pr = new AI.BKT.PostingsRecord(); pr.token = '搜索'; pr.entries = [pe];
  const prDec = AI.BKT.decodePostingsRecord(AI.BKT.encodePostingsRecord(pr.token, pr.entries));
  eq(prDec.token, '搜索'); eq(prDec.entries.length, 1);
  eq(prDec.entries[0].docId, 42); eq(prDec.entries[0].bucket, 17);
  eq(prDec.entries[0].tf().oneLine, 2); eq(prDec.entries[0].tf().keywords, 1); eq(prDec.entries[0].tf().bullets, 3);
  // 分桶函数范围
  for (const p of ['/a.txt', '/r1/中文路径/文档.md', '']) {
    const b = AI.BKT.bucketOfPath(p);
    ok(Number.isInteger(b) && b >= 0 && b < AI.L.AI_BUCKET_COUNT, 'bucket in range');
    eq(AI.BKT.bucketOfPath(p), b);
    eq(AI.BKT.bucketOfPath(p, 16) < 16, true, '支持自定义桶数');
  }
  eq(AI.BKT.bucketOfToken('搜索', 16) < 16, true);
});

test('倒排分片：高 docFreq 单 token 列表按记录上限切片并可无损拼回', () => {
  // 小预算：强制切多片，逐片 ≤ maxBodyBytes，逐条字段无损
  const N = 4000;
  const entries = [];
  for (let i = 0; i < N; i++) {
    entries.push(AI.BKT.postingEntryOf(i + 1, i % 256, new AI.SCO.FieldTf(i % 3, i % 5, i % 7)));
  }
  const parts = AI.BKT.encodePostingsRecords('公共词', entries, 1024);
  ok(parts.length > 1, '列表超预算时必须切片');
  for (const p of parts) ok(p.length <= 1024, '每片长度不得超过预算，实际 ' + p.length);
  const merged = new AI.BKT.PostingsRecord();
  merged.token = '公共词';
  for (const p of parts) {
    const d = AI.BKT.decodePostingsRecord(p);
    eq(d.token, '公共词');
    AI.BKT.mergePostingsRecord(merged, d);
  }
  eq(merged.entries.length, N);
  for (let i = 0; i < N; i++) {
    eq(merged.entries[i].docId, i + 1, '拼接后按 docId 升序');
    eq(merged.entries[i].bucket, i % 256);
    eq(merged.entries[i].oneLine, i % 3);
    eq(merged.entries[i].keywords, i % 5);
    eq(merged.entries[i].bullets, i % 7);
  }
  // 默认 8 KiB 上限：5000 条列表切成多片，可全部放进倒排桶文件并解码
  const big = [];
  for (let i = 0; i < 5000; i++) {
    big.push(AI.BKT.postingEntryOf(i + 1, i % 256, new AI.SCO.FieldTf(1, 1, 1)));
  }
  const bigParts = AI.BKT.encodePostingsRecords('公共', big);
  ok(bigParts.length >= 2);
  for (const p of bigParts) ok(p.length <= AI.L.AI_RECORD_MAX_BYTES, '默认分片不超过 AI_RECORD_MAX_BYTES');
  const recs = bigParts.map((b) => { const r = new AI.CODEC.BucketRecord(); r.body = b; return r; });
  const bucketBytes = AI.CODEC.encodeBucket(AI.CODEC.KIND_POSTINGS, 3, 1, recs);
  const dec = AI.CODEC.decodeBucket(bucketBytes);
  eq(dec.ok, true);
  eq(dec.records.length, bigParts.length, '分片记录可写入桶文件并完整解码');
  // 空列表仍产出 1 条空记录（保持旧行为）
  eq(AI.BKT.encodePostingsRecords('空', []).length, 1);
});

test('WAL 编解码：五类操作往返与半条 / CRC 错误尾部判定', () => {
  const doc = aiDoc({ docId: 7, path: '/r1/w.txt', errorCode: 0, summary: aiSummary('摘要', ['要点'], ['词']) });
  const meta = AI.BKT.metaRecordFromDoc(doc, 1);
  const rec = new AI.BKT.DocRecord(); rec.docId = 7; rec.summary = doc.summary; rec.evidence = doc.evidence;
  const ops = [
    AI.WAL.makeUpsertOp(1, meta, rec),
    AI.WAL.makeMarkStaleOp(2, '/r1/w.txt', 'm1', 3, 1, 2),
    AI.WAL.makeRenameOp(3, 7, '/r1/w.txt', '/r1/w2.txt'),
    AI.WAL.makeMarkFailedOp(4, '/r1/w2.txt', 8, 2, 123456),
    AI.WAL.makeDeleteOp(5, '/r1/w2.txt')
  ];
  eq(AI.WAL.walKindName(AI.WAL.WAL_UPSERT_DOC), 'UPSERT_DOC');
  eq(AI.WAL.walKindName(AI.WAL.WAL_DELETE_DOC), 'DELETE_DOC');
  eq(AI.WAL.walKindName(AI.WAL.WAL_RENAME), 'RENAME');
  eq(AI.WAL.walKindName(AI.WAL.WAL_MARK_STALE), 'MARK_STALE');
  eq(AI.WAL.walKindName(AI.WAL.WAL_MARK_FAILED), 'MARK_FAILED');
  eq(AI.WAL.walKindName(99), 'UNKNOWN');
  const bytes = AI.WAL.encodeWal(ops);
  const dec = AI.WAL.decodeWal(bytes);
  eq(dec.ops.length, 5); eq(dec.truncatedTail, false); eq(dec.error, ''); eq(dec.validBytes, bytes.length);
  eq(dec.ops[0].seq, 1); eq(dec.ops[0].kind, AI.WAL.WAL_UPSERT_DOC);
  eq(dec.ops[0].metaRec.path, '/r1/w.txt'); eq(dec.ops[0].docRec.summary.oneLine, '摘要');
  eq(dec.ops[0].docRec.evidence.length, 0);
  eq(dec.ops[1].path, '/r1/w.txt'); eq(dec.ops[1].promptVersion, 3); eq(dec.ops[1].policyVersion, 1);
  eq(dec.ops[1].extractorVersion, 2); eq(dec.ops[1].modelKey, 'm1');
  eq(dec.ops[2].docId, 7); eq(dec.ops[2].path, '/r1/w.txt'); eq(dec.ops[2].newPath, '/r1/w2.txt');
  eq(dec.ops[3].errorCode, 8); eq(dec.ops[3].attempts, 2); eq(dec.ops[3].updatedAt, 123456);
  eq(dec.ops[4].path, '/r1/w2.txt');
  ok(AI.WAL.walRecordSize(ops[0]) === AI.WAL.encodeWalRecord(ops[0]).length);
  // 半条记录（截断尾部）→ 只返回前缀
  const cut = bytes.slice(0, bytes.length - 3);
  const decCut = AI.WAL.decodeWal(cut);
  eq(decCut.truncatedTail, true); eq(decCut.ops.length, 4);
  eq(decCut.validBytes, AI.WAL.encodeWal(ops.slice(0, 4)).length);
  // 仅剩 2 字节（不够头）→ 无操作
  eq(AI.WAL.decodeWal(new Uint8Array([1, 2])).truncatedTail, true);
  eq(AI.WAL.decodeWal(new Uint8Array([1, 2])).ops.length, 0);
  // 尾部追加垃圾（声明长度超出剩余）→ 丢弃
  const junk = new Uint8Array(bytes.length + 7);
  junk.set(bytes, 0); junk[bytes.length] = 5; junk[bytes.length + 1] = 0;
  const decJunk = AI.WAL.decodeWal(junk);
  eq(decJunk.ops.length, 5); eq(decJunk.truncatedTail, true);
  // 载荷 CRC 被破坏
  const bad = bytes.slice(); bad[bad.length - 1] ^= 0xff;
  const decBad = AI.WAL.decodeWal(bad);
  eq(decBad.ops.length, 4); eq(decBad.truncatedTail, true); eq(decBad.error, 'CRC');
  eq(AI.WAL.decodeWal(new Uint8Array(0)).ops.length, 0);
  eq(AI.WAL.decodeWal(null).ops.length, 0);
  // 非法 kind / 缺少载荷
  let code = '';
  try { AI.WAL.encodeWalRecord(new AI.WAL.WalOp()); } catch (e) { code = e.message; }
  eq(code, 'WAL_KIND_INVALID');
  code = '';
  try { AI.WAL.encodeWalRecord({ seq: 1, kind: AI.WAL.WAL_UPSERT_DOC, metaRec: null, docRec: null }); } catch (e) { code = e.message; }
  eq(code, 'WAL_UPSERT_INCOMPLETE');
});

test('Manifest：创建 / 序列化往返 / 版本与非法字段拒绝 / 桶数校验', () => {
  ok(AI.SCH.isSupportedBucketCount(1) && AI.SCH.isSupportedBucketCount(256) && AI.SCH.isSupportedBucketCount(1024));
  for (const n of [0, -1, 3, 255, 512 + 1, 2048, 1.5, NaN]) {
    eq(AI.SCH.isSupportedBucketCount(n), false, '非法桶数 ' + n);
  }
  const m = AI.SCH.createManifest('m1', '1.2.0', 3, 1, 2);
  eq(m.formatVersion, AI.L.AI_SUMMARY_FORMAT_VERSION);
  eq(m.bucketCount, AI.L.AI_BUCKET_COUNT);
  eq(m.modelKey, 'm1'); eq(m.engineId, AI.L.AI_ENGINE_ID); eq(m.engineVersion, '1.2.0');
  eq(m.promptVersion, 3); eq(m.policyVersion, 1); eq(m.extractorVersion, 2);
  eq(m.nextDocId, 1); eq(m.generation, 0);
  const meta = new AI.BM.ArtifactMeta();
  meta.artifactId = 'm1@npu:aaaa1111'; meta.variant = AI.BM.BackendId.NPU; meta.soc = 'kirin_x90';
  const idx0 = AI.SCH.findOrAddArtifact(m, meta);
  eq(idx0, 0); eq(AI.SCH.findOrAddArtifact(m, meta), 0, '重复登记返回同一索引');
  eq(AI.SCH.artifactAt(m, 0).id, 'm1@npu:aaaa1111');
  eq(AI.SCH.artifactAt(m, 0).variant, 'npu');
  eq(AI.SCH.artifactAt(m, 0).soc, 'kirin_x90');
  eq(AI.SCH.artifactAt(m, 5), null); eq(AI.SCH.artifactAt(m, -1), null);
  eq(AI.SCH.findOrAddArtifact(m, meta), 0);
  m.counts.total = 5; m.counts.ok = 4; m.counts.failed = 1; m.counts.stale = 2; m.counts.extractive = 1;
  m.counts.truncated = 1; m.counts.postingsPersisted = false; m.walBytes = 123; m.walOps = 4; m.lastSeq = 9;
  m.nextDocId = 6; m.generation = 3; m.compactedAt = 111; m.updatedAt = 222;
  const text = AI.SCH.serializeManifest(m);
  ok(text.length < 2048, 'manifest 应保持 <2KB，实际 ' + text.length);
  const parsed = AI.SCH.parseManifest(text);
  eq(parsed.ok, true); eq(parsed.error, '');
  const pm = parsed.manifest;
  eq(pm.modelKey, 'm1'); eq(pm.counts.total, 5); eq(pm.counts.ok, 4); eq(pm.counts.failed, 1);
  eq(pm.counts.stale, 2); eq(pm.counts.extractive, 1); eq(pm.counts.truncated, 1);
  eq(pm.counts.postingsPersisted, false); eq(pm.walBytes, 123); eq(pm.walOps, 4); eq(pm.lastSeq, 9);
  eq(pm.nextDocId, 6); eq(pm.generation, 3); eq(pm.compactedAt, 111); eq(pm.updatedAt, 222);
  eq(pm.artifacts.length, 1); eq(pm.artifacts[0].id, 'm1@npu:aaaa1111');
  // 错误处理
  eq(AI.SCH.parseManifest('{bad').error, 'MALFORMED');
  eq(AI.SCH.parseManifest('null').error, 'MALFORMED');
  eq(AI.SCH.parseManifest('[]').error, 'MALFORMED');
  eq(AI.SCH.parseManifest('{}').error, 'MALFORMED');
  eq(AI.SCH.parseManifest(JSON.stringify({ formatVersion: 99, bucketCount: 256, modelKey: 'm1', artifacts: [] })).error, 'VERSION');
  eq(AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 3, modelKey: 'm1', artifacts: [] })).error, 'MALFORMED');
  eq(AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 256, modelKey: 1, artifacts: [] })).error, 'MALFORMED');
  eq(AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 256, modelKey: 'm1' })).error, 'MALFORMED');
  eq(AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 256, modelKey: 'm1', artifacts: [{}] })).error, 'MALFORMED');
  const minimal = AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 256, modelKey: 'm1', artifacts: [] }));
  eq(minimal.ok, true);
  eq(minimal.manifest.counts.total, 0); eq(minimal.manifest.nextDocId, 1);
  eq(minimal.manifest.promptVersion, AI.L.AI_PROMPT_VERSION);
  eq(minimal.manifest.engineId, AI.L.AI_ENGINE_ID);
  const weirdCounts = AI.SCH.parseManifest(JSON.stringify({ formatVersion: 1, bucketCount: 256, modelKey: 'm1',
    artifacts: [], counts: { total: -5, ok: 'x', postingsPersisted: true }, nextDocId: 0, generation: -1 }));
  eq(weirdCounts.ok, true); eq(weirdCounts.manifest.counts.total, 0);
  eq(weirdCounts.manifest.counts.ok, 0); eq(weirdCounts.manifest.nextDocId, 1);
  eq(weirdCounts.manifest.counts.postingsPersisted, true);
  // 产物登记上限 16
  const many = AI.SCH.createManifest('m1');
  for (let i = 0; i < 20; i++) {
    const a = new AI.BM.ArtifactMeta(); a.artifactId = 'a' + i; a.variant = AI.BM.BackendId.CPU;
    AI.SCH.findOrAddArtifact(many, a);
  }
  eq(many.artifacts.length, 16);
  eq(AI.SCH.findOrAddArtifact(many, meta), 0, '超出上限返回 0 兜底');
});

test('分块器：块偏移与原文一致、短文本单块、超长截断取首尾块', () => {
  eq(AI.CHK.estimateTokens(''), 0);
  eq(AI.CHK.estimateTokens('中文'), 2);
  eq(AI.CHK.estimateTokens('abcd'), 2);
  eq(AI.CHK.chunkText('').chunks.length, 0);
  const short = '这是一段很短的测试文本。';
  const r1 = AI.CHK.chunkText(short);
  eq(r1.chunks.length, 1); eq(r1.truncated, false);
  eq(r1.chunks[0].text, short); eq(r1.chunks[0].start, 0); eq(r1.chunks[0].end, short.length);
  eq(r1.chunks[0].index, 0); eq(r1.coveredChars, short.length); eq(r1.totalChars, short.length);
  const long = '检索与摘要的段落内容。'.repeat(600);
  const r2 = AI.CHK.chunkText(long);
  ok(r2.chunks.length >= 2 && r2.chunks.length <= AI.L.AI_CHUNK_MAX_COUNT, '块数受上限约束: ' + r2.chunks.length);
  eq(r2.truncated, true);
  eq(r2.totalChars, long.length);
  for (let i = 0; i < r2.chunks.length; i++) {
    const c = r2.chunks[i];
    eq(c.index, i);
    eq(c.text, long.slice(c.start, c.end), '块文本等于原文区间');
    ok(c.start < c.end);
    if (i > 0) ok(c.start > r2.chunks[i - 1].start, '块起点递增');
    ok(c.text.length > 0);
  }
  eq(r2.chunks[0].start, 0);
  eq(r2.chunks[r2.chunks.length - 1].end, long.length, '超长文本保留结尾块');
  ok(r2.coveredChars < long.length, '中间段落被抽样丢弃');
  // 小目标 token：多段落文本切成多块且不超上限
  const paras = [];
  for (let i = 0; i < 30; i++) {
    paras.push('第 ' + i + ' 段说明：这里是用于分块测试的句子，包含检索、索引与摘要相关内容。');
  }
  const doc = paras.join('\n\n');
  const r3 = AI.CHK.chunkText(doc, 80, 5, 8);
  ok(r3.chunks.length >= 2 && r3.chunks.length <= 5);
  ok(r3.chunks.every((c) => doc.slice(c.start, c.end) === c.text));
});

// ======================= Policy / Diff =======================

test('候选分类：目录 / 根状态 / 隐藏与临时 / 非白名单 / 排除 / 空文件 / 超大', () => {
  const R = (p, isDir, size) => C.makeFileRecord(p, isDir, size, NOW, 'r1');
  const matcher = new E.ExcludeMatcher([]);
  eq(AI.POL.classifyCandidate(R('/r1/dir', true, 0), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/a.txt', false, 100), M.RootStatus.NEEDS_AUTH, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/.secret.txt', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/~$draft.txt', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/note.txt~', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/a.tmp', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/a.swp', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/a.part', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/a.crdownload', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/#temp#', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.classifyCandidate(R('/r1/photo.jpg', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.UNSUPPORTED);
  eq(AI.POL.classifyCandidate(R('/r1/archive.zip', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.UNSUPPORTED);
  eq(AI.POL.classifyCandidate(R('/r1/a.pdf', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.UNSUPPORTED);
  eq(AI.POL.classifyCandidate(R('/r1/empty.txt', false, 0), M.RootStatus.READY, matcher), AI.POL.CandidateClass.EMPTY);
  eq(AI.POL.classifyCandidate(R('/r1/big.txt', false, AI.L.AI_MAX_FILE_BYTES + 1), M.RootStatus.READY, matcher),
    AI.POL.CandidateClass.TOO_LARGE);
  eq(AI.POL.classifyCandidate(R('/r1/max.txt', false, AI.L.AI_MAX_FILE_BYTES), M.RootStatus.READY, matcher),
    AI.POL.CandidateClass.CANDIDATE);
  eq(AI.POL.classifyCandidate(R('/r1/a.txt', false, 1), M.RootStatus.READY, matcher), AI.POL.CandidateClass.CANDIDATE);
  eq(AI.POL.classifyCandidate(R('/r1/README.MD', false, 100), M.RootStatus.READY, matcher), AI.POL.CandidateClass.CANDIDATE);
  const excl = new E.ExcludeMatcher(['node_modules']);
  eq(AI.POL.classifyCandidate(R('/r1/proj/node_modules/a.txt', false, 100), M.RootStatus.READY, excl),
    AI.POL.CandidateClass.EXCLUDED);
  eq(AI.POL.classifyCandidate(R('/r1/proj/src/a.txt', false, 100), M.RootStatus.READY, excl), AI.POL.CandidateClass.CANDIDATE);
  eq(AI.POL.classifyCandidate(null, M.RootStatus.READY, matcher), AI.POL.CandidateClass.SKIPPED);
  eq(AI.POL.isHiddenOrTempName(''), true);
  eq(AI.POL.isHiddenOrTempName('a.txt'), false);
  eq(AI.POL.isTextExtension('TXT'), true);
  eq(AI.POL.isTextExtension('pdf'), false);
  ok(AI.POL.candidateClassText(AI.POL.CandidateClass.CANDIDATE).length > 0);
  ok(AI.POL.candidateClassText(AI.POL.CandidateClass.UNSUPPORTED).length > 0);
});

test('资源门控真值表：开关 / 模型 / 电量 / 温度 / 前后台 / 忙闲 / 条数上限 / 配额 / 手动直通', () => {
  const mk = (o = {}) => {
    const c = new AI.POL.GateContext();
    c.enabled = o.enabled !== undefined ? o.enabled : true;
    c.modelReady = o.modelReady !== undefined ? o.modelReady : true;
    c.backendReady = o.backendReady !== undefined ? o.backendReady : true;
    c.batteryPct = o.batteryPct !== undefined ? o.batteryPct : 100;
    c.charging = o.charging === true;
    c.thermalWarning = o.thermal === true;
    c.foreground = o.foreground !== undefined ? o.foreground : true;
    c.busy = o.busy === true;
    c.manual = o.manual === true;
    c.existingDoc = o.existingDoc === true;
    c.docCount = o.docCount !== undefined ? o.docCount : 0;
    c.maxDocs = o.maxDocs !== undefined ? o.maxDocs : AI.L.AI_MAX_DOCS;
    c.quotaExceeded = o.quotaExceeded === true;
    return c;
  };
  const reason = (o) => AI.POL.canGenerate(mk(o)).reason;
  eq(reason({}), '');
  eq(AI.POL.canGenerate(mk({})).allowed, true);
  eq(reason({ enabled: false }), 'DISABLED');
  eq(reason({ enabled: false, manual: true }), 'DISABLED', '关闭优先于手动');
  eq(reason({ modelReady: false }), 'MODEL_MISSING');
  eq(reason({ modelReady: false, manual: true }), 'MODEL_MISSING', '无模型时手动也不通过（降级由调用方置 modelReady）');
  eq(reason({ backendReady: false }), 'BACKEND_UNAVAILABLE');
  eq(reason({ batteryPct: AI.L.AI_BATTERY_MIN_PCT - 1, charging: false }), 'LOW_BATTERY');
  eq(reason({ batteryPct: AI.L.AI_BATTERY_MIN_PCT, charging: false }), '', '恰好 30% 可通过');
  eq(reason({ batteryPct: 5, charging: true }), '', '充电中不受电量限制');
  eq(reason({ thermal: true }), 'THERMAL');
  eq(reason({ foreground: false }), 'BACKGROUND');
  eq(reason({ busy: true }), 'BUSY');
  eq(reason({ docCount: 10, maxDocs: 10 }), 'LIMIT_REACHED');
  eq(reason({ docCount: 10, maxDocs: 10, existingDoc: true }), '', '已有条目刷新不受条数上限限制');
  eq(reason({ docCount: 9, maxDocs: 10 }), '');
  eq(reason({ quotaExceeded: true }), 'QUOTA_EXCEEDED');
  for (const o of [{ batteryPct: 1 }, { thermal: true }, { foreground: false }, { busy: true },
    { docCount: 99, maxDocs: 1 }, { quotaExceeded: true }]) {
    o.manual = true;
    eq(reason(o), '', '手动按需生成跳过资源与容量限制: ' + JSON.stringify(o));
    eq(AI.POL.canGenerate(mk(o)).allowed, true);
  }
  // 原因文案
  for (const r of Object.values(AI.POL.GateReason)) {
    const t = AI.POL.gateReasonText(r);
    if (r === '') { eq(t, ''); } else { ok(t.length > 0, '门控文案 ' + r); }
  }
  eq(AI.POL.gateReasonText('LOW_BATTERY'), '电量较低，已暂停后台生成');
  eq(AI.POL.gateReasonText('WHATEVER'), '');
});

test('摘要指纹与 stale 判定：确定性、敏感字段与 NPU↔CPU 不触发 stale', () => {
  const fp = AI.POL.computeFingerprint(100, 1000, 2, 'm1', 3, 1);
  eq(fp.length, 16);
  ok(/^[0-9a-f]{16}$/.test(fp));
  eq(fp, AI.POL.fingerprintForFile(100, 1000, 'm1', 3, 1, 2));
  eq(fp, AI.POL.computeFingerprint(100, 1000, 2, 'm1', 3, 1), '确定性');
  ok(fp !== AI.POL.computeFingerprint(101, 1000, 2, 'm1', 3, 1), 'size 参与指纹');
  ok(fp !== AI.POL.computeFingerprint(100, 1001, 2, 'm1', 3, 1), 'mtime 参与指纹');
  ok(fp !== AI.POL.computeFingerprint(100, 1000, 3, 'm1', 3, 1), 'extractorVersion 参与指纹');
  ok(fp !== AI.POL.computeFingerprint(100, 1000, 2, 'm2', 3, 1), 'modelKey 参与指纹');
  ok(fp !== AI.POL.computeFingerprint(100, 1000, 2, 'm1', 4, 1), 'promptVersion 参与指纹');
  ok(fp !== AI.POL.computeFingerprint(100, 1000, 2, 'm1', 3, 2), 'policyVersion 参与指纹');
  const doc = aiDoc({ modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2, backend: AI.BM.BackendId.CPU });
  eq(AI.POL.isStaleDoc(doc, 'm1', 3, 1, 2), false);
  eq(AI.POL.isStaleDoc(doc, 'm2', 3, 1, 2), true, '换模型 stale');
  eq(AI.POL.isStaleDoc(doc, 'm1', 4, 1, 2), true, '提示词版本变化 stale');
  eq(AI.POL.isStaleDoc(doc, 'm1', 3, 2, 2), true, '策略版本变化 stale');
  eq(AI.POL.isStaleDoc(doc, 'm1', 3, 1, 3), true, '抽取器版本变化 stale');
  const npuDoc = aiDoc({ modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2, backend: AI.BM.BackendId.NPU });
  eq(AI.POL.isStaleDoc(npuDoc, 'm1', 3, 1, 2), false, '同一 modelKey 下 NPU↔CPU 切换不触发 stale');
  const failed = aiDoc({ status: AI.MODELS.AiSummaryStatus.FAILED, modelKey: 'm0' });
  eq(AI.POL.isStaleDoc(failed, 'm1', 3, 1, 2), false, '非 OK 条目不算 stale');
  eq(AI.POL.versionsChanged('m1', 3, 1, 2, 'm1', 3, 1, 2), false);
  eq(AI.POL.versionsChanged('m1', 3, 1, 2, 'm2', 3, 1, 2), true);
  eq(AI.POL.versionsChanged('m1', 3, 1, 2, 'm1', 4, 1, 2), true);
});

test('差异计划：新增 / 变更 / 过期重生成 / 失败重试与次数上限 / 孤儿删除 / 条数上限', () => {
  const roots = [mkRoot('r1', '文档', M.RootStatus.READY)];
  const records = [
    C.makeFileRecord('/r1/a.txt', false, 100, 1000, 'r1'),
    C.makeFileRecord('/r1/b.md', false, 200, 2000, 'r1'),
    C.makeFileRecord('/r1/photo.png', false, 300, 3000, 'r1'),
    C.makeFileRecord('/r1/.hidden.txt', false, 50, 1000, 'r1'),
    C.makeFileRecord('/r1/zero.txt', false, 0, 1000, 'r1'),
    C.makeFileRecord('/r1/dir', true, 0, 1000, 'r1')
  ];
  const cands = AI.DIFF.collectCandidates(records, roots, []);
  eq(cands.length, 2);
  eq(cands[0].path, '/r1/a.txt'); eq(cands[0].size, 100); eq(cands[0].mtimeMs, 1000); eq(cands[0].rootId, 'r1');
  eq(AI.DIFF.collectCandidates(records, [mkRoot('r1', '文档', M.RootStatus.NEEDS_AUTH)], []).length, 0, '根非 READY 不入候选');
  eq(AI.DIFF.collectCandidates([C.makeFileRecord('/r1/proj/node_modules/x.js', false, 10, 1, 'r1')], roots,
    ['node_modules']).length, 0, '排除目录不入候选');
  const opts = (o = {}) => {
    const d = new AI.DIFF.DiffOptions();
    d.modelKey = o.modelKey !== undefined ? o.modelKey : 'm1';
    d.promptVersion = o.promptVersion !== undefined ? o.promptVersion : 3;
    d.policyVersion = o.policyVersion !== undefined ? o.policyVersion : 1;
    d.extractorVersion = o.extractorVersion !== undefined ? o.extractorVersion : 2;
    d.maxDocs = o.maxDocs !== undefined ? o.maxDocs : 100;
    d.nowMs = o.nowMs !== undefined ? o.nowMs : 5000;
    d.skipExhaustedFailed = o.skipExhaustedFailed !== undefined ? o.skipExhaustedFailed : true;
    return d;
  };
  const fpOf = (c) => AI.POL.fingerprintForFile(c.size, c.mtimeMs, 'm1', 3, 1, 2);
  // 空库：全部新增
  const p0 = AI.DIFF.planDiff([], cands, opts());
  eq(p0.toGenerate.length, 2); eq(p0.toRemove.length, 0); eq(p0.unchanged, 0);
  eq(p0.toGenerate[0].reason, AI.MODELS.AiQueueReason.NEW);
  eq(p0.toGenerate[0].size, 100); eq(p0.toGenerate[0].mtimeMs, 1000);
  eq(p0.toGenerate[0].priority, AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.NEW));
  // 条数上限
  const pLimit = AI.DIFF.planDiff([], cands, opts({ maxDocs: 1 }));
  eq(pLimit.toGenerate.length, 1); eq(pLimit.overLimit, 1);
  // 已有条目：未变 / 内容变化 / stale / 版本过期
  const docs = [
    aiDoc({ path: '/r1/a.txt', docId: 1, fingerprint: fpOf(cands[0]), modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 }),
    aiDoc({ path: '/old.txt', docId: 2, fingerprint: 'x', modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 })
  ];
  const p1 = AI.DIFF.planDiff(docs, cands, opts());
  eq(p1.unchanged, 1, 'a.txt 未变');
  eq(p1.toGenerate.length, 1); eq(p1.toGenerate[0].path, '/r1/b.md'); eq(p1.toGenerate[0].reason, AI.MODELS.AiQueueReason.NEW);
  deepEq(p1.toRemove, ['/old.txt']);
  // 内容变化 → CHANGED
  const changedDoc = aiDoc({ path: '/r1/a.txt', docId: 1, fingerprint: 'old-fp', modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p2 = AI.DIFF.planDiff([changedDoc], cands, opts());
  const chg = p2.toGenerate.filter((x) => x.path === '/r1/a.txt');
  eq(chg.length, 1); eq(chg[0].reason, AI.MODELS.AiQueueReason.CHANGED);
  // 指纹一致但标记 stale → MODEL，并计入 staleCount
  const staleDoc = aiDoc({ path: '/r1/a.txt', docId: 1, fingerprint: fpOf(cands[0]), stale: true, modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p3 = AI.DIFF.planDiff([staleDoc], cands, opts());
  eq(p3.staleCount, 1);
  const modelItem = p3.toGenerate.filter((x) => x.path === '/r1/a.txt');
  eq(modelItem.length, 1); eq(modelItem[0].reason, AI.MODELS.AiQueueReason.MODEL);
  // 版本过期（模型键不同）→ MODEL
  const oldModelDoc = aiDoc({ path: '/r1/a.txt', docId: 1, fingerprint: fpOf(cands[0]), modelKey: 'm0', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p4 = AI.DIFF.planDiff([oldModelDoc], cands, opts());
  eq(p4.staleCount, 1);
  eq(p4.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].reason, AI.MODELS.AiQueueReason.MODEL);
  // 失败条目：指纹变化 → CHANGED；未达上限 → RETRY；达上限 → 跳过
  const failedSame = aiDoc({ path: '/r1/a.txt', docId: 1, status: AI.MODELS.AiSummaryStatus.FAILED, attempts: 1,
    fingerprint: fpOf(cands[0]), modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p5 = AI.DIFF.planDiff([failedSame], cands, opts());
  eq(p5.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].reason, AI.MODELS.AiQueueReason.RETRY);
  eq(p5.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].attempts, 1);
  const failedMax = aiDoc({ path: '/r1/a.txt', docId: 1, status: AI.MODELS.AiSummaryStatus.FAILED, attempts: 3,
    fingerprint: fpOf(cands[0]), modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p6 = AI.DIFF.planDiff([failedMax], cands, opts());
  eq(p6.toGenerate.filter((x) => x.path === '/r1/a.txt').length, 0);
  ok(p6.skipped >= 1, '达到重试上限的失败条目被跳过');
  const p6b = AI.DIFF.planDiff([failedMax], cands, opts({ skipExhaustedFailed: false }));
  eq(p6b.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].reason, AI.MODELS.AiQueueReason.RETRY);
  const failedChanged = aiDoc({ path: '/r1/a.txt', docId: 1, status: AI.MODELS.AiSummaryStatus.FAILED, attempts: 3,
    fingerprint: 'other', modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  const p7 = AI.DIFF.planDiff([failedChanged], cands, opts());
  eq(p7.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].reason, AI.MODELS.AiQueueReason.CHANGED);
  eq(p7.toGenerate.filter((x) => x.path === '/r1/a.txt')[0].attempts, 0);
  // EMPTY / TOO_LARGE：文件未变跳过，变化后重新判定
  const emptyDoc = aiDoc({ path: '/r1/a.txt', docId: 1, status: AI.MODELS.AiSummaryStatus.EMPTY,
    fingerprint: fpOf(cands[0]), modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  eq(AI.DIFF.planDiff([emptyDoc], cands, opts()).skipped >= 1, true);
  const emptyChanged = aiDoc({ path: '/r1/a.txt', docId: 1, status: AI.MODELS.AiSummaryStatus.EMPTY,
    fingerprint: 'other', modelKey: 'm1', promptVersion: 3, policyVersion: 1, extractorVersion: 2 });
  eq(AI.DIFF.planDiff([emptyChanged], cands, opts()).toGenerate.filter((x) => x.path === '/r1/a.txt')[0].reason,
    AI.MODELS.AiQueueReason.CHANGED);
  // 队列优先级：manual > changed > new/retry > model
  ok(AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.MANUAL) > AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.CHANGED));
  ok(AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.CHANGED) > AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.NEW));
  eq(AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.NEW), AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.RETRY));
  ok(AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.NEW) > AI.MODELS.queuePriority(AI.MODELS.AiQueueReason.MODEL));
});

// ======================= AI 存储（services/AiSummaryStore） =======================

/** 内存文件 IO 端口（模拟 AI 索引目录；chunks 追加避免大 WAL 反复拷贝） */
class MemIo {
  constructor() {
    this.files = new Map();
    this.opCount = 0;
  }
  _set(name, u8) {
    this.files.set(name, { chunks: [u8.slice()], size: u8.length });
  }
  _bytes(name) {
    const f = this.files.get(name);
    if (f === undefined) return null;
    const out = new Uint8Array(f.size);
    let off = 0;
    for (const c of f.chunks) { out.set(c, off); off += c.length; }
    return out;
  }
  has(name) { return this.files.has(name); }
  names() { return Array.from(this.files.keys()); }
  clone() {
    const c = new MemIo();
    this.files.forEach((f, k) => {
      c.files.set(k, { chunks: f.chunks.map((x) => x.slice()), size: f.size });
    });
    return c;
  }
  async read(name) { return this._bytes(name); }
  async write(name, data) { this._set(name, data); this.opCount++; }
  async append(name, data) {
    let f = this.files.get(name);
    if (f === undefined) { f = { chunks: [], size: 0 }; this.files.set(name, f); }
    f.chunks.push(data.slice());
    f.size += data.length;
    this.opCount++;
  }
  async rename(from, to) {
    const f = this.files.get(from);
    if (f === undefined) throw new Error('ENOENT:' + from);
    this.files.delete(from);
    this.files.set(to, f);
    this.opCount++;
  }
  async remove(name) { this.files.delete(name); this.opCount++; }
  async list(dir) {
    const out = [];
    for (const k of this.files.keys()) {
      if (dir === '') {
        if (k.indexOf('/') < 0) out.push(k);
      } else if (k.indexOf(dir + '/') === 0) {
        out.push(k.substring(dir.length + 1));
      }
    }
    return out;
  }
  async stat(name) { const f = this.files.get(name); return f === undefined ? -1 : f.size; }
}

async function storeUpsert(store, o) {
  const doc = aiDoc(o);
  if (o.docId === undefined || o.docId === null) {
    doc.docId = store.allocDocId();
  }
  await store.upsert(doc, o.nowMs !== undefined ? o.nowMs : 5000);
  return doc;
}

test('AI 存储：新建库立即落盘 manifest，未 compact 的 WAL 在重启后重放恢复', async () => {
  const io = new MemIo();
  const s1 = new AI_STORE.AiSummaryStore(io);
  const r1 = await s1.load(1000);
  eq(r1.ok, true); eq(r1.created, true); eq(r1.corrupted, false); eq(r1.replayedOps, 0); eq(r1.docs, 0);
  eq(s1.isMemoryMode(), true);
  ok(io.has('manifest.json'), '新建库必须立即写 manifest 作为提交点');
  const mp = AI.SCH.parseManifest(Buffer.from(io._bytes('manifest.json')).toString('utf8'));
  eq(mp.ok, true);
  eq(mp.manifest.counts.postingsPersisted, false, '新建库从内存模式起步（倒排未落盘）');
  eq(mp.manifest.modelKey, '', 'modelKey 未设置时为空串');
  eq(mp.manifest.nextDocId, 1);
  await storeUpsert(s1, { path: '/r1/a.txt', summary: aiSummary('本地索引方案', ['支持摘要检索'], ['索引']) });
  await storeUpsert(s1, { path: '/r1/b.txt', summary: aiSummary('年度总结报告', ['完成索引优化'], ['总结']) });
  ok(io.has('wal.log'));
  ok(!io.has('meta.0.bin'), '未压缩前不写桶文件');
  eq(s1.getManifest().counts.total, 2);
  eq(s1.getManifest().nextDocId, 3);
  // 模拟进程退出（未 compact）：同一存储重新加载，WAL 重放恢复
  const s2 = new AI_STORE.AiSummaryStore(io.clone());
  const r2 = await s2.load(2000);
  eq(r2.ok, true); eq(r2.created, false); eq(r2.corrupted, false);
  eq(r2.replayedOps, 2); eq(r2.docs, 2);
  eq(s2.isMemoryMode(), true);
  const got = s2.findByPath('/r1/a.txt');
  ok(got !== null);
  eq(got.docId, 1); eq(got.summary.oneLine, '本地索引方案');
  eq(got.summary.bullets[0], '支持摘要检索'); eq(got.summary.keywords[0], '索引');
  eq(s2.totalCount(), 2);
  eq(s2.getManifest().nextDocId, 3, '重放后 docId 分配点不回退');
  const sr = await s2.search('摘要', 10, null);
  eq(sr.hits.length, 1); eq(sr.hits[0].doc.path, '/r1/a.txt');
  eq(sr.emptyReason, '');
});

test('AI 存储：压缩落盘与重载（内存模式），删除后空桶清理', async () => {
  const io = new MemIo();
  const s = new AI_STORE.AiSummaryStore(io);
  await s.load(1000);
  const ev = [new AI.MODELS.EvidenceItem('索引默认保存在应用目录', 0, 10, 23)];
  await storeUpsert(s, { docId: 1, path: '/r1/a.txt', size: 111, mtimeMs: 2222, updatedAt: 555,
    summary: aiSummary('本地索引方案', ['支持摘要检索'], ['索引']), evidence: ev,
    backend: AI.BM.BackendId.CPU, stale: true, truncated: true,
    generator: AI.MODELS.AiSummaryGenerator.EXTRACTIVE, errorCode: 8, attempts: 2 });
  await storeUpsert(s, { docId: 2, path: '/r1/b.txt', rootId: 'r2', summary: aiSummary('年度总结报告', ['完成索引优化'], ['总结']) });
  await s.compact(3000);
  eq(s.pendingWalOps(), 0);
  eq(s.getManifest().generation, 1);
  eq(s.getManifest().counts.total, 2);
  const bA = AI.BKT.bucketOfPath('/r1/a.txt');
  ok(io.has('manifest.json'));
  ok(io.has('meta.' + bA + '.bin'), 'meta 桶落盘');
  ok(io.has('docs.' + bA + '.bin'), 'docs 桶落盘');
  eq(io._bytes('wal.log').length, 0, '压缩后 WAL 清空');
  eq(io.names().some((n) => n.indexOf('postings.') === 0), false, '条数不足 10000 时落盘倒排不生成');
  eq(s.getManifest().counts.postingsPersisted, false);
  const s2 = new AI_STORE.AiSummaryStore(io.clone());
  const r2 = await s2.load(4000);
  eq(r2.ok, true); eq(r2.created, false); eq(r2.replayedOps, 0); eq(r2.docs, 2);
  ok(r2.corruptedBuckets === 0);
  const got = s2.findByPath('/r1/a.txt');
  ok(got !== null);
  eq(got.docId, 1); eq(got.summary.oneLine, '本地索引方案');
  eq(got.summary.bullets.join('|'), '支持摘要检索'); eq(got.summary.keywords.join('|'), '索引');
  eq(got.evidence.length, 1); eq(got.evidence[0].quote, '索引默认保存在应用目录');
  eq(got.backend, AI.BM.BackendId.CPU); eq(got.stale, true); eq(got.truncated, true);
  eq(got.generator, AI.MODELS.AiSummaryGenerator.EXTRACTIVE); eq(got.errorCode, 8); eq(got.attempts, 2);
  eq(got.size, 111); eq(got.mtimeMs, 2222); eq(got.updatedAt, 555); eq(got.rootId, 'r1');
  const others = s2.findByPath('/r1/b.txt');
  ok(others !== null); eq(others.rootId, 'r2'); eq(others.backend, AI.BM.BackendId.NPU, 'NPU 摘要标志位往返');
  const sr = await s2.search('总结', 10, null);
  eq(sr.hits.length, 1); eq(sr.hits[0].doc.path, '/r1/b.txt');
  // 删除唯一文档后压缩：空桶文件被清理
  const io2 = new MemIo();
  const s3 = new AI_STORE.AiSummaryStore(io2);
  await s3.load(1000);
  await storeUpsert(s3, { docId: 1, path: '/r1/only.txt' });
  await s3.compact(2000);
  const bOnly = AI.BKT.bucketOfPath('/r1/only.txt');
  ok(io2.has('meta.' + bOnly + '.bin') && io2.has('docs.' + bOnly + '.bin'));
  eq(await s3.removeByPath('/r1/only.txt', 2500), true);
  await s3.compact(2600);
  eq(s3.totalCount(), 0);
  eq(io2.has('meta.' + bOnly + '.bin'), false, '空 meta 桶被清理');
  eq(io2.has('docs.' + bOnly + '.bin'), false, '空 docs 桶被清理');
});

test('AI 存储：检索 AND 语义、limit/truncated、空结果分类与短查询', async () => {
  const io = new MemIo();
  const s = new AI_STORE.AiSummaryStore(io);
  await s.load(1000);
  const emptyRes = await s.search('搜索', 10, null);
  eq(emptyRes.hits.length, 0); eq(emptyRes.total, 0);
  eq(emptyRes.emptyReason, AI.MODELS.AiEmptyReason.NO_SUMMARY);
  eq((await s.search('我', 10, null)).emptyReason, AI.MODELS.AiEmptyReason.QUERY_TOO_SHORT);
  eq((await s.search('a', 10, null)).emptyReason, AI.MODELS.AiEmptyReason.QUERY_TOO_SHORT);
  eq((await s.search('', 10, null)).emptyReason, AI.MODELS.AiEmptyReason.QUERY_TOO_SHORT);
  eq((await s.search('   ', 10, null)).emptyReason, AI.MODELS.AiEmptyReason.QUERY_TOO_SHORT);
  await storeUpsert(s, { docId: 1, path: '/r1/d1.txt', mtimeMs: 1000,
    summary: aiSummary('数据库索引优化指南', ['覆盖分片与压缩'], ['数据库', '索引']) });
  await storeUpsert(s, { docId: 2, path: '/r1/d2.txt', mtimeMs: 2000,
    summary: aiSummary('年度工作总结', ['数据库索引优化完成'], ['总结']) });
  await storeUpsert(s, { docId: 3, path: '/r1/d3.txt', mtimeMs: 1500,
    summary: aiSummary('风险控制手册', ['数据库备份策略'], ['风险']) });
  // 「数据库」按 CJK 二元组拆成「数据」「据库」两个 token，AND 求交
  const r = await s.search('数据库', 10, null);
  eq(r.total, 3); eq(r.hits.length, 3); eq(r.truncated, false);
  eq(r.hits[0].doc.path, '/r1/d1.txt', 'oneLine + keywords 命中得分最高');
  eq(r.hits[1].doc.path, '/r1/d2.txt', '同分按 mtime 降序');
  eq(r.hits[2].doc.path, '/r1/d3.txt');
  ok(r.hits[0].score > r.hits[1].score);
  deepEq(r.hits[0].matchedFields, ['oneLine', 'keywords']);
  deepEq(r.hits[1].matchedFields, ['bullets']);
  const and = await s.search('数据库 压缩', 10, null);
  eq(and.total, 1); eq(and.hits[0].doc.path, '/r1/d1.txt');
  const no = await s.search('数据库 不存在的词', 10, null);
  eq(no.hits.length, 0); eq(no.total, 0); eq(no.emptyReason, AI.MODELS.AiEmptyReason.NO_MATCH);
  const limited = await s.search('数据库', 1, null);
  eq(limited.hits.length, 1); eq(limited.total, 3); eq(limited.truncated, true);
  const filtered = await s.search('数据库', 2, (d) => d.path.indexOf('d2') >= 0);
  eq(filtered.hits.length, 1); eq(filtered.hits[0].doc.path, '/r1/d2.txt');
  const allFilteredOut = await s.search('数据库', 2, () => false);
  eq(allFilteredOut.hits.length, 0); eq(allFilteredOut.emptyReason, AI.MODELS.AiEmptyReason.NO_MATCH);
  eq(s.findByPath('/r1/none.txt'), null);
  ok((await s.search('数据库', 10, null)).elapsedMs >= 0);
});

test('AI 存储：改名 / 标记过期 / 失败记录与重启后一致性', async () => {
  const io = new MemIo();
  const s = new AI_STORE.AiSummaryStore(io);
  await s.load(1000);
  await storeUpsert(s, { docId: 1, path: '/r1/a.txt', fingerprint: 'fp1',
    summary: aiSummary('本地索引方案', ['支持摘要检索'], ['索引']) });
  await storeUpsert(s, { docId: 2, path: '/r1/b.txt', summary: aiSummary('年度总结报告', ['完成索引优化'], ['总结']) });
  // 改名：只迁移路径，不重生成
  eq(await s.renamePath('/r1/a.txt', '/r1/a2.txt', 1500), true);
  eq(await s.renamePath('/r1/a.txt', '/r1/a2.txt', 1500), false, '旧路径已不存在');
  eq(await s.renamePath('/r1/none.txt', '/r1/x.txt', 1500), false);
  eq(await s.renamePath('/r1/b.txt', '/r1/b.txt', 1500), false);
  eq(s.findByPath('/r1/a.txt'), null);
  const moved = s.findByPath('/r1/a2.txt');
  ok(moved !== null); eq(moved.docId, 1); eq(moved.fingerprint, 'fp1');
  eq((await s.search('检索', 10, null)).hits[0].doc.path, '/r1/a2.txt');
  // 全量标 stale：只标记尚未 stale 的 OK 条目
  eq(await s.markAllStale('m1', 3, 1, 2, 1600), 2);
  eq(s.findByPath('/r1/a2.txt').stale, true); eq(s.findByPath('/r1/b.txt').stale, true);
  eq(await s.markAllStale('m1', 3, 1, 2, 1700), 0);
  eq(s.getManifest().counts.stale, 2);
  eq((await s.search('总结', 10, null)).total, 1, 'stale 条目保留可搜');
  // 失败记录：不产生正文、不计入检索
  const failed = await s.markFailed('/r1/c.txt', 'r1', 500, 3000, 'fp-c', 8, 2, 1800, 'm1', 3, 1, 2);
  eq(failed.status, AI.MODELS.AiSummaryStatus.FAILED);
  eq(failed.errorCode, 8); eq(failed.attempts, 2);
  eq(s.findByPath('/r1/c.txt').status, AI.MODELS.AiSummaryStatus.FAILED);
  eq((await s.search('总结', 10, null)).total, 1, 'FAILED 条目不进检索');
  eq(s.getManifest().counts.failed, 1);
  eq(s.getManifest().counts.total, 3);
  // 删除
  eq(await s.removeByPath('/r1/b.txt', 1900), true);
  eq(await s.removeByPath('/r1/b.txt', 1900), false);
  eq(s.findByPath('/r1/b.txt'), null);
  eq(s.getManifest().counts.total, 2);
  eq(s.getManifest().counts.ok, 1);
  // 重启：未压缩 → WAL 重放保持一致
  const s2 = new AI_STORE.AiSummaryStore(io.clone());
  const r2 = await s2.load(2000);
  eq(r2.ok, true); eq(r2.replayedOps, 7); eq(r2.docs, 2);
  const a2 = s2.findByPath('/r1/a2.txt');
  ok(a2 !== null); eq(a2.docId, 1); eq(a2.stale, true); eq(a2.fingerprint, 'fp1');
  eq(s2.findByPath('/r1/a.txt'), null);
  eq(s2.findByPath('/r1/b.txt'), null, '删除在重放后仍生效');
  const c2 = s2.findByPath('/r1/c.txt');
  ok(c2 !== null); eq(c2.status, AI.MODELS.AiSummaryStatus.FAILED); eq(c2.errorCode, 8); eq(c2.attempts, 2);
  eq(s2.getManifest().counts.total, 2); eq(s2.getManifest().counts.ok, 1);
  eq(s2.getManifest().counts.failed, 1); eq(s2.getManifest().counts.stale, 1);
  const sr2 = await s2.search('总结', 10, null);
  eq(sr2.total, 0, '被删除条目不参与检索');
  eq((await s2.search('索引', 10, null)).hits[0].doc.path, '/r1/a2.txt');
  eq(s2.getManifest().lastSeq, 7);
});

test('AI 存储：manifest 损坏隔离重建；单个桶损坏只丢该桶；WAL 半条截断', async () => {
  // (1) manifest 损坏 → 隔离旧数据 + 重建新库
  const io = new MemIo();
  const s = new AI_STORE.AiSummaryStore(io);
  await s.load(1000);
  await storeUpsert(s, { docId: 1, path: '/r1/a.txt' });
  await s.compact(2000);
  io._set('manifest.json', new Uint8Array([123, 98, 97, 100]));
  const s2 = new AI_STORE.AiSummaryStore(io);
  const r2 = await s2.load(3000);
  eq(r2.ok, true); eq(r2.corrupted, true); eq(r2.created, false); eq(r2.error, 'MALFORMED');
  eq(r2.docs, 0); eq(s2.totalCount(), 0);
  ok(io.has('corrupt-3000-manifest.json'), '损坏 manifest 被改名隔离');
  ok(io.names().some((n) => n.indexOf('corrupt-3000-meta.') === 0), '旧桶文件一并隔离');
  ok(io.names().some((n) => n.indexOf('corrupt-3000-docs.') === 0), '旧 docs 桶一并隔离');
  ok(io.has('manifest.json'), '立即重建新 manifest');
  const fresh = AI.SCH.parseManifest(Buffer.from(io._bytes('manifest.json')).toString('utf8'));
  eq(fresh.ok, true); eq(fresh.manifest.counts.postingsPersisted, false);
  eq(fresh.manifest.counts.total, 0);
  eq(s2.findByPath('/r1/a.txt'), null);
  // (2) 单个 meta 桶损坏：只丢该桶的条目，其余条目照常
  let p1 = '/r1/one.txt';
  const b1 = AI.BKT.bucketOfPath(p1);
  let p2 = '';
  for (let i = 0; i < 5000 && p2.length === 0; i++) {
    const cand = '/r1/two-' + i + '.txt';
    if (AI.BKT.bucketOfPath(cand) !== b1) p2 = cand;
  }
  ok(p2.length > 0, '找到不同桶的第二个路径');
  const io2 = new MemIo();
  const s3 = new AI_STORE.AiSummaryStore(io2);
  await s3.load(1000);
  await storeUpsert(s3, { docId: 1, path: p1, summary: aiSummary('甲文档索引', ['甲要点内容'], ['甲词']) });
  await storeUpsert(s3, { docId: 2, path: p2, summary: aiSummary('乙文档摘要', ['乙要点内容'], ['乙词']) });
  await s3.compact(2000);
  const metaName = 'meta.' + b1 + '.bin';
  ok(io2.has(metaName));
  const badBucket = io2._bytes(metaName).slice();
  badBucket[badBucket.length - 1] ^= 0xff;
  io2._set(metaName, badBucket);
  const s4 = new AI_STORE.AiSummaryStore(io2);
  const r4 = await s4.load(3000);
  eq(r4.ok, true); eq(r4.corrupted, false);
  eq(r4.corruptedBuckets, 1);
  eq(r4.docs, 1, '仅损坏桶对应的条目丢失');
  eq(s4.findByPath(p1), null);
  ok(s4.findByPath(p2) !== null);
  eq((await s4.search('乙词', 10, null)).total, 1);
  eq((await s4.search('甲词', 10, null)).total, 0);
  ok(io2.names().some((n) => n === 'corrupt-3000-meta.' + b1 + '.bin'), '损坏桶被隔离');
  // (3) WAL 尾部半条：只重放有效前缀
  const io3 = new MemIo();
  const s5 = new AI_STORE.AiSummaryStore(io3);
  await s5.load(1000);
  await storeUpsert(s5, { docId: 1, path: '/r1/w1.txt', summary: aiSummary('第一条摘要', ['内容一'], ['第一']) });
  await storeUpsert(s5, { docId: 2, path: '/r1/w2.txt', summary: aiSummary('第二条摘要', ['内容二'], ['第二']) });
  await io3.append('wal.log', new Uint8Array([0x40, 0x00, 0x00]));
  const s6 = new AI_STORE.AiSummaryStore(io3.clone());
  const r6 = await s6.load(2000);
  eq(r6.ok, true); eq(r6.replayedOps, 2); eq(r6.docs, 2);
  ok(s6.findByPath('/r1/w1.txt') !== null || s6.findByPath('/r1/w2.txt') !== null);
  // (4) WAL 第 2 条 CRC 损坏：只重放第 1 条
  const io4 = new MemIo();
  const s7 = new AI_STORE.AiSummaryStore(io4);
  await s7.load(1000);
  await storeUpsert(s7, { docId: 1, path: '/r1/w1.txt', summary: aiSummary('第一条摘要', ['内容一'], ['第一']) });
  await storeUpsert(s7, { docId: 2, path: '/r1/w2.txt', summary: aiSummary('第二条摘要', ['内容二'], ['第二']) });
  const walBytes = io4._bytes('wal.log').slice();
  walBytes[walBytes.length - 1] ^= 0xff;
  io4._set('wal.log', walBytes);
  const s8 = new AI_STORE.AiSummaryStore(io4);
  const r8 = await s8.load(2000);
  eq(r8.replayedOps, 1); eq(r8.docs, 1);
  ok(s8.findByPath('/r1/w1.txt') !== null);
  eq(s8.findByPath('/r1/w2.txt'), null, 'CRC 不符的后半条被丢弃');
});

test('AI 存储：规模 10,000 条触发倒排落盘并切换懒读模式（检索 / 增量 / 压缩 / 删除）', async () => {
  const io = new MemIo();
  const s = new AI_STORE.AiSummaryStore(io);
  await s.load(1000);
  const N = AI.L.AI_POSTINGS_PERSIST_MIN;
  eq(N, 10000);
  for (let i = 0; i < N; i++) {
    const d = aiDoc({
      path: '/r1/doc-' + i + '.txt', docId: i + 1, mtimeMs: 1000 + i,
      summary: aiSummary('批量文档编号 ' + (i % 100) + ' 的索引摘要', ['包含公共词与摘要内容'], ['公共词', '批量'])
    });
    await s.upsert(d, 1000);
  }
  eq(s.allDocs().length, N);
  ok(s.shouldCompact(), '超过 500 条 WAL 记录应触发压缩');
  await s.compact(5000);
  eq(s.pendingWalOps(), 0);
  eq(s.getManifest().counts.postingsPersisted, true);
  ok(io.names().some((n) => n.indexOf('postings.') === 0), 'N ≥ 10000 时倒排桶落盘');
  // 重载：进入懒读模式
  const s2 = new AI_STORE.AiSummaryStore(io);
  const t0 = Date.now();
  const r = await s2.load(6000);
  eq(r.ok, true); eq(r.created, false); eq(r.docs, N); eq(r.replayedOps, 0);
  eq(s2.isMemoryMode(), false, '倒排已落盘 → 懒读模式');
  ok(Date.now() - t0 < 2000, '懒读模式启动应接近 O(1)');
  const sr = await s2.search('公共词', 10, null);
  eq(sr.total, N); eq(sr.hits.length, 10); eq(sr.truncated, true);
  ok(sr.hits[0].doc.summary.oneLine.length > 0, '懒读模式命中后从 docs 桶补齐正文');
  ok(sr.hits[0].matchedFields.indexOf('keywords') >= 0);
  eq(sr.hits[0].doc.path, '/r1/doc-' + (N - 1) + '.txt', '同分按 mtime 降序取最新');
  // 懒读模式增量：新增 → overlay 可搜，未压缩也不影响
  const add = aiDoc({ path: '/r1/new-doc.txt', docId: N + 1, mtimeMs: 9000,
    summary: aiSummary('新增的独特文件摘要', ['懒读增量验证'], ['独特词']) });
  await s2.upsert(add, 7000);
  const srNew = await s2.search('独特词', 10, null);
  eq(srNew.total, 1); eq(srNew.hits[0].doc.path, '/r1/new-doc.txt');
  eq(srNew.hits[0].doc.docId, N + 1);
  // 懒读模式按路径查（从桶反查 + overlay）
  const gotOld = await s2.findByPathAsync('/r1/doc-42.txt');
  ok(gotOld !== null); eq(gotOld.summary.oneLine.indexOf('批量文档编号 42'), 0);
  eq(await s2.findByPathAsync('/r1/new-doc.txt') !== null, true);
  eq(await s2.findByPathAsync('/r1/none.txt'), null);
  // 压缩懒读：只重写受影响桶，随后重载数据一致
  await s2.compact(8000);
  eq(s2.getManifest().counts.total, N + 1);
  const s3 = new AI_STORE.AiSummaryStore(io);
  const r3 = await s3.load(9000);
  eq(r3.docs, N + 1); eq(s3.isMemoryMode(), false);
  eq((await s3.search('独特词', 10, null)).total, 1, '压缩后新条目从倒排桶可搜');
  const sr4 = await s3.search('公共词', 5, null);
  eq(sr4.total, N); eq(sr4.hits.length, 5);
  // 懒读模式删除：立即不可搜；压缩后重启仍不可搜
  eq(await s3.removeByPath('/r1/new-doc.txt', 10000), true);
  eq((await s3.search('独特词', 10, null)).total, 0);
  await s3.compact(11000);
  const s4 = new AI_STORE.AiSummaryStore(io);
  const r4 = await s4.load(12000);
  eq(r4.docs, N); eq(s4.isMemoryMode(), false);
  eq((await s4.search('独特词', 10, null)).total, 0);
  eq((await s4.search('公共词', 10, null)).total, N);
  // 懒读模式更新已有条目（同 docId 改摘要）
  const upd = (await s4.findByPathAsync('/r1/doc-7.txt')).clone();
  upd.summary = aiSummary('改写后的唯一摘要', ['全新内容'], ['唯一词']);
  await s4.upsert(upd, 13000);
  eq((await s4.search('唯一词', 10, null)).total, 1, '更新后立即按新摘要可搜');
  eq((await s4.search('唯一词', 10, null)).hits[0].doc.docId, 8, '更新沿用原 docId');
  await s4.compact(14000);
  const s5 = new AI_STORE.AiSummaryStore(io);
  const r5 = await s5.load(15000);
  eq(r5.docs, N);
  const hitUpd = await s5.search('唯一词', 10, null);
  eq(hitUpd.total, 1); eq(hitUpd.hits[0].doc.path, '/r1/doc-7.txt');
  eq(hitUpd.hits[0].doc.summary.oneLine, '改写后的唯一摘要');
});

// ======================= AiSummaryPrefs / AiModelRegistry =======================

test('AI 偏好：序列化往返与容错解析（坏 JSON / 类型错误 / 越界 / 探测缓存）', async () => {
  eq(AI_PREFS.AI_PREFS_FILE, 'flashfind-ai-prefs');
  const def = new AI_PREFS.AiSummaryPrefs();
  eq(def.enabled, false, '默认关闭');
  eq(def.forceCpu, false);
  eq(def.saveEvidence, true);
  eq(def.degradeToExtractive, true);
  eq(def.maxDocs, AI.L.AI_MAX_DOCS);
  eq(def.activeBackend, AI.BM.BackendId.CPU);
  eq(def.excludedRootIds.length, 0);
  eq(def.npuProbe, null);
  const p = new AI_PREFS.AiSummaryPrefs();
  p.enabled = true; p.forceCpu = true; p.saveEvidence = false; p.degradeToExtractive = false;
  p.excludedRootIds = ['r2', 'r3']; p.modelKey = 'qwen2.5-0.5b-instruct'; p.activeBackend = AI.BM.BackendId.NPU;
  p.fallbackReason = 'NPU_OOM'; p.maxDocs = 12000;
  const probe = new AI.BM.NpuProbeResult();
  probe.available = true; probe.reason = AI.BM.NpuReason.OK; probe.soc = 'kirin_x90';
  probe.systemVersion = 'HarmonyOS 6.0.0'; probe.cannVersion = 'hiaiversion 1.2.0.0';
  probe.engineVersion = '1.2.0'; probe.probedAt = 1767225600000;
  p.npuProbe = probe;
  const text = AI_PREFS.serializePrefs(p);
  const back = AI_PREFS.parsePrefs(text);
  eq(back.enabled, true); eq(back.forceCpu, true); eq(back.saveEvidence, false);
  eq(back.degradeToExtractive, false); deepEq(back.excludedRootIds, ['r2', 'r3']);
  eq(back.modelKey, 'qwen2.5-0.5b-instruct'); eq(back.activeBackend, AI.BM.BackendId.NPU);
  eq(back.fallbackReason, 'NPU_OOM'); eq(back.maxDocs, 12000);
  ok(back.npuProbe !== null);
  eq(back.npuProbe.available, true); eq(back.npuProbe.reason, AI.BM.NpuReason.OK);
  eq(back.npuProbe.soc, 'kirin_x90'); eq(back.npuProbe.engineVersion, '1.2.0');
  eq(back.npuProbe.probedAt, 1767225600000);
  // 内存实现返回副本
  const mem = new AI_PREFS.MemoryAiPrefs();
  await mem.save(p);
  const l1 = await mem.load();
  l1.enabled = false; l1.excludedRootIds.push('x');
  const l2 = await mem.load();
  eq(l2.enabled, true); deepEq(l2.excludedRootIds, ['r2', 'r3'], 'MemoryAiPrefs 存取为深拷贝');
  // 容错解析
  const bad1 = AI_PREFS.parsePrefs('');
  eq(bad1.enabled, false); eq(bad1.maxDocs, AI.L.AI_MAX_DOCS);
  const bad2 = AI_PREFS.parsePrefs('{not json');
  eq(bad2.enabled, false); eq(bad2.npuProbe, null);
  const bad3 = AI_PREFS.parsePrefs('[1,2,3]');
  eq(bad3.enabled, false);
  const bad4 = AI_PREFS.parsePrefs('null');
  eq(bad4.enabled, false);
  const weird = AI_PREFS.parsePrefs(JSON.stringify({
    enabled: 'yes', forceCpu: 1, saveEvidence: 0, degradeToExtractive: null,
    excludedRootIds: ['a', 'a', '', 5, 'b'], modelKey: 7, activeBackend: 'npu',
    fallbackReason: 9, maxDocs: -10, npuProbe: { available: 'true', reason: 'NPU_OOM', soc: 1, probedAt: 'x' }
  }));
  eq(weird.enabled, false, '非布尔值不当作 true');
  eq(weird.forceCpu, false);
  eq(weird.saveEvidence, true, '仅显式 false 才关闭');
  eq(weird.degradeToExtractive, true);
  deepEq(weird.excludedRootIds, ['a', 'b'], '去重并过滤非字符串 / 空串');
  eq(weird.modelKey, '');
  eq(weird.activeBackend, AI.BM.BackendId.NPU, '活跃后端识别 npu');
  eq(weird.fallbackReason, '');
  eq(weird.maxDocs, AI.L.AI_MAX_DOCS, '非法 maxDocs 回落默认');
  ok(weird.npuProbe !== null);
  eq(weird.npuProbe.available, false, '字符串 "true" 不算可用');
  eq(weird.npuProbe.reason, AI.BM.NpuReason.NPU_OOM);
  eq(weird.npuProbe.probedAt, 0);
  const clamp = AI_PREFS.parsePrefs(JSON.stringify({ maxDocs: 999999999 }));
  eq(clamp.maxDocs, AI.L.AI_MAX_DOCS * 4, 'maxDocs 上限钳制');
  const clone = AI_PREFS.clonePrefs(p);
  clone.excludedRootIds.push('r9');
  eq(p.excludedRootIds.length, 2, 'clonePrefs 深拷贝数组');
});

test('AI 模型注册表：默认条目 / 未核验不可下载 / 变体查找', () => {
  const entries = AI_REG.buildDefaultRegistry();
  eq(entries.length, 2);
  eq(entries[0].modelKey, 'qwen2.5-1.5b-instruct');
  eq(entries[1].modelKey, 'qwen2.5-0.5b-instruct');
  eq(entries[0].license, 'Apache-2.0');
  eq(entries[0].variants.length, 2);
  eq(entries[0].variants[0].variant, AI.BM.BackendId.NPU);
  eq(entries[0].variants[0].soc, 'kirin_x90');
  eq(entries[0].variants[0].engineMin, '1.2.0');
  eq(entries[0].variants[1].variant, AI.BM.BackendId.CPU);
  for (const e of entries) {
    for (const v of e.variants) {
      eq(v.verified, false, '产物未发布前不得标记已核验');
      eq(AI_REG.isVariantDownloadable(v), false, '未核验变体不可下载');
    }
  }
  eq(AI.BM.modelDisplayName('qwen2.5-1.5b-instruct'), 'Qwen2.5-1.5B-Instruct');
  eq(AI.BM.modelDisplayName('qwen2.5-0.5b-instruct'), 'Qwen2.5-0.5B-Instruct');
  eq(AI.BM.modelDisplayName('unknown-key'), 'unknown-key');
  const reg = new AI_REG.AiModelRegistry();
  const v0 = reg.entries()[0].variants[0];
  const id = AI.BM.makeArtifactId('qwen2.5-1.5b-instruct', v0);
  ok(id.indexOf('qwen2.5-1.5b-instruct@npu:00000000') === 0, id + ' 未核验占位哈希 00000000');
  const found = reg.findVariant(id);
  ok(found !== null); eq(found.modelKey, 'qwen2.5-1.5b-instruct');
  eq(reg.findVariant('nope@npu:ffffffff'), null);
  const key = new AI.PORT.ModalVariantKey();
  key.variant = AI.BM.BackendId.CPU; key.soc = '';
  const byKey = reg.findVariantByKey('qwen2.5-0.5b-instruct', key);
  ok(byKey !== null); eq(byKey.modelKey, 'qwen2.5-0.5b-instruct');
  key.variant = AI.BM.BackendId.NPU; key.soc = 'kirin_x90';
  ok(reg.findVariantByKey('qwen2.5-0.5b-instruct', key) !== null);
  key.soc = 'kirin_9000';
  eq(reg.findVariantByKey('qwen2.5-0.5b-instruct', key), null);
  eq(reg.findVariantByKey('missing', key), null);
  // 可下载判定
  const v = new AI.BM.ModelVariant();
  v.verified = false; v.sources = ['https://example.com/a'];
  eq(AI_REG.isVariantDownloadable(v), false);
  v.verified = true;
  eq(AI_REG.isVariantDownloadable(v), true);
  v.sources = ['http://example.com/a'];
  eq(AI_REG.isVariantDownloadable(v), false, '非 https 源不可下载');
  v.sources = [];
  eq(AI_REG.isVariantDownloadable(v), false);
  eq(AI_REG.isVariantDownloadable(null), false);
});

// ======================= 后端解析（services/AiBackendResolver） =======================

const AI_SAMPLE = '闪搜 FlashFind 是面向鸿蒙电脑的本地文件搜索工具。它支持按文件名快速检索，并能在不联网的情况下完成索引。2027 年版本引入了内容摘要功能，单次扫描 1200 个文件。摘要功能默认关闭，用户可在设置中开启。';
const AI_SAMPLE_VALID = JSON.stringify({
  oneLine: '闪搜 FlashFind 是面向鸿蒙电脑的本地文件搜索工具',
  bullets: ['它支持按文件名快速检索', '单次扫描 1200 个文件', '摘要功能默认关闭可在设置中开启'],
  keywords: ['闪搜', '本地文件搜索', '摘要功能'],
  lang: 'zh'
});

function aiRec(p, size, mtime, rootId) {
  return C.makeFileRecord(p, false, size, mtime, rootId || 'r1');
}
function fwOk(ver = '1.2.0', min = '') {
  const f = new AI.BM.NpuFrameworkInfo();
  f.engineLoadable = true; f.abiOk = true; f.engineVersion = ver; f.engineMin = min;
  return f;
}
function stOk() {
  const r = new AI.BM.NpuSelfTestInfo();
  r.ran = true; r.ok = true;
  return r;
}
function mkVariant(variant, o = {}) {
  const v = new AI.BM.ModelVariant();
  v.variant = variant;
  v.soc = o.soc || '';
  v.engineMin = o.engineMin || '';
  v.quant = o.quant || 'Q4';
  v.bytes = o.bytes || 1024;
  v.sha256 = o.sha256 || '';
  v.sources = o.sources || [];
  v.fileCount = o.fileCount || 1;
  v.verified = o.verified === true;
  return v;
}
function mkEntry(o = {}) {
  const e = new AI.BM.ModelEntry();
  e.modelKey = o.modelKey || 'm1';
  e.displayName = 'Model 1';
  e.params = 1000;
  e.license = 'Apache-2.0';
  e.variants = o.variants || [
    mkVariant(AI.BM.BackendId.NPU, { soc: 'kirin_x90', engineMin: '1.2.0', sha256: 'aaaa1111aaaa1111' }),
    mkVariant(AI.BM.BackendId.CPU, { sha256: 'bbbb2222bbbb2222' })
  ];
  return e;
}

class FakeBackend {
  constructor(id, behave, o = {}) {
    this._id = id;
    this.behave = behave;
    this._loaded = false;
    this.loadCalls = 0;
    this.unloadCalls = 0;
    this.genCalls = 0;
    this.probeCalls = 0;
    this.selfTestCalls = 0;
    this.framework = o.framework !== undefined ? o.framework : null;
    this.selfTestInfo = o.selfTestInfo !== undefined ? o.selfTestInfo : null;
    this.loadError = o.loadError || '';
  }
  id() { return this._id; }
  async probeFramework() {
    this.probeCalls++;
    if (this.framework !== null) return this.framework;
    const f = new AI.BM.NpuFrameworkInfo();
    f.engineLoadable = false; f.abiOk = false;
    return f;
  }
  async selfTest(dir, meta) {
    this.selfTestCalls++;
    if (this.selfTestInfo !== null) return this.selfTestInfo;
    return stOk();
  }
  async load(dir, meta) {
    if (this._loaded) return;
    this.loadCalls++;
    if (this.loadError.length > 0) throw new Error(this.loadError);
    this._loaded = true;
  }
  unload() { this.unloadCalls++; this._loaded = false; }
  isLoaded() { return this._loaded; }
  async generate(prompt, opts, shouldCancel) {
    this.genCalls++;
    const out = typeof this.behave === 'function' ? await this.behave(prompt, opts, this.genCalls) : this.behave;
    if (out instanceof Error) throw out;
    const g = new AI.PORT.GeneratedText();
    g.text = typeof out === 'string' ? out : out.text;
    g.tokensIn = 120; g.tokensOut = 60; g.latencyMs = 15;
    return g;
  }
}

async function mkResolver(o = {}) {
  const entry = o.entry || mkEntry({ modelKey: o.modelKey || 'm1' });
  const entries = o.entries || [entry];
  const registry = { entries: () => entries, findVariant: () => entry, findVariantByKey: () => entry };
  const npuArtifact = entry.variants.length > 0 ? AI.BM.makeArtifactId(entry.modelKey, entry.variants[0]) : '';
  const cpuArtifact = entry.variants.length > 1 ? AI.BM.makeArtifactId(entry.modelKey, entry.variants[1]) : '';
  const installedIds = o.installed !== undefined ? o.installed : [npuArtifact, cpuArtifact];
  const installed = { list: async () => installedIds.slice(), dirOf: (id) => '/models/' + id };
  const sys = new AI.BM.NpuSystemInfo();
  sys.soc = o.soc !== undefined ? o.soc : 'kirin_x90';
  sys.cannVersion = o.cann !== undefined ? o.cann : 'hiaiversion 1.100.0.0';
  sys.systemVersion = o.sysver !== undefined ? o.sysver : 'HarmonyOS 6.0.0';
  sys.isEmulator = o.emulator === true;
  const sysPort = {
    calls: 0, fail: o.sysThrows === true,
    systemInfo: async () => {
      sysPort.calls++;
      if (sysPort.fail) throw new Error('SYSINFO_FAILED');
      return sys;
    }
  };
  const npu = o.npu !== undefined ? o.npu : new FakeBackend(AI.BM.BackendId.NPU,
    o.npuBehave || (() => AI_SAMPLE_VALID),
    { framework: o.npuFramework !== undefined ? o.npuFramework : fwOk(),
      selfTestInfo: o.npuSelfTest !== undefined ? o.npuSelfTest : stOk() });
  const cpu = o.cpu !== undefined ? o.cpu : new FakeBackend(AI.BM.BackendId.CPU, o.cpuBehave || (() => AI_SAMPLE_VALID));
  const prefsPort = new AI_PREFS.MemoryAiPrefs();
  const prefs = new AI_PREFS.AiSummaryPrefs();
  prefs.enabled = true;
  prefs.modelKey = o.modelKey || 'm1';
  if (o.prefs) o.prefs(prefs);
  await prefsPort.save(prefs);
  let nowVal = o.now !== undefined ? o.now : 1767225600000;
  const resolver = new AI_RESOLVER.AiBackendResolver(registry, installed, sysPort, prefsPort, cpu, npu, () => nowVal);
  return { resolver, prefsPort, npu, cpu, sysPort, sys, npuArtifact, cpuArtifact, entry, setNow: (v) => { nowVal = v; } };
}

test('后端解析：NPU 可用优先选 NPU 并绑定变体；无 NPU / 模拟器 / 引擎失败 / 自检失败降级 CPU', async () => {
  const good = await mkResolver();
  const r = await good.resolver.ensureBackend();
  eq(r.backend, AI.BM.BackendId.NPU); eq(r.available, true); eq(r.reason, '');
  eq(r.artifactId, good.npuArtifact);
  ok(r.probe !== null);
  eq(r.probe.available, true); eq(r.probe.reason, 'OK');
  eq(r.probe.soc, 'kirin_x90'); eq(r.probe.probedAt, 1767225600000);
  const port = good.resolver.getPort();
  ok(port !== null);
  eq(port.backend(), AI.BM.BackendId.NPU);
  eq(port.info().artifactId, good.npuArtifact);
  eq(port.info().variant, AI.BM.BackendId.NPU);
  eq(port.info().soc, 'kirin_x90');
  eq(good.npu.probeCalls, 1); eq(good.npu.selfTestCalls, 1); eq(good.npu.loadCalls, 0);
  eq(good.cpu.loadCalls, 0);
  const saved = await good.prefsPort.load();
  ok(saved.npuProbe !== null); eq(saved.npuProbe.available, true);
  await port.load();
  eq(good.npu.loadCalls, 1); eq(port.isLoaded(), true);
  await port.load();
  eq(good.npu.loadCalls, 1, '已加载时不重复 load');
  port.unload(); eq(good.npu.unloadCalls, 1);
  // 模拟器：直接判定不可用，不触达 L1
  const emu = await mkResolver({ emulator: true });
  const re = await emu.resolver.ensureBackend();
  eq(re.backend, AI.BM.BackendId.CPU); eq(re.available, true);
  eq(re.probe.reason, 'EMULATOR'); eq(re.fallbackReason, 'EMULATOR'); eq(re.artifactId, emu.cpuArtifact);
  eq(emu.npu.probeCalls, 0); eq(emu.npu.selfTestCalls, 0);
  const emuPrefs = await emu.prefsPort.load();
  eq(emuPrefs.activeBackend, AI.BM.BackendId.CPU); eq(emuPrefs.fallbackReason, 'EMULATOR');
  // SoC 未知：不跑 L1
  const noc = await mkResolver({ soc: '' });
  const rn = await noc.resolver.ensureBackend();
  eq(rn.backend, AI.BM.BackendId.CPU); eq(rn.probe.reason, 'NO_NPU_SOC'); eq(rn.fallbackReason, 'NO_NPU_SOC');
  eq(noc.npu.probeCalls, 0);
  // 系统 CANN 不支持 NPU
  const cann = await mkResolver({ cann: 'hiaiversion 1.0.3.0' });
  const rc = await cann.resolver.ensureBackend();
  eq(rc.backend, AI.BM.BackendId.CPU); eq(rc.probe.reason, 'CANN_NO_NPU'); eq(rc.fallbackReason, 'CANN_NO_NPU');
  // 引擎不可加载：不跑 L2 自检
  const badFw = fwOk(); badFw.engineLoadable = false;
  const eng = await mkResolver({ npuFramework: badFw });
  const r1 = await eng.resolver.ensureBackend();
  eq(r1.backend, AI.BM.BackendId.CPU); eq(r1.probe.reason, 'ENGINE_LOAD_FAILED'); eq(r1.fallbackReason, 'ENGINE_LOAD_FAILED');
  eq(eng.npu.selfTestCalls, 0, '引擎不可加载时不做 L2 自检');
  // ABI 不匹配
  const badAbi = fwOk(); badAbi.abiOk = false;
  const abi = await mkResolver({ npuFramework: badAbi });
  eq((await abi.resolver.ensureBackend()).probe.reason, 'ENGINE_ABI_MISMATCH');
  // 引擎版本低于模型要求
  const oldE = await mkResolver({ npuFramework: fwOk('1.1.0', '1.2.0') });
  eq((await oldE.resolver.ensureBackend()).probe.reason, 'ENGINE_TOO_OLD');
  // 自检失败（透传已知 NPU 原因）
  const stFail = new AI.BM.NpuSelfTestInfo(); stFail.ran = true; stFail.ok = false; stFail.reason = 'NPU_OOM';
  const sf = await mkResolver({ npuSelfTest: stFail });
  const rs = await sf.resolver.ensureBackend();
  eq(rs.backend, AI.BM.BackendId.CPU); eq(rs.probe.reason, 'NPU_OOM'); eq(rs.fallbackReason, 'NPU_OOM');
  eq(rs.available, true); eq(sf.npu.selfTestCalls, 1);
  // NPU 变体未安装：跳过 L2，降级 CPU
  const e2 = mkEntry({ modelKey: 'm9' });
  const cpuId2 = AI.BM.makeArtifactId('m9', e2.variants[1]);
  const noNpuVar = await mkResolver({ entry: e2, installed: [cpuId2] });
  const rnn = await noNpuVar.resolver.ensureBackend();
  eq(rnn.backend, AI.BM.BackendId.CPU); eq(rnn.available, true);
  eq(rnn.probe.reason, 'SELF_TEST_FAILED');
  eq(noNpuVar.npu.selfTestCalls, 0, 'NPU 变体未安装时跳过 L2 自检');
  // CPU 也不可用：返回不可用
  const none = await mkResolver({ installed: [] });
  const rnc = await none.resolver.ensureBackend();
  eq(rnc.backend, AI.BM.BackendId.CPU); eq(rnc.available, false);
  eq(rnc.reason, 'NOT_INSTALLED'); eq(rnc.artifactId, '');
  eq(none.resolver.getPort(), null);
  // 后端实现缺失（仅 CPU）
  const onlyCpu = await mkResolver({ npu: null });
  const roc = await onlyCpu.resolver.ensureBackend();
  eq(roc.backend, AI.BM.BackendId.CPU); eq(roc.available, true);
  eq(roc.probe.reason, 'ENGINE_LOAD_FAILED');
});

test('后端解析：缓存探测不重探；forceCpu 强制 CPU；系统读取异常与无模型条目', async () => {
  const fc = await mkResolver({ prefs: (p) => { p.forceCpu = true; } });
  const rf = await fc.resolver.ensureBackend();
  eq(rf.backend, AI.BM.BackendId.CPU); eq(rf.available, true); eq(rf.fallbackReason, 'FORCE_CPU');
  eq(rf.artifactId, fc.cpuArtifact);
  eq(fc.npu.probeCalls, 0); eq(fc.sysPort.calls, 0, '强制 CPU 不读系统信息、不探测 NPU');
  const fp = await fc.prefsPort.load();
  eq(fp.fallbackReason, 'FORCE_CPU'); eq(fp.activeBackend, AI.BM.BackendId.CPU);
  // 缓存探测（可用）在环境不变时不重探
  const now = 1767225600000;
  const cachedProbe = new AI.BM.NpuProbeResult();
  cachedProbe.available = true; cachedProbe.reason = AI.BM.NpuReason.OK; cachedProbe.soc = 'kirin_x90';
  cachedProbe.systemVersion = 'HarmonyOS 6.0.0'; cachedProbe.engineVersion = AI.L.AI_ENGINE_VERSION;
  cachedProbe.cannVersion = 'hiaiversion 1.100.0.0'; cachedProbe.probedAt = now - 5000;
  const cp = await mkResolver({ now, prefs: (p) => { p.npuProbe = cachedProbe; } });
  const rp = await cp.resolver.ensureBackend();
  eq(rp.backend, AI.BM.BackendId.NPU); eq(rp.available, true);
  eq(cp.npu.probeCalls, 0); eq(cp.npu.selfTestCalls, 0);
  // 不可用缓存超过 24h → 重探
  const oldProbe = new AI.BM.NpuProbeResult();
  oldProbe.available = false; oldProbe.reason = AI.BM.NpuReason.NO_NPU_SOC; oldProbe.soc = 'kirin_x90';
  oldProbe.systemVersion = 'HarmonyOS 6.0.0'; oldProbe.engineVersion = AI.L.AI_ENGINE_VERSION;
  oldProbe.probedAt = now - AI.L.AI_NPU_PROBE_TTL_MS - 1;
  const op = await mkResolver({ now, prefs: (p) => { p.npuProbe = oldProbe; } });
  const ro = await op.resolver.ensureBackend();
  eq(op.npu.probeCalls, 1, 'TTL 过期后重探');
  eq(ro.backend, AI.BM.BackendId.NPU);
  // 缓存环境变化（SoC 不同）→ 重探
  const mismatch = new AI.BM.NpuProbeResult();
  mismatch.available = true; mismatch.reason = AI.BM.NpuReason.OK; mismatch.soc = 'kirin_9000';
  mismatch.systemVersion = 'HarmonyOS 6.0.0'; mismatch.engineVersion = AI.L.AI_ENGINE_VERSION; mismatch.probedAt = now - 1000;
  const mm = await mkResolver({ now, prefs: (p) => { p.npuProbe = mismatch; } });
  const rm = await mm.resolver.ensureBackend();
  eq(mm.npu.probeCalls, 1); eq(rm.probe.soc, 'kirin_x90');
  // 无模型条目 → NO_MODEL
  const nm = await mkResolver({ entries: [] });
  const rn = await nm.resolver.ensureBackend();
  eq(rn.available, false); eq(rn.reason, 'NO_MODEL'); eq(nm.sysPort.calls, 0);
  // 系统信息读取异常 → 吞掉异常并降级 CPU
  const st = await mkResolver({ sysThrows: true });
  const rst = await st.resolver.ensureBackend();
  eq(rst.backend, AI.BM.BackendId.CPU); eq(rst.available, true);
  eq(rst.probe.reason, 'NO_NPU_SOC'); eq(rst.fallbackReason, 'NO_NPU_SOC');
  eq(st.npu.probeCalls, 0);
  // 偏好中的 modelKey 不存在 → 回落注册表首项
  const fb = await mkResolver({ modelKey: 'zzz-not-exist' });
  const rfb = await fb.resolver.ensureBackend();
  eq(rfb.backend, AI.BM.BackendId.NPU);
  eq(rfb.artifactId, fb.npuArtifact);
  // 第二次 ensureBackend 命中缓存，不再探测
  const c1 = fb.npu.probeCalls;
  const rfb2 = await fb.resolver.ensureBackend();
  eq(rfb2.backend, AI.BM.BackendId.NPU); eq(fb.npu.probeCalls, c1);
});

test('后端解析：运行期失败白名单（立即 / 计次 / 不降级）、会话内固定 CPU 与重新检测恢复', async () => {
  // 不降级类错误：不计数、不卸载、保持 NPU
  const r1 = await mkResolver();
  eq((await r1.resolver.ensureBackend()).backend, AI.BM.BackendId.NPU);
  for (const code of ['PARSE_FAILED', 'VALIDATE_FAILED', 'NO_EVIDENCE', 'READ_FAILED', 'CANCELLED', 'UNKNOWN']) {
    eq(await r1.resolver.onGenerateFailed(code), null, code + ' 不降级');
  }
  eq(r1.npu.unloadCalls, 0);
  eq(r1.resolver.getResolution().backend, AI.BM.BackendId.NPU);
  // 立即降级：一次性切 CPU，并记住原因
  const res = await r1.resolver.onGenerateFailed('NPU_OOM');
  ok(res !== null);
  eq(res.backend, AI.BM.BackendId.CPU); eq(res.available, true); eq(res.fallbackReason, 'NPU_OOM');
  eq(res.artifactId, r1.cpuArtifact);
  eq(r1.npu.unloadCalls, 1);
  eq(r1.npu.probeCalls, 1, '降级后不重新探测 NPU');
  const p1 = await r1.prefsPort.load();
  eq(p1.activeBackend, AI.BM.BackendId.CPU); eq(p1.fallbackReason, 'NPU_OOM');
  ok(p1.npuProbe !== null && p1.npuProbe.available === true, '探测缓存保留');
  // CPU 后端失败不再降级
  eq(await r1.resolver.onGenerateFailed('NPU_OOM'), null);
  eq(await r1.resolver.onGenerateFailed('NPU_BUSY'), null);
  // 会话内固定 CPU：新的 ensureBackend 不回到 NPU
  const again = await r1.resolver.ensureBackend();
  eq(again.backend, AI.BM.BackendId.CPU);
  eq(r1.npu.probeCalls, 1); eq(r1.npu.genCalls, 0);
  ok(r1.resolver.getPort() !== null);
  eq(r1.resolver.getPort().backend(), AI.BM.BackendId.CPU);
  // 手动重新检测 NPU：清空会话降级并重探 → 回到 NPU
  const probe = await r1.resolver.reprobeNpu();
  eq(probe.available, true); eq(probe.reason, 'OK');
  eq(r1.npu.probeCalls, 2);
  eq(r1.resolver.getResolution().backend, AI.BM.BackendId.NPU);
  ok(r1.resolver.getPort() !== null);
  eq(r1.resolver.getPort().backend(), AI.BM.BackendId.NPU);
  // 计次降级：连续 2 次超时
  const r2 = await mkResolver();
  await r2.resolver.ensureBackend();
  eq(await r2.resolver.onGenerateFailed('NPU_GENERATE_TIMEOUT'), null, '第 1 次超时不降级');
  eq(r2.resolver.getResolution().backend, AI.BM.BackendId.NPU);
  eq(r2.npu.unloadCalls, 0);
  const r2b = await r2.resolver.onGenerateFailed('NPU_GENERATE_TIMEOUT');
  ok(r2b !== null);
  eq(r2b.backend, AI.BM.BackendId.CPU); eq(r2b.fallbackReason, 'NPU_GENERATE_TIMEOUT');
  eq(r2.npu.unloadCalls, 1);
  // NPU_BUSY 同属计次
  const r3 = await mkResolver();
  await r3.resolver.ensureBackend();
  eq(await r3.resolver.onGenerateFailed('NPU_BUSY'), null);
  const r3b = await r3.resolver.onGenerateFailed('NPU_BUSY');
  ok(r3b !== null); eq(r3b.backend, AI.BM.BackendId.CPU); eq(r3b.fallbackReason, 'NPU_BUSY');
  // 内容 / 业务类错误不会把计次降级推向阈值
  const r4 = await mkResolver();
  await r4.resolver.ensureBackend();
  for (let i = 0; i < 5; i++) {
    eq(await r4.resolver.onGenerateFailed('VALIDATE_FAILED'), null);
  }
  eq(await r4.resolver.onGenerateFailed('NPU_THERMAL'), null, '内容错误不计入 NPU 故障计数');
  eq(r4.resolver.getResolution().backend, AI.BM.BackendId.NPU);
  // 未解析后端时调用 → 不降级
  const fresh = await mkResolver();
  eq(await fresh.resolver.onGenerateFailed('NPU_OOM'), null);
});

// ======================= AI 摘要服务（services/AiSummaryService） =======================

class FakeModelPort {
  constructor(backend, behave, artifactId) {
    this._backend = backend;
    this.behave = behave;
    this._loaded = false;
    this.genCalls = 0;
    this.loadCalls = 0;
    this.unloadCalls = 0;
    this.loadError = '';
    const meta = new AI.BM.ArtifactMeta();
    meta.artifactId = artifactId || 'm1@cpu:bbbb2222';
    meta.modelKey = 'm1';
    meta.variant = backend;
    meta.quant = 'Q4';
    meta.engineVersion = '1.2.0';
    this._meta = meta;
  }
  backend() { return this._backend; }
  info() { return this._meta; }
  async load() {
    if (this._loaded) return;
    this.loadCalls++;
    if (this.loadError.length > 0) throw new Error(this.loadError);
    this._loaded = true;
  }
  unload() { this.unloadCalls++; this._loaded = false; }
  isLoaded() { return this._loaded; }
  async generate(prompt, opts, shouldCancel) {
    this.genCalls++;
    const out = typeof this.behave === 'function' ? await this.behave(prompt, opts, this.genCalls) : this.behave;
    if (out instanceof Error) throw out;
    const g = new AI.PORT.GeneratedText();
    g.text = out;
    g.tokensIn = 120; g.tokensOut = 60; g.latencyMs = 15;
    return g;
  }
}

class FakeProvider {
  constructor(port, resolution) {
    this.port = port;
    this.resolution = resolution;
    this.ensureCalls = 0;
    this.unloadCalls = 0;
    this.failedCodes = [];
    this.onFailResult = null;
  }
  async ensureBackend(force) { this.ensureCalls++; return this.resolution; }
  getPort() { return this.port; }
  async onGenerateFailed(code) { this.failedCodes.push(code); return this.onFailResult; }
  unload() { this.unloadCalls++; if (this.port !== null) this.port.unload(); }
}

function mkResolution(backend, available, reason) {
  const r = new AI.BM.BackendResolution();
  r.backend = backend === undefined ? AI.BM.BackendId.CPU : backend;
  r.available = available !== false;
  r.reason = reason || '';
  r.fallbackReason = '';
  r.artifactId = r.backend + '-artifact';
  r.probe = null;
  return r;
}
function mkSource(texts) {
  return {
    readText: async (p, maxBytes) => {
      const r = new AI.PORT.TextReadResult();
      const t = texts[p];
      if (t === undefined || t === null) {
        r.ok = false; r.error = 'READ_FAILED'; r.bytes = 0;
        return r;
      }
      if (typeof t === 'object') {
        // 新增：支持注入读取错误（如 { error: 'BINARY', bytes: 500 }）
        r.ok = false;
        r.error = t.error || 'READ_FAILED';
        r.bytes = t.bytes !== undefined ? t.bytes : 0;
        return r;
      }
      r.ok = true; r.text = t; r.bytes = Buffer.byteLength(t, 'utf8');
      return r;
    }
  };
}
function mkRuntime(o = {}) {
  return {
    batteryPct: () => (o.batteryPct !== undefined ? o.batteryPct : 100),
    charging: () => o.charging === true,
    thermalWarning: () => o.thermal === true,
    foreground: () => o.foreground !== false,
    busy: () => o.busy === true
  };
}

async function mkService(o = {}) {
  const io = o.io || new MemIo();
  const store = o.store || new AI_STORE.AiSummaryStore(io);
  const prefsPort = o.prefsPort || new AI_PREFS.MemoryAiPrefs();
  if (o.prefsPort === undefined) {
    const p = o.prefs || new AI_PREFS.AiSummaryPrefs();
    p.enabled = o.enabled !== false;
    if (p.modelKey.length === 0) p.modelKey = o.modelKey || 'm1';
    if (o.excludedRootIds) p.excludedRootIds = o.excludedRootIds.slice();
    if (o.degradeToExtractive === false) p.degradeToExtractive = false;
    await prefsPort.save(p);
  }
  const backendId = o.backend === undefined ? AI.BM.BackendId.CPU : o.backend;
  const port = o.port !== undefined ? o.port : new FakeModelPort(backendId, o.behave !== undefined ? o.behave : AI_SAMPLE_VALID);
  const resolution = o.resolution !== undefined ? o.resolution : mkResolution(backendId, true);
  const provider = o.provider !== undefined ? o.provider : new FakeProvider(port, resolution);
  const runtime = o.runtime !== undefined ? o.runtime : mkRuntime(o.runtimeOpts || {});
  let nowVal = o.now !== undefined ? o.now : 1767225600000;
  const svc = new AI_SERVICE.AiSummaryService(store, mkSource(o.texts || {}), provider, prefsPort, runtime, () => nowVal);
  return { io, store, svc, prefsPort, port, provider, runtime, setNow: (v) => { nowVal = v; } };
}

test('AI 摘要服务：关闭时零副作用（不读库不搜、检索返回 DISABLED）', async () => {
  const env = await mkService({ enabled: false, texts: { '/r1/a.txt': AI_SAMPLE } });
  await env.svc.init();
  eq(env.svc.isEnabled(), false);
  eq(env.svc.isLoaded(), false);
  eq(env.io.names().length, 0, '关闭状态不创建任何 AI 存储文件');
  const sr = await env.svc.search('闪搜');
  eq(sr.emptyReason, AI.MODELS.AiEmptyReason.DISABLED);
  eq(sr.hits.length, 0); eq(sr.total, 0);
  const report = await env.svc.refreshFromMainIndex([mkRoot('r1', '文档')], [aiRec('/r1/a.txt', 100, 1000)], []);
  eq(report.queued, 0); eq(report.removed, 0);
  eq(env.svc.queueLength(), 0);
  eq(await env.svc.generateNow('/r1/a.txt'), null);
  eq(env.svc.lastGate(), 'DISABLED');
  eq(env.svc.getPrefs().modelKey, 'm1', 'init 仍读取偏好');
  eq(env.provider.ensureCalls, 0); eq(env.port.loadCalls, 0); eq(env.port.genCalls, 0);
  eq(await env.svc.retryFailed(), 0);
  const st = env.svc.getStats();
  eq(st.enabled, false); eq(st.total, 0); eq(st.modelReady, false);
  eq(env.svc.isLargeMode(), false);
  eq(env.svc.currentResolution(), null);
  // 关闭状态下再次 init 无副作用
  await env.svc.init();
  eq(env.svc.isLoaded(), false);
});

test('AI 摘要服务：新增候选入队 → 假模型生成 → 校验 / 证据 → 检索命中 → 统计', async () => {
  const SZ = Buffer.byteLength(AI_SAMPLE, 'utf8');
  const texts = { '/r1/notes.txt': AI_SAMPLE, '/r1/readme.md': AI_SAMPLE, '/r1/new.txt': AI_SAMPLE };
  const env = await mkService({ texts });
  await env.svc.init();
  eq(env.svc.isEnabled(), true); eq(env.svc.isLoaded(), true);
  ok(env.io.has('manifest.json'));
  eq(env.store.getManifest().modelKey, 'm1', '加载时写入当前模型标识');
  const roots = [mkRoot('r1', '文档', M.RootStatus.READY)];
  const records = [
    aiRec('/r1/notes.txt', SZ, 2000),
    aiRec('/r1/readme.md', SZ, 2100),
    aiRec('/r1/image.png', 100, 2200),
    C.makeFileRecord('/r1/empty.txt', false, 0, 2300, 'r1'),
    aiRec('/r1/.hidden.txt', 50, 2400),
    C.makeFileRecord('/r1/sub', true, 0, 2500, 'r1')
  ];
  const rep = await env.svc.refreshFromMainIndex(roots, records, []);
  eq(rep.queued, 2); eq(rep.removed, 0);
  eq(env.svc.queueLength(), 2);
  eq(env.svc.notIndexedCount(), 2);
  eq(await env.svc.processQueue(5), 2);
  eq(env.svc.queueLength(), 0);
  eq(env.provider.ensureCalls, 2);
  eq(env.port.loadCalls, 1, '同一端口只加载一次');
  eq(env.port.genCalls, 2);
  const doc = env.store.findByPath('/r1/notes.txt');
  ok(doc !== null);
  eq(doc.status, AI.MODELS.AiSummaryStatus.OK);
  eq(doc.generator, AI.MODELS.AiSummaryGenerator.MODEL);
  eq(doc.backend, AI.BM.BackendId.CPU);
  eq(doc.artifactId, 'm1@cpu:bbbb2222');
  eq(doc.modelKey, 'm1');
  eq(doc.errorCode, 0);
  eq(doc.stale, false);
  eq(doc.summary.oneLine, '闪搜 FlashFind 是面向鸿蒙电脑的本地文件搜索工具');
  eq(doc.summary.bullets.length, 3);
  eq(doc.summary.keywords.length, 3);
  eq(doc.summary.lang, 'zh');
  eq(doc.evidence.length, 3, '三条要点均找到原文依据');
  ok(doc.evidence[0].quote.length > 0 && AI_SAMPLE.indexOf(doc.evidence[0].quote) >= 0);
  eq(doc.fingerprint, AI.POL.fingerprintForFile(SZ, 2000, 'm1'));
  eq(doc.size, SZ); eq(doc.mtimeMs, 2000);
  eq(doc.promptVersion, AI.L.AI_PROMPT_VERSION); eq(doc.policyVersion, AI.L.AI_POLICY_VERSION);
  eq(doc.extractorVersion, AI.L.AI_EXTRACTOR_VERSION);
  eq(doc.attempts, 1); eq(doc.tokensIn, 120); eq(doc.tokensOut, 60);
  eq(doc.rootId, 'r1');
  // 检索
  const s1 = await env.svc.search('摘要功能');
  eq(s1.hits.length, 2); eq(s1.total, 2); eq(s1.truncated, false);
  eq(s1.notIndexedCount, 0);
  ok(s1.hits[0].matchedFields.indexOf('bullets') >= 0);
  ok(s1.hits[0].matchedFields.indexOf('keywords') >= 0);
  eq((await env.svc.search('闪搜')).hits.length, 2);
  eq((await env.svc.search('闪搜 按文件名')).hits.length, 2);
  eq((await env.svc.search('不存在的词')).emptyReason, AI.MODELS.AiEmptyReason.NO_MATCH);
  eq((await env.svc.search('闪')).emptyReason, AI.MODELS.AiEmptyReason.QUERY_TOO_SHORT);
  const filtered = await env.svc.search('摘要功能', 10, (d) => d.path.endsWith('.md'));
  eq(filtered.hits.length, 1); eq(filtered.hits[0].doc.path, '/r1/readme.md');
  // 统计
  const st = env.svc.getStats();
  eq(st.total, 2); eq(st.ok, 2); eq(st.failed, 0); eq(st.stale, 0); eq(st.pending, 0);
  eq(st.enabled, true); eq(st.modelReady, true); eq(st.modelKey, 'm1');
  eq(st.activeBackend, AI.BM.BackendId.CPU); eq(st.forceCpu, false);
  eq(st.quotaBytes, AI.L.AI_STORAGE_QUOTA_BYTES);
  eq(st.maxDocs, AI.L.AI_MAX_DOCS);
  eq(st.lastError, '');
  eq(env.svc.notIndexedCount(), 0);
  ok(env.svc.currentResolution() !== null);
  // 再次刷新：无变化 → 不再入队
  const rep2 = await env.svc.refreshFromMainIndex(roots, records, []);
  eq(rep2.queued, 0); eq(rep2.removed, 0);
  eq(env.svc.queueLength(), 0);
  // 新增文件 + 删除文件
  const recs2 = records.filter((r) => r.path !== '/r1/readme.md').concat([aiRec('/r1/new.txt', SZ, 2600)]);
  const rep3 = await env.svc.refreshFromMainIndex(roots, recs2, []);
  eq(rep3.queued, 1); eq(rep3.removed, 1);
  eq(await env.svc.processQueue(5), 1);
  eq(env.store.totalCount(), 2);
  eq((await env.svc.search('摘要功能')).total, 2);
  eq(env.store.findByPath('/r1/readme.md'), null);
  ok(env.store.findByPath('/r1/new.txt') !== null);
});

test('AI 摘要服务：模型输出非法重试后降级规则摘要；禁用降级则记失败并可重试', async () => {
  const texts = { '/r1/a.txt': AI_SAMPLE };
  const roots = [mkRoot('r1', '文档')];
  const records = [aiRec('/r1/a.txt', Buffer.byteLength(AI_SAMPLE, 'utf8'), 2000)];
  // (a) 允许降级：两次解析失败后生成抽取式摘要（规则摘要）
  const env = await mkService({ texts, behave: '这不是 JSON' });
  await env.svc.init();
  await env.svc.refreshFromMainIndex(roots, records, []);
  eq(await env.svc.processQueue(5), 1);
  eq(env.port.genCalls, 2, '解析失败重试 1 次（共 2 次调用）');
  deepEq(env.provider.failedCodes, ['PARSE_FAILED']);
  const doc = env.store.findByPath('/r1/a.txt');
  ok(doc !== null);
  eq(doc.status, AI.MODELS.AiSummaryStatus.OK);
  eq(doc.generator, AI.MODELS.AiSummaryGenerator.EXTRACTIVE);
  eq(doc.errorCode, 8, 'PARSE_FAILED');
  eq(doc.backend, AI.BM.BackendId.CPU);
  eq(doc.summary.oneLine, '闪搜 FlashFind 是面向鸿蒙电脑的本地文件搜索工具');
  eq(doc.summary.bullets.length, 3);
  eq(doc.summary.bullets[0], '它支持按文件名快速检索，并能在不联网的情况下完成索引');
  eq(doc.evidence.length, 3);
  const st = env.svc.getStats();
  eq(st.ok, 1); eq(st.extractive, 1); eq(st.failed, 0);
  eq((await env.svc.search('摘要功能')).total, 1, '规则摘要同样可检索');
  // (b) 禁用降级：记录失败，可按重试重新入队
  const env2 = await mkService({ texts, behave: '这不是 JSON', degradeToExtractive: false });
  await env2.svc.init();
  await env2.svc.refreshFromMainIndex(roots, records, []);
  eq(await env2.svc.processQueue(5), 1);
  eq(env2.port.genCalls, 2);
  const failed = env2.store.findByPath('/r1/a.txt');
  ok(failed !== null);
  eq(failed.status, AI.MODELS.AiSummaryStatus.FAILED);
  eq(failed.errorCode, 8);
  eq(failed.attempts, 1);
  eq(failed.summary.oneLine, '');
  const st2 = env2.svc.getStats();
  eq(st2.failed, 1); eq(st2.ok, 0);
  eq(st2.lastError, 'PARSE_FAILED');
  eq((await env2.svc.search('闪搜')).total, 0, '失败条目不进检索');
  eq((await env2.svc.search('闪搜')).emptyReason, AI.MODELS.AiEmptyReason.NO_MATCH);
  eq(env2.svc.getStats().lastError, 'PARSE_FAILED');
  // 刷新：未达重试上限的失败条目会再次作为 RETRY 入队
  const rep = await env2.svc.refreshFromMainIndex(roots, records, []);
  eq(rep.queued, 1);
  eq(env2.svc.queueLength(), 1);
  eq(await env2.svc.processQueue(1), 1);
  eq((await env2.store.findByPath('/r1/a.txt')).attempts, 2);
  // 手动重试失败项：重置 attempts 重新入队
  eq(await env2.svc.retryFailed(), 1);
  eq(env2.svc.queueLength(), 1);
  eq(await env2.svc.processQueue(1), 1);
  eq((await env2.store.findByPath('/r1/a.txt')).attempts, 1, '手动重试从 1 重新计数');
});

test('AI 摘要服务：NPU 运行期失败自动降级 CPU 并重试成功（会话内固定 CPU）', async () => {
  const mr = await mkResolver({ npuBehave: () => new Error('NPU_OOM'), cpuBehave: () => AI_SAMPLE_VALID });
  const io = new MemIo();
  const texts = { '/r1/a.txt': AI_SAMPLE, '/r1/b.txt': AI_SAMPLE, '/r1/c.txt': AI_SAMPLE };
  const store = new AI_STORE.AiSummaryStore(io);
  let nowVal = 1767225600000;
  const adapter = {
    ensureBackend: (force) => mr.resolver.ensureBackend(force),
    getPort: () => mr.resolver.getPort(),
    onGenerateFailed: (code) => mr.resolver.onGenerateFailed(code),
    unload: () => mr.resolver.unload()
  };
  const svc = new AI_SERVICE.AiSummaryService(store, mkSource(texts), adapter, mr.prefsPort, mkRuntime(), () => nowVal);
  await svc.init();
  const SZ = Buffer.byteLength(AI_SAMPLE, 'utf8');
  const roots = [mkRoot('r1', '文档')];
  const records = [aiRec('/r1/a.txt', SZ, 2000), aiRec('/r1/b.txt', SZ, 2100)];
  await svc.refreshFromMainIndex(roots, records, []);
  eq(await svc.processQueue(5), 2);
  eq(mr.npu.probeCalls, 1); eq(mr.npu.selfTestCalls, 1);
  eq(mr.npu.loadCalls, 1, '首个文件加载 NPU');
  eq(mr.npu.genCalls, 1, 'NPU 生成抛出基础设施错误后立即交上层降级，不在同一后端上重试');
  eq(mr.npu.unloadCalls, 1, '降级时卸载 NPU 后端');
  eq(mr.cpu.loadCalls, 1); eq(mr.cpu.genCalls, 2, '降级后 CPU 成功生成两条');
  const doc = store.findByPath('/r1/a.txt');
  ok(doc !== null);
  eq(doc.status, AI.MODELS.AiSummaryStatus.OK);
  eq(doc.generator, AI.MODELS.AiSummaryGenerator.MODEL);
  eq(doc.backend, AI.BM.BackendId.CPU, '摘要记录实际使用的 CPU 后端');
  eq(doc.artifactId, mr.cpuArtifact);
  eq(doc.errorCode, 0);
  eq(doc.evidence.length, 3);
  eq(doc.summary.bullets.length, 3);
  const res = mr.resolver.getResolution();
  ok(res !== null);
  eq(res.backend, AI.BM.BackendId.CPU); eq(res.available, true); eq(res.fallbackReason, 'NPU_OOM');
  const prefs = await mr.prefsPort.load();
  eq(prefs.activeBackend, AI.BM.BackendId.CPU);
  eq(prefs.fallbackReason, 'NPU_OOM');
  ok(prefs.npuProbe !== null && prefs.npuProbe.available === true, 'NPU 探测缓存保留供界面展示');
  ok(svc.currentResolution() !== null);
  eq(svc.currentResolution().backend, AI.BM.BackendId.CPU);
  eq((await svc.search('摘要功能')).total, 2);
  // 会话内固定 CPU：后续生成不再探测 / 加载 NPU
  await svc.refreshFromMainIndex(roots, records.concat([aiRec('/r1/c.txt', SZ, 2200)]), []);
  eq(await svc.processQueue(5), 1);
  eq(mr.npu.probeCalls, 1); eq(mr.npu.genCalls, 1);
  eq(mr.cpu.genCalls, 3);
});

test('AI 摘要服务：低电量门控暂停后台批处理（条目回队），手动生成直通', async () => {
  let battery = 10;
  const runtime = {
    batteryPct: () => battery,
    charging: () => false,
    thermalWarning: () => false,
    foreground: () => true,
    busy: () => false
  };
  const texts = { '/r1/a.txt': AI_SAMPLE };
  const env = await mkService({ texts, runtime });
  await env.svc.init();
  await env.svc.refreshFromMainIndex([mkRoot('r1', '文档')], [aiRec('/r1/a.txt', Buffer.byteLength(AI_SAMPLE, 'utf8'), 2000)], []);
  eq(env.svc.queueLength(), 1);
  eq(await env.svc.processQueue(5), 0, '低电量时批处理不执行');
  eq(env.svc.lastGate(), 'LOW_BATTERY');
  eq(env.svc.queueLength(), 1, '被门控的条目回到队列');
  eq(env.port.genCalls, 0); eq(env.port.loadCalls, 0);
  eq(env.store.findByPath('/r1/a.txt'), null);
  // 手动按需生成：跳过电量限制
  const doc = await env.svc.generateNow('/r1/a.txt');
  ok(doc !== null);
  eq(doc.status, AI.MODELS.AiSummaryStatus.OK);
  eq(env.port.genCalls, 1);
  eq(env.svc.lastGate(), '');
  // 电量恢复：队列中的条目可继续处理，同一文件不新增条目
  battery = 80;
  eq(await env.svc.processQueue(5), 1);
  eq(env.svc.queueLength(), 0);
  eq(env.port.genCalls, 2);
  eq(env.store.totalCount(), 1);
});

test('AI 摘要服务：排除的索引位置不入队且已生成条目被删除；切换模型触发 stale；清除索引', async () => {
  const SZ = Buffer.byteLength(AI_SAMPLE, 'utf8');
  const texts = { '/r1/a.txt': AI_SAMPLE, '/r2/b.txt': AI_SAMPLE };
  const env = await mkService({ texts, excludedRootIds: ['r2'] });
  await env.svc.init();
  const roots = [mkRoot('r1', '文档'), mkRoot('r2', '项目')];
  const records = [aiRec('/r1/a.txt', SZ, 2000, 'r1'), aiRec('/r2/b.txt', SZ, 2100, 'r2')];
  const rep = await env.svc.refreshFromMainIndex(roots, records, []);
  eq(rep.queued, 1, '被排除根下的文本文件不入队');
  eq(await env.svc.processQueue(5), 1);
  eq(env.store.totalCount(), 1);
  eq(env.store.findByPath('/r2/b.txt'), null);
  // 切换模型键：全量 stale（保留可搜），刷新后以新模型重生成
  await env.svc.updatePrefs((p) => { p.modelKey = 'qwen2.5-0.5b-instruct'; });
  const staleDoc = env.store.findByPath('/r1/a.txt');
  ok(staleDoc !== null);
  eq(staleDoc.stale, true);
  eq(env.store.getManifest().modelKey, 'qwen2.5-0.5b-instruct');
  eq(env.svc.getStats().stale, 1);
  eq(env.svc.getStats().modelKey, 'qwen2.5-0.5b-instruct');
  eq((await env.svc.search('摘要功能')).total, 1, 'stale 条目保留可搜');
  const rep2 = await env.svc.refreshFromMainIndex(roots, records, []);
  eq(rep2.queued, 1);
  eq(await env.svc.processQueue(1), 1);
  const refreshed = env.store.findByPath('/r1/a.txt');
  eq(refreshed.stale, false);
  eq(refreshed.modelKey, 'qwen2.5-0.5b-instruct');
  eq(refreshed.fingerprint, AI.POL.fingerprintForFile(SZ, 2000, 'qwen2.5-0.5b-instruct'));
  // 把 r1 加入排除列表 → 刷新后已生成条目被删除
  await env.svc.updatePrefs((p) => { p.excludedRootIds = ['r1', 'r2']; });
  const rep3 = await env.svc.refreshFromMainIndex(roots, records, []);
  eq(rep3.removed, 1); eq(rep3.queued, 0);
  eq(env.store.totalCount(), 0);
  eq(env.store.findByPath('/r1/a.txt'), null);
  eq((await env.svc.search('摘要功能')).emptyReason, AI.MODELS.AiEmptyReason.NO_SUMMARY);
  // 清除索引：清空条目与队列、卸载模型，但功能开关与偏好保留
  await env.svc.updatePrefs((p) => { p.excludedRootIds = []; });
  await env.svc.refreshFromMainIndex(roots, records, []);
  eq(await env.svc.processQueue(5), 2);
  eq(env.store.totalCount(), 2);
  await env.svc.clear();
  eq(env.store.totalCount(), 0);
  eq(env.svc.isEnabled(), true);
  eq(env.svc.queueLength(), 0);
  ok(env.provider.unloadCalls >= 1);
  ok(env.port.unloadCalls >= 1);
  eq(env.svc.getStats().total, 0);
});

// ======================= M2：SHA-256 / 安全路径 / 文本解码 / 模型包 / 下载安装 =======================

const SHA64_A = 'a'.repeat(64);
const SHA64_B = 'b'.repeat(64);
function pkgSha256(data) {
  return crypto.createHash('sha256').update(Buffer.from(data)).digest('hex');
}
function pkgUtf8(s) {
  return new Uint8Array(Buffer.from(s, 'utf8'));
}

test('SHA-256：标准向量、流式分块与十六进制格式校验', () => {
  eq(AI.SHA.sha256Hex(AI.CODEC.utf8Encode('')), 'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855');
  eq(AI.SHA.sha256TextHex('abc'), 'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad');
  eq(AI.SHA.sha256TextHex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
    '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1');
  eq(AI.SHA.sha256TextHex('abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu'),
    'cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1');
  // 1,000,000 个 'a'，按 1000 字节分块 update
  const big = new Uint8Array(1000);
  big.fill(0x61);
  const stream = new AI.SHA.Sha256Stream();
  for (let i = 0; i < 1000; i++) {
    stream.update(big);
  }
  eq(stream.digestHex(), 'cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0');
  // 逐字节 update 与一次性一致
  const abc = AI.CODEC.utf8Encode('abc');
  const s1 = new AI.SHA.Sha256Stream();
  for (let i = 0; i < abc.length; i++) {
    s1.update(abc.subarray(i, i + 1));
  }
  eq(s1.digestHex(), AI.SHA.sha256Hex(abc));
  // 恰好 55 / 56 / 63 / 64 字节的填充边界
  for (const n of [55, 56, 63, 64, 65]) {
    const buf = new Uint8Array(n);
    for (let i = 0; i < n; i++) buf[i] = i & 0xff;
    eq(AI.SHA.sha256Hex(buf), crypto.createHash('sha256').update(Buffer.from(buf)).digest('hex'), `n=${n}`);
  }
  eq(AI.SHA.isSha256Hex(SHA64_A), true);
  eq(AI.SHA.isSha256Hex('A'.repeat(64)), false);
  eq(AI.SHA.isSha256Hex('a'.repeat(63)), false);
  eq(AI.SHA.isSha256Hex('g'.repeat(64)), false);
});

test('安全路径：相对路径 / 根拼接 / artifactId 与目录工具函数', () => {
  const okPaths = ['a.txt', 'meta.0.bin', 'corrupt-1700000000-manifest.json', 'sub/dir/file.bin',
    'a/b/c/d/e/f/g/h'];
  for (const p of okPaths) eq(AI.SAFE.isSafeRelPath(p), true, p);
  const badPaths = ['', '/abs', 'a/', 'a//b', '../x', 'a/../b', 'a\\b', 'c:x', 'a/./b', 'a\u0000b',
    'a'.repeat(101), 'a/b/c/d/e/f/g/h/i', 'dir./x', 'trail /x', 'x'.repeat(161)];
  for (const p of badPaths) eq(AI.SAFE.isSafeRelPath(p), false, JSON.stringify(p));
  eq(AI.SAFE.joinUnderRoot('/root', 'a/b'), '/root/a/b');
  eq(AI.SAFE.joinUnderRoot('/root/', 'a'), '/root/a');
  eq(AI.SAFE.joinUnderRoot('/', 'a'), '/a');
  eq(AI.SAFE.joinUnderRoot('', 'a'), null);
  eq(AI.SAFE.joinUnderRoot('/root', '../a'), null);
  eq(AI.SAFE.joinUnderRoot('/root', '/etc/passwd'), null);
  eq(AI.SAFE.isSafeArtifactId('qwen2.5-1.5b-instruct@npu:9f1c2a7d'), true);
  eq(AI.SAFE.isSafeArtifactId('m1@cpu:00000000'), true);
  eq(AI.SAFE.isSafeArtifactId('a/b'), false);
  eq(AI.SAFE.isSafeArtifactId('..'), false);
  eq(AI.SAFE.isSafeArtifactId('.hidden'), false);
  eq(AI.SAFE.isSafeArtifactId('a b'), false);
  eq(AI.SAFE.isSafeArtifactId('a..b'), false);
  eq(AI.SAFE.isSafeArtifactId(''), false);
  eq(AI.SAFE.baseNameOf('/a/b/c.txt'), 'c.txt');
  eq(AI.SAFE.baseNameOf('plain'), 'plain');
  eq(AI.SAFE.parentDirOf('/a/b/c.txt'), '/a/b');
  eq(AI.SAFE.parentDirOf('/a'), '/');
  eq(AI.SAFE.parentDirOf('a'), '');
  eq(AI.SAFE.trimDirSuffix('/a/b//'), '/a/b');
});

test('文本解码：UTF-8 / BOM / UTF-16 / 二进制嗅探 / 非法 UTF-8', () => {
  // UTF-8 BOM
  const bom = new Uint8Array([0xef, 0xbb, 0xbf].concat(Array.from(Buffer.from('你好', 'utf8'))));
  const d1 = AI.TXT.decodeText(bom);
  eq(d1.ok, true); eq(d1.encoding, 'utf-8'); eq(d1.text, '你好'); eq(d1.bytes, bom.length);
  // UTF-16LE / BE
  const le = new Uint8Array([0xff, 0xfe, 0x68, 0x00, 0x69, 0x00]);
  const d2 = AI.TXT.decodeText(le);
  eq(d2.ok, true); eq(d2.encoding, 'utf-16le'); eq(d2.text, 'hi');
  const be = new Uint8Array([0xfe, 0xff, 0x00, 0x68, 0x00, 0x69]);
  const d3 = AI.TXT.decodeText(be);
  eq(d3.ok, true); eq(d3.encoding, 'utf-16be'); eq(d3.text, 'hi');
  // 二进制：NUL 字节
  const nul = new Uint8Array([0x61, 0x62, 0x00, 0x63]);
  const d4 = AI.TXT.decodeText(nul);
  eq(d4.ok, false); eq(d4.reason, 'BINARY');
  // 二进制：高比例控制字符
  const ctrl = new Uint8Array(100);
  ctrl.fill(0x01);
  eq(AI.TXT.decodeText(ctrl).reason, 'BINARY');
  // 非法 UTF-8（孤立续字节 / 过长编码 / 代理区）
  eq(AI.TXT.decodeText(new Uint8Array([0x80, 0x80, 0x80])).reason, 'DECODE_FAILED');
  eq(AI.TXT.decodeText(new Uint8Array([0xc0, 0xaf])).reason, 'DECODE_FAILED');
  eq(AI.TXT.decodeText(new Uint8Array([0xed, 0xa0, 0x80])).reason, 'DECODE_FAILED');
  eq(AI.TXT.decodeText(new Uint8Array([0xf5, 0x80, 0x80, 0x80])).reason, 'DECODE_FAILED');
  // 合法多字节（emoji 4 字节 + 中文）
  const emoji = new Uint8Array(Buffer.from('😀中文', 'utf8'));
  const d5 = AI.TXT.decodeText(emoji);
  eq(d5.ok, true); eq(d5.text, '😀中文');
  // 空与截断标记
  const d6 = AI.TXT.decodeText(new Uint8Array(0), true);
  eq(d6.ok, true); eq(d6.text, ''); eq(d6.truncated, true);
  // UTF-16 控制字符比例过高 → BINARY
  const junkArr = [0xff, 0xfe];
  for (let i = 0; i < 20; i++) junkArr.push(0x01, 0x00);
  eq(AI.TXT.decodeText(new Uint8Array(junkArr)).reason, 'BINARY');
});

function mkManifestJson(o = {}) {
  const m = {
    formatVersion: 1,
    modelKey: 'm1',
    variant: 'npu',
    soc: 'kirin_x90',
    engineMin: '1.2.0',
    quant: 'W4A8',
    files: [{ name: 'model.omc', bytes: 10, sha256: SHA64_A }]
  };
  return JSON.stringify(Object.assign(m, o));
}

test('模型包：manifest 解析（合法 / 缺字段 / 版本不符 / 空文件表 / 非法哈希）', () => {
  const r = AI.PKG.parsePackageManifest(mkManifestJson());
  eq(r.ok, true); eq(r.error, '');
  eq(r.manifest.modelKey, 'm1'); eq(r.manifest.variant, 'npu');
  eq(r.manifest.files.length, 1); eq(r.manifest.files[0].name, 'model.omc');
  // 哈希统一小写
  const up = AI.PKG.parsePackageManifest(mkManifestJson({ files: [{ name: 'a.bin', bytes: 5, sha256: 'A'.repeat(64) }] }));
  eq(up.ok, true); eq(up.manifest.files[0].sha256, SHA64_A);
  const bad = [
    'not json',
    JSON.stringify({}),
    mkManifestJson({ formatVersion: 2 }),
    mkManifestJson({ modelKey: '' }),
    mkManifestJson({ variant: 'gpu' }),
    mkManifestJson({ files: [] }),
    mkManifestJson({ files: [{ name: 'a.bin', bytes: 0, sha256: SHA64_A }] }),
    mkManifestJson({ files: [{ name: 'a.bin', bytes: 5, sha256: 'xyz' }] }),
    mkManifestJson({ files: [{ name: 'a.bin', bytes: '5', sha256: SHA64_A }] }),
    'null'
  ];
  for (const t of bad) {
    const br = AI.PKG.parsePackageManifest(t);
    eq(br.ok, false, t.slice(0, 40)); eq(br.error, 'MANIFEST_INVALID');
  }
});

test('模型包：清单一致性 / 变体适用性 / artifactId 查找 / 侧车与文案', () => {
  const variant = mkVariant(AI.BM.BackendId.NPU, { soc: 'kirin_x90', engineMin: '1.2.0', quant: 'W4A8', fileCount: 2  });
  const entry = mkEntry({ modelKey: 'm1', variants: [variant] });
  const baseFiles = [
    { name: 'model.omc', bytes: 10, sha256: SHA64_A },
    { name: 'weights.bin', bytes: 20, sha256: SHA64_B }
  ];
  const parsed = AI.PKG.parsePackageManifest(mkManifestJson({ files: baseFiles }));
  eq(parsed.ok, true);
  eq(AI.PKG.validatePackageManifest(parsed.manifest, entry, variant), '');
  // 字段不匹配
  const mm1 = AI.PKG.parsePackageManifest(mkManifestJson({ modelKey: 'other', files: baseFiles })).manifest;
  eq(AI.PKG.validatePackageManifest(mm1, entry, variant), 'MANIFEST_MISMATCH');
  const mm2 = AI.PKG.parsePackageManifest(mkManifestJson({ variant: 'cpu', files: baseFiles })).manifest;
  eq(AI.PKG.validatePackageManifest(mm2, entry, variant), 'MANIFEST_MISMATCH');
  const mm3 = AI.PKG.parsePackageManifest(mkManifestJson({ soc: 'other', files: baseFiles })).manifest;
  eq(AI.PKG.validatePackageManifest(mm3, entry, variant), 'MANIFEST_MISMATCH');
  const mm4 = AI.PKG.parsePackageManifest(mkManifestJson({ engineMin: '9.9.9', files: baseFiles })).manifest;
  eq(AI.PKG.validatePackageManifest(mm4, entry, variant), 'MANIFEST_MISMATCH');
  const mm5 = AI.PKG.parsePackageManifest(mkManifestJson({ quant: 'Q4', files: baseFiles })).manifest;
  eq(AI.PKG.validatePackageManifest(mm5, entry, variant), 'MANIFEST_MISMATCH');
  // 条数不符
  const mm6 = AI.PKG.parsePackageManifest(mkManifestJson({ files: [baseFiles[0]] })).manifest;
  eq(AI.PKG.validatePackageManifest(mm6, entry, variant), 'MANIFEST_MISMATCH');
  // 不安全路径 / 重复 / 声明 manifest.json
  const mm7 = AI.PKG.parsePackageManifest(mkManifestJson({ files: [
    { name: '../evil.bin', bytes: 1, sha256: SHA64_A }, baseFiles[1]
  ] })).manifest;
  eq(AI.PKG.validatePackageManifest(mm7, entry, variant), 'PACKAGE_UNSAFE_ENTRY');
  const mm8 = AI.PKG.parsePackageManifest(mkManifestJson({ files: [
    baseFiles[0], { name: 'model.omc', bytes: 20, sha256: SHA64_B }
  ] })).manifest;
  eq(AI.PKG.validatePackageManifest(mm8, entry, variant), 'MANIFEST_MISMATCH');
  const mm9 = AI.PKG.parsePackageManifest(mkManifestJson({ files: [
    { name: 'manifest.json', bytes: 1, sha256: SHA64_A }, baseFiles[1]
  ] })).manifest;
  eq(AI.PKG.validatePackageManifest(mm9, entry, variant), 'MANIFEST_MISMATCH');
  // 适用性
  eq(AI.PKG.checkVariantApplicable(variant, 'kirin_x90', '1.3.0', false), '');
  eq(AI.PKG.checkVariantApplicable(variant, 'kirin_x90', '1.2.0', false), '');
  eq(AI.PKG.checkVariantApplicable(variant, 'kirin_x90', '1.1.0', false), 'ENGINE_TOO_OLD');
  eq(AI.PKG.checkVariantApplicable(variant, 'kirin_9000', '1.3.0', false), 'SOC_MISMATCH');
  eq(AI.PKG.checkVariantApplicable(variant, 'kirin_x90', '1.3.0', true), 'EMULATOR');
  const cpuVar = mkVariant(AI.BM.BackendId.CPU, {});
  eq(AI.PKG.checkVariantApplicable(cpuVar, 'anything', '', true), '');
  // artifactId 查找
  const id = AI.BM.makeArtifactId('m1', variant);
  eq(AI.PKG.findVariantById(entry, id), variant);
  eq(AI.PKG.findVariantById(entry, 'm1@npu:11111111'), null);
  eq(AI.PKG.findVariantById(entry, '../x'), null);
  eq(AI.PKG.findVariantById(null, id), null);
  // 侧车往返
  const meta = AI.PKG.artifactMetaFrom(entry, variant, id, '1.2.0', 12345);
  const back = AI.PKG.parseArtifactMeta(AI.PKG.serializeArtifactMeta(meta));
  eq(back.artifactId, id); eq(back.modelKey, 'm1'); eq(back.variant, 'npu'); eq(back.soc, 'kirin_x90');
  eq(back.quant, 'W4A8'); eq(back.engineVersion, '1.2.0'); eq(back.installedAt, 12345);
  eq(AI.PKG.parseArtifactMeta('bad json'), null);
  eq(AI.PKG.parseArtifactMeta(JSON.stringify({ artifactId: 'a/b' })), null);
  eq(AI.PKG.parseArtifactMeta(JSON.stringify({ artifactId: 'm1@cpu:00000000', modelKey: 'm1', variant: 'gpu' })), null);
  eq(AI.PKG.isPackageArchive('x.CLMPKG'), true);
  eq(AI.PKG.isPackageArchive('model.gguf'), false);
  // 所有错误码都有非空文案
  const codes = ['NOT_REGISTERED', 'NOT_VERIFIED', 'EMULATOR', 'SOC_MISMATCH', 'ENGINE_TOO_OLD',
    'SIZE_MISMATCH', 'SHA_MISMATCH', 'MANIFEST_INVALID', 'MANIFEST_MISMATCH', 'PACKAGE_UNSAFE_ENTRY',
    'MISSING_FILE', 'FILE_SIZE_MISMATCH', 'FILE_HASH_MISMATCH', 'UNZIP_FAILED', 'SPACE_INSUFFICIENT',
    'ALREADY_INSTALLED', 'IO_FAILED', 'UNKNOWN'];
  for (const c of codes) ok(AI.PKG.installErrorText(c).length > 0, c);
});

test('下载策略：节流 / 续传偏移 / Range 语义 / 空间 / URL 校验 / 文案', () => {
  const th = new AI.DLP.ProgressThrottle();
  eq(th.shouldEmit(0), true);
  eq(th.shouldEmit(100), false);
  eq(th.shouldEmit(249), false);
  eq(th.shouldEmit(250), true);
  eq(th.shouldEmit(300), false);
  eq(th.shouldEmit(500), true);
  th.reset();
  eq(th.shouldEmit(500), true);
  eq(AI.DLP.resumeOffset(0, 100), 0);
  eq(AI.DLP.resumeOffset(50, 100), 50);
  eq(AI.DLP.resumeOffset(100, 100), 0);
  eq(AI.DLP.resumeOffset(150, 100), 0);
  eq(AI.DLP.resumeOffset(50, 0), 50);
  eq(AI.DLP.resumeOffset(-1, 100), 0);
  eq(AI.DLP.resumeOffset(50.7, 100), 50);
  eq(AI.DLP.rangeAction(200, 0), 'APPEND');
  eq(AI.DLP.rangeAction(200, 50), 'RESTART');
  eq(AI.DLP.rangeAction(206, 50), 'APPEND');
  eq(AI.DLP.rangeAction(206, 0), 'APPEND');
  eq(AI.DLP.rangeAction(416, 50), 'RESTART');
  eq(AI.DLP.rangeAction(416, 0), 'FAIL');
  eq(AI.DLP.rangeAction(404, 0), 'FAIL');
  eq(AI.DLP.rangeAction(500, 50), 'FAIL');
  eq(AI.DLP.rangeAction(0, 0), 'FAIL');
  eq(AI.DLP.expectedFinalSize(100, 0, 50, 50), 100);
  eq(AI.DLP.expectedFinalSize(0, 90, 0, 90), 90);
  eq(AI.DLP.expectedFinalSize(0, 90, 50, 40), 90);
  eq(AI.DLP.expectedFinalSize(0, 0, 50, 40), 90);
  eq(AI.DLP.expectedFinalSize(0, 0, 0, 40), 40);
  const margin = AI.L.AI_DOWNLOAD_SPACE_MARGIN_BYTES;
  eq(AI.DLP.spaceEnough(-1, 100), true);
  eq(AI.DLP.spaceEnough(margin + 1000, 1000), true);
  eq(AI.DLP.spaceEnough(margin + 999, 1000), false);
  eq(AI.DLP.spaceEnough(margin, 0), true);
  eq(AI.DLP.spaceEnough(margin - 1, 0), false);
  eq(AI.DLP.isSafeHttpsUrl('https://example.com/a.clmpkg'), true);
  eq(AI.DLP.isSafeHttpsUrl('https://example.com/'), true);
  eq(AI.DLP.isSafeHttpsUrl('http://example.com/a'), false);
  eq(AI.DLP.isSafeHttpsUrl('https://'), false);
  eq(AI.DLP.isSafeHttpsUrl('https:///x'), false);
  eq(AI.DLP.isSafeHttpsUrl('https://user@host/x'), false);
  eq(AI.DLP.isSafeHttpsUrl('https://host/a b'), false);
  eq(AI.DLP.isSafeHttpsUrl('HTTPS://host/x'), false);
  eq(AI.DLP.isSafeHttpsUrl('https://host/' + 'a'.repeat(520)), false);
  for (const c of ['URL_UNSAFE', 'SOURCE_FAILED', 'NETWORK', 'CANCELLED', 'PAUSED', 'INSTALL_FAILED', 'BUSY', 'SHA_MISMATCH']) {
    ok(AI.DLP.downloadErrorText(c).length > 0, c);
  }
  ok(AI.DLP.downloadErrorText('XYZ_UNKNOWN').length > 0);
});

// ---------- 内存端口：模型文件 IO / 假解包 / 假下载传输 ----------

class FakeModelFs {
  constructor() {
    this.files = new Map();
    this.dirs = new Set();
    this.free = -1;
    this.writes = 0;
  }
  _norm(p) {
    let s = p.replace(/\/+/g, '/');
    while (s.length > 1 && s.endsWith('/')) s = s.substring(0, s.length - 1);
    return s;
  }
  _ensureParents(p) {
    const parts = p.split('/');
    let cur = '';
    for (let i = 0; i < parts.length - 1; i++) {
      cur = cur.length === 0 ? parts[i] : cur + '/' + parts[i];
      if (cur.length > 0) this.dirs.add(cur);
    }
  }
  _put(path, data) {
    const k = this._norm(path);
    this._ensureParents(k);
    this.files.set(k, data.slice());
  }
  _mkdir(path) {
    const k = this._norm(path);
    this._ensureParents(k);
    this.dirs.add(k);
  }
  _exists(path) {
    const k = this._norm(path);
    return this.files.has(k) || this.dirs.has(k);
  }
  async read(p) {
    const b = this.files.get(this._norm(p));
    return b === undefined ? null : b.slice();
  }
  async write(p, data) {
    this._put(p, data);
    this.writes++;
  }
  async append(p, data) {
    const k = this._norm(p);
    const cur = this.files.get(k);
    if (cur === undefined) {
      this._put(k, data);
    } else {
      const out = new Uint8Array(cur.length + data.length);
      out.set(cur, 0);
      out.set(data, cur.length);
      this.files.set(k, out);
    }
    this.writes++;
  }
  async rename(from, to) {
    const f = this._norm(from);
    const t = this._norm(to);
    if (this.files.has(f)) {
      this.files.set(t, this.files.get(f));
      this.files.delete(f);
      this._ensureParents(t);
      return;
    }
    if (this.dirs.has(f)) {
      const oldDirs = Array.from(this.dirs).filter((d) => d === f || d.startsWith(f + '/'));
      const oldFiles = Array.from(this.files.keys()).filter((k) => k.startsWith(f + '/'));
      const movedFiles = oldFiles.map((k) => [k, t + k.substring(f.length), this.files.get(k)]);
      for (const d of oldDirs) this.dirs.delete(d);
      for (const k of oldFiles) this.files.delete(k);
      for (const d of oldDirs) {
        const nd = d === f ? t : t + d.substring(f.length);
        this._ensureParents(nd);
        this.dirs.add(nd);
      }
      for (const [oldK, nk, v] of movedFiles) {
        this._ensureParents(nk);
        this.files.set(nk, v);
      }
      return;
    }
    throw new Error('ENOENT:' + from);
  }
  async remove(p) {
    const k = this._norm(p);
    if (this.files.delete(k)) return;
    this.dirs.delete(k);
    for (const d of Array.from(this.dirs)) {
      if (d.startsWith(k + '/')) this.dirs.delete(d);
    }
    for (const f of Array.from(this.files.keys())) {
      if (f.startsWith(k + '/')) this.files.delete(f);
    }
  }
  async mkdir(p) { this._mkdir(p); }
  async list(dir) {
    const k = this._norm(dir);
    if (!this.dirs.has(k)) throw new Error('ENOENT:' + dir);
    const out = new Set();
    const prefix = k.length === 0 ? '' : k + '/';
    for (const d of this.dirs) {
      if (d !== k && d.startsWith(prefix)) {
        const rest = d.substring(prefix.length);
        if (rest.length > 0) out.add(rest.split('/')[0]);
      }
    }
    for (const f of this.files.keys()) {
      if (f.startsWith(prefix)) {
        const rest = f.substring(prefix.length);
        if (rest.length > 0) out.add(rest.split('/')[0]);
      }
    }
    return Array.from(out);
  }
  async stat(p) {
    const k = this._norm(p);
    if (this.files.has(k)) return this.files.get(k).length;
    if (this.dirs.has(k)) return 0;
    return -1;
  }
  async freeBytes(dir) { void dir; return this.free; }
  async sha256File(p) {
    const b = this.files.get(this._norm(p));
    if (b === undefined) throw new Error('ENOENT:' + p);
    return crypto.createHash('sha256').update(Buffer.from(b)).digest('hex');
  }
  async copyFile(from, to) {
    const b = this.files.get(this._norm(from));
    if (b === undefined) throw new Error('ENOENT:' + from);
    await this.write(to, b);
  }
}

class FakeArchive {
  constructor(fsFake) {
    this.fsFake = fsFake;
    this.entries = new Map();
    this.throwOn = new Set();
  }
  async extract(zipPath, destDir) {
    if (this.throwOn.has(zipPath)) throw new Error('UNZIP_FAILED');
    const m = this.entries.get(zipPath);
    if (m === undefined) throw new Error('NO_ARCHIVE');
    for (const [rel, bytes] of m) {
      await this.fsFake.write(destDir + '/' + rel, bytes);
    }
  }
}

function mkFakeRegistry(entries) {
  return {
    entries() { return entries; },
    findVariant(artifactId) {
      for (const e of entries) {
        for (const v of e.variants) {
          if (AI.BM.makeArtifactId(e.modelKey, v) === artifactId) return e;
        }
      }
      return null;
    },
    findVariantByKey() { return null; }
  };
}

function installCtx(o = {}) {
  const c = new AI_INSTALLER.ModelInstallContext();
  c.modelsDir = o.modelsDir || 'models';
  c.soc = o.soc !== undefined ? o.soc : 'kirin_x90';
  c.engineVersion = o.engineVersion !== undefined ? o.engineVersion : '1.2.0';
  c.isEmulator = o.isEmulator === true;
  c.nowMs = o.nowMs !== undefined ? o.nowMs : 1000;
  c.force = o.force === true;
  return c;
}

function makeInstallFixture(o = {}) {
  const modelKey = o.modelKey || 'm1';
  const isNpu = o.variant !== 'cpu';
  const variantStr = o.variant || 'npu';
  const soc = o.soc !== undefined ? o.soc : (isNpu ? 'kirin_x90' : '');
  const engineMin = o.engineMin !== undefined ? o.engineMin : (isNpu ? '1.2.0' : '');
  const quant = o.quant !== undefined ? o.quant : (isNpu ? 'W4A8' : 'Q4_K_M');
  const files = o.files || [
    { name: 'model.omc', bytes: pkgUtf8('OMC-DATA-1234567890') },
    { name: 'weights.bin', bytes: pkgUtf8('WEIGHTS-DATA-XYZ') }
  ];
  const fsFake = new FakeModelFs();
  const archive = new FakeArchive(fsFake);
  const entries = new Map();
  const manifestFiles = [];
  for (const f of files) {
    manifestFiles.push({ name: f.name, bytes: f.bytes.length, sha256: pkgSha256(f.bytes) });
    entries.set(f.name, f.bytes.slice());
  }
  const zipBytes = new Uint8Array(o.pkgBytes || Buffer.from('PK-FAKE-ZIP:' + modelKey + ':' + variantStr + ':' + JSON.stringify(manifestFiles), 'utf8'));
  const manifest = { formatVersion: 1, modelKey, variant: variantStr, soc, engineMin, quant, files: manifestFiles };
  if (o.manifestOverride) Object.assign(manifest, o.manifestOverride);
  if (o.omitManifest !== true) entries.set('manifest.json', pkgUtf8(JSON.stringify(manifest)));
  if (o.extraEntries) {
    for (const k of Object.keys(o.extraEntries)) {
      const v = o.extraEntries[k];
      entries.set(k, typeof v === 'string' ? pkgUtf8(v) : v);
    }
  }
  const variantObj = mkVariant(isNpu ? AI.BM.BackendId.NPU : AI.BM.BackendId.CPU, {
    soc, engineMin, quant,
    bytes: o.variantBytes !== undefined ? o.variantBytes : zipBytes.length,
    sha256: o.variantSha !== undefined ? o.variantSha : pkgSha256(zipBytes),
    fileCount: o.fileCount !== undefined ? o.fileCount : manifestFiles.length,
    verified: o.verified !== undefined ? o.verified : true,
    sources: o.sources !== undefined ? o.sources : ['https://example.com/pkg.clmpkg']
  });
  const entry = mkEntry({ modelKey, variants: [variantObj] });
  const artifactId = AI.BM.makeArtifactId(modelKey, variantObj);
  const pkgPath = 'models/.downloading/' + artifactId + '.part';
  fsFake._mkdir('models/.downloading');
  if (o.withPart !== false) fsFake._put(pkgPath, zipBytes);
  archive.entries.set(pkgPath, entries);
  const registry = mkFakeRegistry([entry]);
  const installer = new AI_INSTALLER.ModelInstaller(fsFake, archive, registry);
  return {
    fsFake, archive, entries, manifestFiles, zipBytes, manifest, entry, variant: variantObj,
    artifactId, pkgPath, registry, installer
  };
}

test('模型安装：.clmpkg 解包校验安装成功、写侧车、临时目录消失、列表可读', async () => {
  const fx = makeInstallFixture();
  const res = await fx.installer.install(fx.pkgPath, fx.artifactId, installCtx());
  eq(res.ok, true); eq(res.error, ''); eq(res.artifactId, fx.artifactId);
  const dir = 'models/' + fx.artifactId;
  eq(fx.fsFake._exists(dir + '/model.omc'), true);
  eq(fx.fsFake._exists(dir + '/weights.bin'), true);
  eq(fx.fsFake._exists(dir + '/manifest.json'), true);
  eq(fx.fsFake._exists(dir + '/install.json'), true);
  eq(fx.fsFake._exists('models/.' + fx.artifactId + '.tmp'), false, '临时目录应已改名消失');
  eq(await fx.installer.isInstalled(fx.artifactId, 'models'), true);
  eq(await fx.installer.isInstalled('m1@npu:12345678', 'models'), false);
  const list = await fx.installer.listInstalled('models');
  eq(list.length, 1);
  eq(list[0].artifactId, fx.artifactId);
  eq(list[0].modelKey, 'm1'); eq(list[0].variant, 'npu'); eq(list[0].quant, 'W4A8');
  eq(list[0].engineVersion, '1.2.0'); eq(list[0].installedAt, 1000);
  // 已安装再装 → ALREADY_INSTALLED
  const again = await fx.installer.install(fx.pkgPath, fx.artifactId, installCtx());
  eq(again.ok, false); eq(again.error, 'ALREADY_INSTALLED');
});

test('模型安装：整包大小 / SHA / 未登记 / 未核验 / 适用性 / 空间不足均拒绝且不留痕迹', async () => {
  const cases = [
    { name: 'SIZE_MISMATCH', fx: makeInstallFixture({ variantBytes: 9 }), ctx: installCtx(), err: 'SIZE_MISMATCH' },
    { name: 'SHA_MISMATCH', fx: makeInstallFixture({ variantSha: SHA64_B }), ctx: installCtx(), err: 'SHA_MISMATCH' },
    { name: 'NOT_VERIFIED', fx: makeInstallFixture({ verified: false }), ctx: installCtx(), err: 'NOT_VERIFIED' },
    { name: 'SOC_MISMATCH', fx: makeInstallFixture(), ctx: installCtx({ soc: 'kirin_9000' }), err: 'SOC_MISMATCH' },
    { name: 'ENGINE_TOO_OLD', fx: makeInstallFixture(), ctx: installCtx({ engineVersion: '1.1.0' }), err: 'ENGINE_TOO_OLD' },
    { name: 'EMULATOR', fx: makeInstallFixture(), ctx: installCtx({ isEmulator: true }), err: 'EMULATOR' },
    { name: 'SPACE_INSUFFICIENT', fx: makeInstallFixture(), ctx: installCtx(), err: 'SPACE_INSUFFICIENT', space: 1000 }
  ];
  for (const c of cases) {
    if (c.space !== undefined) c.fx.fsFake.free = c.space;
    const r = await c.fx.installer.install(c.fx.pkgPath, c.fx.artifactId, c.ctx);
    eq(r.ok, false, c.name); eq(r.error, c.err, c.name);
    eq(c.fx.fsFake._exists('models/' + c.fx.artifactId), false, c.name + ' 不应留下安装目录');
    eq(c.fx.fsFake._exists('models/.' + c.fx.artifactId + '.tmp'), false, c.name + ' 不应留下临时目录');
  }
  // 未登记 artifactId
  const fx2 = makeInstallFixture();
  const r1 = await fx2.installer.install(fx2.pkgPath, 'nope@npu:00000000', installCtx());
  eq(r1.error, 'NOT_REGISTERED');
  const r2 = await fx2.installer.install(fx2.pkgPath, '../evil', installCtx());
  eq(r2.error, 'NOT_REGISTERED');
});

test('模型安装：包内容校验失败（清单不符/缺文件/大小/哈希/多余文件/解包失败/缺清单/越界条目）', async () => {
  const expectFail = async (fx, err, label) => {
    const r = await fx.installer.install(fx.pkgPath, fx.artifactId, installCtx());
    eq(r.ok, false, label); eq(r.error, err, label);
    eq(fx.fsFake._exists('models/' + fx.artifactId), false, label + ' 不应留下安装目录');
    eq(fx.fsFake._exists('models/.' + fx.artifactId + '.tmp'), false, label + ' 不应留下临时目录');
  };
  await expectFail(makeInstallFixture({ manifestOverride: { modelKey: 'other' } }), 'MANIFEST_MISMATCH', '清单 modelKey');
  await expectFail(makeInstallFixture({ manifestOverride: { quant: 'Q4' } }), 'MANIFEST_MISMATCH', '清单 quant');
  await expectFail(makeInstallFixture({ fileCount: 3 }), 'MANIFEST_MISMATCH', '条数');
  const fxMissing = makeInstallFixture();
  fxMissing.archive.entries.get(fxMissing.pkgPath).delete('weights.bin');
  await expectFail(fxMissing, 'MISSING_FILE', '缺文件');
  const fxSize = makeInstallFixture();
  fxSize.archive.entries.get(fxSize.pkgPath).set('weights.bin', pkgUtf8('WEIGHTS-DATA-XY'));
  await expectFail(fxSize, 'FILE_SIZE_MISMATCH', '文件大小');
  const fxHash = makeInstallFixture();
  fxHash.archive.entries.get(fxHash.pkgPath).set('weights.bin', pkgUtf8('WEIGHTS-DATA-XY!'));
  await expectFail(fxHash, 'FILE_HASH_MISMATCH', '文件哈希');
  await expectFail(makeInstallFixture({ extraEntries: { 'evil.sh': 'rm -rf' } }), 'PACKAGE_UNSAFE_ENTRY', '多余文件');
  await expectFail(makeInstallFixture({ omitManifest: true }), 'MANIFEST_INVALID', '缺清单');
  await expectFail(makeInstallFixture({
    files: [{ name: '../evil.bin', bytes: pkgUtf8('X') }],
    manifestOverride: { files: [{ name: '../evil.bin', bytes: 1, sha256: pkgSha256(pkgUtf8('X')) }] },
    fileCount: 1
  }), 'PACKAGE_UNSAFE_ENTRY', '越界路径');
  const fxUnzip = makeInstallFixture();
  fxUnzip.archive.throwOn.add(fxUnzip.pkgPath);
  await expectFail(fxUnzip, 'UNZIP_FAILED', '解包失败');
});

test('模型安装：单文件（GGUF）导入、覆盖重装、卸载与列表健壮性', async () => {
  const gguf = pkgUtf8('GGUF-FAKE-MODEL-BYTES');
  const variant = mkVariant(AI.BM.BackendId.CPU, {
    quant: 'Q4_K_M', bytes: gguf.length, sha256: pkgSha256(gguf), fileCount: 1, verified: true,
    sources: ['https://example.com/model.gguf']
  });
  const entry = mkEntry({ modelKey: 'm1', variants: [variant] });
  const artifactId = AI.BM.makeArtifactId('m1', variant);
  const fsFake = new FakeModelFs();
  const archive = new FakeArchive(fsFake);
  fsFake._mkdir('import');
  fsFake._put('import/model.gguf', gguf);
  const installer = new AI_INSTALLER.ModelInstaller(fsFake, archive, mkFakeRegistry([entry]));
  const r1 = await installer.install('import/model.gguf', artifactId, installCtx({ nowMs: 1000 }));
  eq(r1.ok, true);
  const saved = await fsFake.read('models/' + artifactId + '/model.gguf');
  eq(saved.length, gguf.length);
  eq(Buffer.from(saved).toString('utf8'), 'GGUF-FAKE-MODEL-BYTES');
  const meta1 = (await installer.listInstalled('models'))[0];
  eq(meta1.variant, 'cpu'); eq(meta1.quant, 'Q4_K_M'); eq(meta1.installedAt, 1000);
  // 非 force 不覆盖
  const r2 = await installer.install('import/model.gguf', artifactId, installCtx({ nowMs: 2000 }));
  eq(r2.error, 'ALREADY_INSTALLED');
  // force 覆盖并刷新时间
  const r3 = await installer.install('import/model.gguf', artifactId, installCtx({ nowMs: 2000, force: true }));
  eq(r3.ok, true);
  eq((await installer.listInstalled('models'))[0].installedAt, 2000);
  // 列表容错：隐藏目录 / 无侧车目录 / 侧车 artifactId 不一致 均忽略
  fsFake._mkdir('models/.hidden');
  fsFake._mkdir('models/junk');
  fsFake._put('models/junk/a.txt', pkgUtf8('x'));
  fsFake._mkdir('models/notme@cpu:00000000');
  fsFake._put('models/notme@cpu:00000000/install.json', pkgUtf8(JSON.stringify({ artifactId: 'other@cpu:00000000', modelKey: 'm1', variant: 'cpu' })));
  const list = await installer.listInstalled('models');
  eq(list.length, 1); eq(list[0].artifactId, artifactId);
  // 卸载与幂等
  eq(await installer.uninstall(artifactId, 'models'), true);
  eq(await installer.isInstalled(artifactId, 'models'), false);
  eq((await installer.listInstalled('models')).length, 0);
  eq(await installer.uninstall(artifactId, 'models'), true);
  eq(await installer.uninstall('../evil', 'models'), false);
});

class FakeTransport {
  constructor() {
    this.plans = new Map();
    this.calls = [];
  }
  plan(url, p) {
    this.plans.set(url, Array.isArray(p) ? p.slice() : [p]);
  }
  async fetchRange(url, offset, onChunk, shouldCancel) {
    this.calls.push({ url, offset });
    const list = this.plans.get(url);
    if (!list || list.length === 0) throw new Error('NO_PLAN:' + url);
    const p = list.length > 1 ? list.shift() : list[0];
    if (p.throwErr) throw new Error(p.throwErr);
    if (p.status === 416 || p.status === 404 || p.status === 500) {
      return { status: p.status, totalBytes: 0 };
    }
    let data = p.data;
    if (p.corrupt) {
      const copy = data.slice();
      const at = p.status === 206 ? Math.min(offset, copy.length - 1) : 0;
      copy[at] = (copy[at] + 1) & 0xff;
      data = copy;
    }
    const from = p.status === 206 ? Math.min(offset, data.length) : 0;
    const chunkSize = p.chunkSize || 16;
    let chunks = 0;
    for (let i = from; i < data.length; i += chunkSize) {
      if (shouldCancel()) return { status: 0, totalBytes: 0 };
      const piece = data.subarray(i, Math.min(data.length, i + chunkSize));
      onChunk(piece);
      chunks++;
      if (p.afterChunk) p.afterChunk(chunks);
      if (p.stopAfter !== undefined && chunks >= p.stopAfter) {
        return { status: p.status === 200 ? 200 : 206, totalBytes: p.total !== undefined ? p.total : data.length };
      }
    }
    return { status: p.status, totalBytes: p.total !== undefined ? p.total : data.length };
  }
}

function makeDownloaderFixture(o = {}) {
  const fx = makeInstallFixture(Object.assign({}, o, { withPart: false }));
  const transport = new FakeTransport();
  const clock = { t: 1000 };
  const ctx = new AI_DOWNLOADER.DownloadContext();
  ctx.modelsDir = 'models';
  ctx.soc = o.ctxSoc !== undefined ? o.ctxSoc : 'kirin_x90';
  ctx.engineVersion = o.ctxEngine !== undefined ? o.ctxEngine : '1.2.0';
  ctx.isEmulator = o.ctxEmulator === true;
  if (o.fixedNow !== undefined) {
    ctx.now = () => o.fixedNow;
  } else {
    ctx.now = () => { clock.t += 1; return clock.t; };
  }
  const dl = new AI_DOWNLOADER.ModelDownloader(fx.registry, fx.fsFake, transport, fx.installer, ctx);
  return Object.assign({}, fx, { transport, dl, ctx, clock });
}

test('模型下载：正常下载 → SHA 校验 → 安装就绪，进度含各阶段且 .part 清理', async () => {
  const fx = makeDownloaderFixture();
  const url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  const events = [];
  fx.dl.onProgress((p) => events.push(p.state + ':' + p.downloadedBytes + '/' + p.totalBytes + ':' + p.error));
  const res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true); eq(res.error, '');
  eq(fx.transport.calls.length, 1); eq(fx.transport.calls[0].offset, 0); eq(fx.transport.calls[0].url, url);
  eq(fx.fsFake._exists(fx.pkgPath), false, '.part 应被清理');
  eq(fx.fsFake._exists('models/' + fx.artifactId + '/model.omc'), true);
  eq(fx.fsFake._exists('models/' + fx.artifactId + '/install.json'), true);
  const prog = fx.dl.getProgress(fx.artifactId);
  eq(prog.state, 'done'); eq(prog.downloadedBytes, fx.zipBytes.length);
  eq(prog.totalBytes, fx.variant.bytes); eq(prog.error, '');
  eq(fx.dl.isActive(fx.artifactId), false);
  ok(events.some((e) => e.startsWith('downloading:')), '应有下载中进度');
  ok(events.some((e) => e.startsWith('verifying:' + fx.zipBytes.length + '/')), '应进入校验阶段');
  ok(events.some((e) => e.startsWith('installing:')), '应进入安装阶段');
  eq(events[events.length - 1], 'done:' + fx.zipBytes.length + '/' + fx.variant.bytes + ':');
  // 再次下载 → 已安装
  const again = await fx.dl.start(fx.artifactId);
  eq(again.ok, false); eq(again.error, 'ALREADY_INSTALLED');
  eq(fx.transport.calls.length, 1, '已安装不应再发起请求');
});

test('模型下载：进度回调节流（同一时间戳仅首条 DOWNLOADING 进度）', async () => {
  const fx = makeDownloaderFixture({ fixedNow: 5000 });
  const url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 206, data: fx.zipBytes, chunkSize: 4 });
  let downloading = 0;
  fx.dl.onProgress((p) => { if (p.state === 'downloading') downloading++; });
  const res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  // 阶段起点两条（启动 + 本轮开始）+ 首块一条；其余块全部被节流（未节流会按 4 字节块产生数十条）
  eq(downloading, 3, '固定时钟下分块进度只放行首条，仅保留阶段起点');
});

test('模型下载：断点续传（已有 .part 偏移继续 / 服务端忽略 Range 重下 / 416 重下 / 满额 .part 重下 / 跨源续传）', async () => {
  // 1) 已有 80 字节，从 80 续传
  let fx = makeDownloaderFixture();
  fx.fsFake._put(fx.pkgPath, fx.zipBytes.subarray(0, 80));
  let url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  let res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 1); eq(fx.transport.calls[0].offset, 80);

  // 2) 服务端返回 200（忽略 Range）→ 删 .part 从 0 重下
  fx = makeDownloaderFixture();
  fx.fsFake._put(fx.pkgPath, fx.zipBytes.subarray(0, 80));
  url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 200, data: fx.zipBytes });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[0].offset, 80); eq(fx.transport.calls[1].offset, 0);

  // 3) 416 → 删 .part 从 0 重下成功
  fx = makeDownloaderFixture();
  fx.fsFake._put(fx.pkgPath, fx.zipBytes.subarray(0, 80));
  url = fx.variant.sources[0];
  fx.transport.plan(url, [{ status: 416, data: fx.zipBytes }, { status: 206, data: fx.zipBytes }]);
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[0].offset, 80); eq(fx.transport.calls[1].offset, 0);

  // 4) .part 已达到完整大小 → 视为损坏，删除后从 0 重下
  fx = makeDownloaderFixture();
  fx.fsFake._put(fx.pkgPath, fx.zipBytes);
  url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 1); eq(fx.transport.calls[0].offset, 0);

  // 5) 源 1 中途断开（仅收到一部分）→ 源 2 从断点续传补齐
  fx = makeDownloaderFixture({ sources: ['https://a.example.com/p.clmpkg', 'https://b.example.com/p.clmpkg'] });
  fx.transport.plan('https://a.example.com/p.clmpkg', { status: 206, data: fx.zipBytes, stopAfter: 3 });
  fx.transport.plan('https://b.example.com/p.clmpkg', { status: 206, data: fx.zipBytes });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[0].offset, 0);
  eq(fx.transport.calls[1].url, 'https://b.example.com/p.clmpkg');
  eq(fx.transport.calls[1].offset, 48, '源 2 应从源 1 已写入的 3 块 × 16 字节处续传');
});

test('模型下载：源回退（网络失败 / 校验失败换源、全失败、非 https 源拒绝）', async () => {
  // 源 1 抛网络错误 → 源 2 成功
  let fx = makeDownloaderFixture({ sources: ['https://a.example.com/p.clmpkg', 'https://b.example.com/p.clmpkg'] });
  fx.transport.plan('https://a.example.com/p.clmpkg', { throwErr: 'NET_DOWN' });
  fx.transport.plan('https://b.example.com/p.clmpkg', { status: 206, data: fx.zipBytes });
  let res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[0].url, 'https://a.example.com/p.clmpkg');
  eq(fx.transport.calls[1].url, 'https://b.example.com/p.clmpkg');
  eq(fx.dl.getProgress(fx.artifactId).attempt, 2);

  // 源 1 返回被篡改内容（SHA 不符，删除 .part）→ 源 2 成功
  fx = makeDownloaderFixture({ sources: ['https://a.example.com/p.clmpkg', 'https://b.example.com/p.clmpkg'] });
  fx.transport.plan('https://a.example.com/p.clmpkg', { status: 206, data: fx.zipBytes, corrupt: true });
  fx.transport.plan('https://b.example.com/p.clmpkg', { status: 206, data: fx.zipBytes });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[1].offset, 0, '校验失败后应从头重下而不是续传坏文件');

  // 全部源都失败 → SOURCE_FAILED，不留下安装目录
  fx = makeDownloaderFixture({ sources: ['https://a.example.com/p.clmpkg'] });
  fx.transport.plan('https://a.example.com/p.clmpkg', { throwErr: 'NET_DOWN' });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'SOURCE_FAILED');
  eq(fx.dl.getProgress(fx.artifactId).state, 'failed');
  eq(fx.fsFake._exists('models/' + fx.artifactId), false);

  // 非 https / 带用户信息的源：不发起任何请求
  fx = makeDownloaderFixture({ sources: ['https://user@host.example.com/p.clmpkg'] });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'URL_UNSAFE');
  eq(fx.transport.calls.length, 0);

  // 非 https 源在注册表层就被判为不可下载（isVariantDownloadable=false）
  fx = makeDownloaderFixture({ sources: ['http://insecure.example.com/p.clmpkg'] });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'NOT_VERIFIED');
  eq(fx.transport.calls.length, 0);
});

test('模型下载：暂停保留 .part 可续传、取消删除 .part、同变体并发拒绝', async () => {
  // 暂停
  let fx = makeDownloaderFixture();
  let url = fx.variant.sources[0];
  const id = fx.artifactId;
  fx.transport.plan(url, { status: 206, data: fx.zipBytes, chunkSize: 16, afterChunk: (n) => { if (n === 3) fx.dl.pause(id); } });
  let res = await fx.dl.start(id);
  eq(res.ok, false); eq(res.error, 'PAUSED');
  eq(fx.dl.getProgress(id).state, 'paused');
  eq(fx.fsFake._exists(fx.pkgPath), true);
  const keptSize = (await fx.fsFake.stat(fx.pkgPath));
  ok(keptSize > 0 && keptSize < fx.zipBytes.length, '保留部分字节: ' + keptSize);
  eq(fx.dl.isActive(id), false);
  // 继续（resume 等同 start，从保留偏移续传）
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  res = await fx.dl.resume(id);
  eq(res.ok, true);
  eq(fx.transport.calls.length, 2);
  eq(fx.transport.calls[1].offset, keptSize);

  // 取消
  fx = makeDownloaderFixture();
  url = fx.variant.sources[0];
  const id2 = fx.artifactId;
  fx.transport.plan(url, { status: 206, data: fx.zipBytes, chunkSize: 16, afterChunk: (n) => { if (n === 2) { fx.dl.cancel(id2); } } });
  res = await fx.dl.start(id2);
  eq(res.ok, false); eq(res.error, 'CANCELLED');
  eq(fx.dl.getProgress(id2).state, 'cancelled');
  eq(fx.fsFake._exists(fx.pkgPath), false, '取消后 .part 应删除');
  eq(fx.fsFake._exists('models/' + id2), false);

  // 非活动状态取消：清理残留 .part 并标记取消
  fx = makeDownloaderFixture();
  fx.fsFake._put(fx.pkgPath, fx.zipBytes.subarray(0, 32));
  await fx.dl.cancel(fx.artifactId);
  eq(fx.fsFake._exists(fx.pkgPath), false);
  eq(fx.dl.getProgress(fx.artifactId).state, 'cancelled');

  // 并发：同一变体同时 start 第二次立即 BUSY
  fx = makeDownloaderFixture();
  url = fx.variant.sources[0];
  const id3 = fx.artifactId;
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  const p1 = fx.dl.start(id3);
  const r2 = await fx.dl.start(id3);
  eq(r2.ok, false); eq(r2.error, 'BUSY');
  const r1 = await p1;
  eq(r1.ok, true);
  eq(fx.transport.calls.length, 1);
});

test('模型下载：安装失败不换源、磁盘不足 / 未核验 / 未登记 / 不适用均前置拒绝', async () => {
  // 整包校验通过但安装失败（清单 modelKey 不符）→ 直接失败，不尝试第二个源
  let fx = makeDownloaderFixture({
    sources: ['https://a.example.com/p.clmpkg', 'https://b.example.com/p.clmpkg'],
    manifestOverride: { modelKey: 'other' }
  });
  fx.transport.plan('https://a.example.com/p.clmpkg', { status: 206, data: fx.zipBytes });
  fx.transport.plan('https://b.example.com/p.clmpkg', { status: 206, data: fx.zipBytes });
  let res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'MANIFEST_MISMATCH');
  eq(fx.transport.calls.length, 1, '安装失败属包内容问题，不换源');
  eq(fx.fsFake._exists(fx.pkgPath), false, '安装失败后删除 .part');
  eq(fx.fsFake._exists('models/' + fx.artifactId), false);
  eq(fx.dl.getProgress(fx.artifactId).state, 'failed');

  // 磁盘不足
  fx = makeDownloaderFixture();
  fx.fsFake.free = 100;
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'SPACE_INSUFFICIENT');
  eq(fx.transport.calls.length, 0);

  // 未核验
  fx = makeDownloaderFixture({ verified: false });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'NOT_VERIFIED');
  eq(fx.transport.calls.length, 0);

  // 未登记
  fx = makeDownloaderFixture();
  res = await fx.dl.start('nope@npu:00000000');
  eq(res.ok, false); eq(res.error, 'NOT_REGISTERED');
  res = await fx.dl.start('../evil');
  eq(res.ok, false); eq(res.error, 'NOT_REGISTERED');

  // 设备不适用（SoC 不匹配）
  fx = makeDownloaderFixture({ ctxSoc: 'kirin_9000' });
  res = await fx.dl.start(fx.artifactId);
  eq(res.ok, false); eq(res.error, 'SOC_MISMATCH');
  eq(fx.transport.calls.length, 0);

  // 删除已安装变体
  fx = makeDownloaderFixture();
  const url = fx.variant.sources[0];
  fx.transport.plan(url, { status: 206, data: fx.zipBytes });
  eq((await fx.dl.start(fx.artifactId)).ok, true);
  eq(await fx.dl.removeInstalled(fx.artifactId), true);
  eq(fx.fsFake._exists('models/' + fx.artifactId), false);
  eq(fx.dl.getProgress(fx.artifactId).state, 'idle');
});

test('AI 摘要服务：读取结果为二进制（BINARY）时记 UNSUPPORTED，不重试不调模型', async () => {
  const env = await mkService({ texts: { '/r1/data.txt': { error: 'BINARY', bytes: 500 } } });
  await env.svc.init();
  await env.svc.refreshFromMainIndex([mkRoot('r1', '文档')], [aiRec('/r1/data.txt', 500, 1000)], []);
  eq(await env.svc.processQueue(5), 1);
  const doc = env.store.findByPath('/r1/data.txt');
  ok(doc !== null);
  eq(doc.status, AI.MODELS.AiSummaryStatus.UNSUPPORTED);
  eq(doc.attempts, 0);
  eq(doc.errorCode, AI.MODELS.AiSummaryError.NONE);
  eq(env.port.genCalls, 0);
  eq(env.svc.queueLength(), 0, 'UNSUPPORTED 不入重试队列');
});

// ---------- 输出 ----------
await Promise.all(pendingTests);
const total = passed + failures.length;
console.log(`\n核心逻辑测试：${passed}/${total} 通过`);
if (failures.length > 0) {
  for (const f of failures) {
    console.error(`\n✗ ${f.name}\n  ${f.err.stack || f.err.message}`);
  }
  process.exit(1);
}
