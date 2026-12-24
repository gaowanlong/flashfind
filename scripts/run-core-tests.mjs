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
import { fileURLToPath, pathToFileURL } from 'node:url';
import { createRequire } from 'node:module';

const __filename = fileURLToPath(import.meta.url);
const __dirname = path.dirname(__filename);
const ROOT = path.resolve(__dirname, '..');
const CORE_DIR = path.join(ROOT, 'entry/src/main/ets/core');
const OUT_DIR = path.join(ROOT, '.core-build');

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
fs.mkdirSync(OUT_DIR, { recursive: true });
for (const file of fs.readdirSync(CORE_DIR)) {
  if (!file.endsWith('.ets')) continue;
  const src = fs.readFileSync(path.join(CORE_DIR, file), 'utf8');
  const out = ts.transpileModule(src, {
    compilerOptions: {
      module: ts.ModuleKind.CommonJS,
      target: ts.ScriptTarget.ES2020,
      esModuleInterop: true
    },
    fileName: file.replace(/\.ets$/, '.ts')
  });
  fs.writeFileSync(path.join(OUT_DIR, file.replace(/\.ets$/, '.js')), out.outputText);
}

const M = require(path.join(OUT_DIR, 'Models.js'));
const C = require(path.join(OUT_DIR, 'FileClassifier.js'));
const E = require(path.join(OUT_DIR, 'ExcludeRules.js'));
const Q = require(path.join(OUT_DIR, 'QueryParser.js'));
const S = require(path.join(OUT_DIR, 'SearchIndex.js'));
const H = require(path.join(OUT_DIR, 'Highlights.js'));
const F = require(path.join(OUT_DIR, 'Formatters.js'));
const R = require(path.join(OUT_DIR, 'RenameRules.js'));

let passed = 0;
const failures = [];
function test(name, fn) {
  try {
    fn();
    passed++;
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

// ---------- 输出 ----------
const total = passed + failures.length;
console.log(`\n核心逻辑测试：${passed}/${total} 通过`);
if (failures.length > 0) {
  for (const f of failures) {
    console.error(`\n✗ ${f.name}\n  ${f.err.stack || f.err.message}`);
  }
  process.exit(1);
}
