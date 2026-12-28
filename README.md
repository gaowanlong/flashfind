# 闪搜 FlashFind

面向 **HarmonyOS PC（2in1 / 桌面形态）** 的本地文件快速搜索工具，交互参考 Everything：
在用户授权的文件夹内建立本地索引，输入即搜、支持筛选排序、打开/定位文件、排除目录，
并在权限失效、缓存损坏、写入失败、扫描异常时给出明确且可恢复的提示。

- 开发语言：ArkTS / ArkUI（Stage 模型，`entry` 模块）
- 目标设备：`deviceTypes: ["2in1"]`，窗口最小尺寸 1024 × 640
- SDK：HarmonyOS 26.0.1（API 26；`build-profile.json5` 写作 `"26.0.1"`），DevEco Studio 26.0.1 验证编译通过（同时保留模拟器实测记录，见 §9）
- 仓库：<https://github.com/gaowanlong/flashfind> ；带签名的安装包见 [Releases](https://github.com/gaowanlong/flashfind/releases)（推送 `v*` tag 由 GitHub Actions 自动构建、签名并发布，见 §11.4）
- 版本：`1.4.1`（唯一来源为 `AppScope/app.json5` 的 `versionName` / `versionCode`；应用内「索引设置 → 关于」运行时从包信息读取展示，见 §12）
- 作者：Allen Gao <gaowanlong@gmail.com> · 版权：Copyright © 2026 Allen Gao
- 开源协议：[MIT License](LICENSE)
- 数据全部留在本机应用沙箱，不联网、不上传任何文件名或路径

---

## 1. 功能清单

| 模块 | 能力 |
| --- | --- |
| 索引 | 系统 Picker 授权文件夹 → 首次全量扫描 → 之后 F5 增量更新（目录 mtime + 快照签名）；Shift+F5 完整重建 |
| 即时搜索 | 输入 110ms 防抖；文件名 / 路径两种范围；相关度评分排序；命中片段高亮 |
| 查询语法 | 普通词、**空格分隔多关键词（AND，顺序无关，如 `年度 报告` 同时匹配文件名含两词的文件）**、引号短语（空格保留为字面短语）、`-否定`、`name:`、`path:`、`ext:`、`kind:`、`size:`、`date:`、`after:`、`before:`；非法值降级为普通词并在界面提示 |
| 筛选 | 类型（文件夹/文档/图片/视频/音频/压缩包/代码/应用/其他）、修改时间（今天/近 7 天/近 30 天/今年）、大小（<1MB / 1–100MB / 100MB–1GB / >1GB）、索引位置 |
| 排序 | 相关度、名称、修改时间、大小、类型；表头与下拉均可切换，重复点选切换升降序 |
| 结果操作 | 双击或 `Enter` 打开文件（扩展名 MIME 映射 80+；文件夹交给文件管理器）、在文件管理器中定位、**复制文件**（剪贴板写入文件 URI，可直接粘贴到聊天窗口发送或在文件夹粘贴）、复制完整路径、复制文件名、右键菜单 |
| 重命名 | 结果右键菜单「重命名…」/ `F2` / 详情面板按钮；对话框默认选中主文件名（保留扩展名），实时校验非法字符/长度/同名；真实改名后同步内存索引、目录快照与磁盘缓存并刷新结果与详情；只读授权会提前提示重新授权 |
| 排除规则 | 内置 `.git`、`node_modules`、`__pycache__`、`$RECYCLE.BIN` 等；支持目录名（任意层级同名）、绝对路径前缀、含 `/` 的相对路径片段；可增删，删除后自动全量重扫 |
| 异常与提示 | 授权失效/仅会话有效/目录不可访问横幅、缓存损坏隔离并回退、索引写入失败提示、单目录 I/O 异常逐条登记、查询语法纠错提示、空状态引导 |
| 桌面交互 | 侧栏索引范围 + 结果列表 + 右侧详情三栏；`LazyForEach` 虚拟列表；全键盘导航（见下表）；完整鼠标单击/双击/右键 |
| 外观 | 蓝紫渐变视觉体系（浅色 / 深色各 80 个语义令牌）：渐变背景、渐变侧栏、卡片投影、选中行渐变与详情卡片化；默认跟随系统深浅色，「索引设置 → 外观」可固定 跟随系统 / 浅色 / 深色，切换立即生效并持久化 |

### 快捷键

| 按键 | 行为 |
| --- | --- |
| `Ctrl + K` | 聚焦搜索框（设置抽屉打开时先关闭） |
| `↑ / ↓` | 切换选中结果（列表自动滚动到可见） |
| `Enter` | 打开选中文件 / 文件夹；无选中时选中第一项 |
| `Ctrl + Enter` | 在文件管理器中显示 |
| `Ctrl + C` | 复制选中文件 / 文件夹本身到剪贴板（可直接粘贴到聊天窗口发送） |
| `Ctrl + Shift + C` | 复制选中项完整路径 |
| `F2` | 重命名选中项（默认选中主文件名、保留扩展名；`Enter` 确认，`Esc` 取消） |
| `Esc` | 关闭重命名对话框 → 关闭设置 → 清空搜索 → 取消选中 |
| `F5` | 增量刷新索引（当前限定某个位置时只刷新该位置） |
| `Shift + F5` | 完整重建索引 |

---

## 2. 项目结构

```text
FlashFind/
├── AppScope/
│   ├── app.json5                       # bundleName: com.longge.flashfind；versionName/versionCode（版本号唯一来源）
│   └── resources/base/                 # 应用图标（分层图标）与应用名
├── LICENSE                             # MIT License（Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com>）
├── build-profile.json5                 # 产品/模块配置（签名不入库，见 §11）
├── .gitignore                          # 排除构建产物、dist/ 与 signing/ 私密材料
├── oh-package.json5 / hvigorfile.ts / hvigor/
├── scripts/
│   ├── run-core-tests.mjs              # 把 core/*.ets 转译后跑 Node 单测与性能冒烟
│   ├── _deveco_env.sh                  # 共用：定位 DevEco Studio（优先 API 26）并导出工具链环境
│   ├── gen-keys.sh                     # 生成项目专属密钥库 .p12 与证书请求 .csr
│   ├── sign-hap.sh                     # 调试证书 + 调试 Profile 签名 HAP（可 --install 安装启动）
│   ├── sign-app.sh                     # Developer ID 打包签名本地安装 .app（鸿蒙 PC 侧载，供 GitHub 分发）
│   ├── device-udid.sh                  # 列出在线设备 UDID（加入 AGC 调试设备白名单用）
│   └── release.sh                      # 构建并整理 GitHub Release 资产到 dist/
├── signing/                            # 签名材料目录（仅 README.md 入库；私钥/证书/Profile 均被忽略）
├── docs/                               # 文档目录（Developer ID 本地安装指南、发布说明等）
└── entry/
    ├── build-profile.json5 / hvigorfile.ts / oh-package.json5
    └── src/main/
        ├── module.json5                # deviceTypes: 2in1；窗口最小尺寸；FILE_ACCESS_PERSIST 权限声明
        ├── resources/
        │   ├── base/                  # 浅色语义色板（element/color.json）、字符串、页面路由、SVG 图标
        │   └── dark/                  # 深色语义色板（element/color.json，与 base 同名令牌一一对应）
        └── ets/
            ├── entryability/
            │   └── EntryAbility.ets    # 加载 pages/Index，应用外观偏好（setColorMode），设置主窗口最小尺寸 1024×640
            ├── common/
            │   ├── Theme.ets           # 视觉语义常量（C_* → app.color.* 资源）、文件类型徽标配色、搜索框 id
            │   ├── AppInfo.ets         # 应用名、版本兜底、作者、版权与 MIT 许可全文（应用内「关于」与 LICENSE 同步）
            │   └── Notice.ets          # 顶部横幅数据模型 Notice / NoticeTone / NoticeAction
            ├── core/                   # 纯逻辑（可在 Node 中单测，不依赖 ArkUI / 系统 Kit）
            │   ├── Models.ets          # 枚举、FileRecord、查询/结果/扫描/异常等全部数据结构
            │   ├── FileClassifier.ets  # 扩展名分类、路径规范化、记录构造、显示名推导
            │   ├── ExcludeRules.ets    # 排除规则规范化与 ExcludeMatcher（目录名/绝对路径/相对片段）
            │   ├── QueryParser.ets     # 查询词法、语法解析、时间/大小边界计算
            │   ├── RenameRules.ets     # 重命名名称校验（UTF-8 字节长度/非法字符）与默认选区
            │   ├── Highlights.ets      # 高亮区间定位、合并与分段
            │   ├── Formatters.ets      # 大小、数量、时间、友好路径（~）、徽标文字
            │   └── SearchIndex.ets     # 内存倒排索引：三元组、过滤、评分、排序、增量变更与压缩
            ├── services/               # 系统能力封装与索引编排
            │   ├── PermissionService.ets  # 文件夹 Picker、URI↔路径、持久化/激活/回收授权
            │   ├── FileSystemScanner.ets  # 文件树增量扫描器（lstat 分块、快照、删除/异常收集）
            │   ├── Persistence.ets        # 索引快照原子写入、加载校验、损坏隔离
            │   ├── IndexService.ets       # 应用层编排：根目录、排除、扫描串行化、异常、搜索入口
            │   ├── FileActions.ets        # 打开（MIME 映射 + 重试 + 回退定位）/ 文件管理器定位 / 剪贴板复制（文件 URI、文本）
            │   └── AppearanceService.ets   # 外观偏好持久化与系统 ColorMode 切换（跟随系统/浅色/深色）
            ├── components/
            │   ├── Sidebar.ets         # 左侧：品牌、索引范围列表、添加按钮、设置/刷新、健康卡片
            │   ├── SearchHeader.ets    # 搜索框、范围切换、筛选与排序下拉、语法错误提示
            │   ├── NoticeBanner.ets    # 顶部非阻断横幅（权限/缓存/写入/扫描异常）
            │   ├── ResultList.ets      # 固定表头 + LazyForEach 列表 + 选中滚动
            │   ├── ResultRow.ets       # 结果行：类型徽标、高亮文件名、目录、时间、大小、右键菜单
            │   ├── FileDataSource.ets  # IDataSource 实现（整批替换触发 onDataReloaded）
            │   ├── DetailPanel.ets     # 右侧详情：元信息、打开/定位/复制、快捷键与语法提示
            │   ├── EmptyState.ets      # 无根目录 / 首次扫描中 / 索引为空 / 无结果 四种引导态
            │   └── SettingsPanel.ets   # 索引设置抽屉：根目录管理、排除规则、异常、进度、外观切换、统计、关于（版本/作者/版权/MIT 协议）
            └── pages/
                └── Index.ets           # 主页面：状态中心、搜索调度、快捷键分发、扫描流程与横幅生成
```

### 分层关系

```text
┌──────────────────────────── ArkUI 层 ────────────────────────────┐
│ pages/Index.ets  ──►  components/*（Sidebar / SearchHeader /      │
│                         ResultList / DetailPanel / SettingsPanel  │
│                         NoticeBanner / EmptyState）              │
└───────────────▲──────────────────────────────┬──────────────────┘
                │ 状态与回调                    │ 调用
┌───────────────┴──────────── services 层 ──────▼──────────────────┐
│ IndexService  ──►  FileSystemScanner / Persistence                │
│      │                │  PermissionService                        │
│      │                └► CoreFileKit（fs / picker / fileShare）    │
│      └──────────►  FileActions（Want / openLink / pasteboard）     │
└───────────────▲──────────────────────────────────────────────────┘
                │ 纯函数 / 内存数据结构
┌───────────────┴──────────────── core 层 ─────────────────────────┐
│ SearchIndex · QueryParser · ExcludeRules · FileClassifier ·       │
│ Highlights · Formatters · Models                                  │
└──────────────────────────────────────────────────────────────────┘
```

`core/` 不导入任何系统 Kit，因此 `scripts/run-core-tests.mjs` 可以直接用 DevEco 自带的 TypeScript
把 `.ets` 转成 CommonJS 在 Node 中运行（26 个用例，覆盖分类、排除、语法、空格多关键词 AND、过滤、排序、高亮、格式化、重命名规则与 60k 记录性能冒烟）。

---

## 3. 模块职责

| 模块 | 职责 | 关键点 |
| --- | --- | --- |
| `core/Models.ets` | 所有跨层数据契约 | 枚举与类全部显式声明类型，兼容 ArkTS 严格模式 |
| `core/FileClassifier.ets` | 扩展名 → `FileKind`；`normalizeDirPath` / `dirOfPath` / `nameOfPath` / `joinPath` / `makeFileRecord`；顶层目录友好名（Desktop→桌面、Documents→文档、Downloads→下载） | 不跟随符号链接；末尾点 / 隐藏文件扩展名处理 |
| `core/ExcludeRules.ets` | 规则规范化（trim、去尾部 `/`、反斜杠转 `/`）与 `ExcludeMatcher` | 名称类规则匹配任意层级同名目录；含 `/` 且非绝对路径按路径片段匹配；`isRecordExcluded` 从记录父目录逐级向上检查所有祖先 |
| `core/QueryParser.ets` | 词法（空白分词：半角/全角空格、Tab、不换行空格；引号保留空格、未闭合引号回退）、按前缀解析为 `QueryTerm[]`、非法值写入 `ParsedQuery.errors` | 词与子句间 AND（顺序无关）；单个子句逗号列表 OR；支持中英文类型别名、`size:>100mb`/`1mb..100mb`/`10mb-100mb`、`date:today\|7d\|30d\|year\|YYYY-MM-DD` |
| `core/SearchIndex.ets` | 路径↔整数 id；记录表 + 墓碑删除；文件名小写三元组倒排表；查询候选选择、过滤、评分、排序、截断 | 仅文件名模式且正向文本词长度 ≥ 3 时走三元组；任一必需词无三元组直接空结果；`limit = 300` 截断但 `total` 保留精确值；墓碑达阈值自动压缩 |
| `core/Highlights.ets` | 仅对正向 `PLAIN / NAME / PATH` 词生成高亮区间，去重、排序、合并相邻/重叠区间，切成 `TextSegment[]` 供 `Text + Span` 着色 | 不区分大小写 |
| `core/Formatters.ets` | `formatSize`、`formatNumber`、`formatListTime`（今天/昨天/同年省略年）、`formatFullTime`、`formatRelativeTime`、`friendlyPath`（`/storage/Users/currentUser`→`~`，仅展示用） | 展示路径缩写不影响真实路径与文件操作 |
| `core/RenameRules.ets` | `MAX_NAME_UTF8_BYTES = 255`、`utf8ByteLength`（手写代理对计数，不依赖 TextEncoder）、`validateNewName`（空/空白/首尾空白/未变化/`.`、`..`/含 `/` 或 `\`/控制字符/超长）、`renameSelectionEnd`（文件不选扩展名、文件夹与隐藏文件全选） | 纯逻辑，供对话框校验与选中范围使用，可在 Node 单测 |
| `services/PermissionService.ets` | `pickFolder`（`DocumentViewPicker` + `DocumentSelectMode.FOLDER`、`maxSelectNumber=1`）；`pathFromUri`（`uri.URI(uri).path`）；`toOpenableUri`；`persistRead` / `activateRead` / `revokeRead`；`canUseFolderPicker` / `canPersist`（`canIUse` 能力查询） | 授权模式优先 `READ_MODE \| WRITE_MODE`、失败降级只读；`PermissionOutcome(ok, message, writable)` 标记写入能力；持久化失败不抛错，交由上层降级并提示 |
| `services/FileSystemScanner.ets` | 递归目录树，快照对比，产出 `ScanOutput`（`upserts`、`removedPaths`、`removedPrefixes`、`cache`、`issues`、`fatal*`） | 见 §5.2 增量扫描 |
| `services/Persistence.ets` | 快照读写（`filesDir/flashfind-index.json`），版本校验、损坏隔离（改名 `*.corrupt-<ts>`）、临时文件 + `fsync` + `rename` 原子写入 | 写入失败返回 `SaveStatus` 而不抛错 |
| `services/IndexService.ets` | 持有索引、根目录、排除规则、目录快照、异常列表；提供 `init/addRoot/reauthorizeRoot/removeRoot/scanRoot/canScanIncremental/addExclude/removeExclude/clearIssues/search/renameRecord` 等；扫描串行化、去重异常、上限 80 条 | `renameRecord` 校验名称/冲突 → 真实改名（系统拒绝 rename 时文件回退为同目录复制校验后删除、失败回滚）→ 同步索引/子树/目录快照并 `persist()`；所有写操作后 `persist()`；UI 只读副本 |
| `common/Theme.ets` | 语义色常量（`C_*` → `$r('app.color.*')`，含背景/侧栏/选中/强调渐变与卡片/浮层阴影）、`kindBadgeBg/kindBadgeFg` 文件类型徽标配色、`RENAME_INPUT_ID` | 组件禁止硬编码颜色；浅/深色各 80 个同名令牌定义在 `resources/base` 与 `resources/dark`，随颜色模式自动切换 |
| `services/AppearanceService.ets` | 外观偏好读写（Preferences）、`ColorMode` 映射、`apply`（`ApplicationContext.setColorMode`） | 取值与 `ConfigurationConstant.ColorMode` 一致：`-1` 跟随系统 / `1` 浅色 / `0` 深色 |
| `services/FileActions.ets` | `open`（目录走 `reveal`；文件用 `viewData` Want + `FLAG_AUTH_READ_URI_PERMISSION`，80+ 扩展名 MIME 映射；带 `type` 失败后不带 `type` 重试，仍失败回退文件管理器并提示）、`reveal`（`filemanager://openDirectory`，失败回退显式拉起文件管理器）、`copyFile`（`accessSync` 校验存在/可访问 → `MIMETYPE_TEXT_URI` 写入文件 URI，供其他应用粘贴读取）、`copyText`（系统剪贴板文本） | 统一返回 `ActionResult(ok, message)`；`open` / `copyFile` 失败不会静默 |
| `pages/Index.ets` | 页面状态机：初始化、防抖搜索、扫描调度、权限/排除/移除/重命名流程、快捷键（含 `F2`）、横幅派生、空状态判定、设置抽屉开关 | 所有失败路径转成 toast 或对话框内错误或横幅，不吞错 |
| `components/*` | 纯展示 + 回调，不直接调用系统服务（仅 `ResultRow` 关闭菜单用 `UIContext.getContextMenuController()`） | `@Prop` 单向、`@Link` 用于搜索头部输入状态与详情面板选中记录 |

---

## 4. 关键数据结构

### 4.1 搜索与索引

```ts
class FileRecord {            // 索引中的最小单元
  path: string; dir: string; name: string;
  lowerName: string; lowerPath: string;   // 小写缓存，避免搜索时重复转换
  ext: string; kind: FileKind;
  isDir: boolean; size: number; mtime: number;
  rootId: string;             // 所属索引位置
}

class QueryTerm {             // 一个查询子句
  type: QueryTermType;        // PLAIN / NAME / PATH / EXT / KIND / SIZE / DATE
  negated: boolean;
  text: string;               // PLAIN / NAME / PATH 小写文本
  values: string[];           // EXT 扩展名列表
  kinds: FileKind[];          // KIND 列表
  minSize: number; maxSize: number;       // SIZE 闭区间，-1 无界
  startMs: number; endMs: number;         // DATE [start, end)
}

class ParsedQuery { raw: string; terms: QueryTerm[]; errors: string[]; }

class SearchFilters {
  rootId: string; matchPath: boolean;
  kind: FileKind; time: TimeFilter; size: SizeFilter;
  sortBy: SortBy; sortDesc: boolean; limit: number;   // 默认 300
}

class SearchRequest { parsed: ParsedQuery; filters: SearchFilters; nowMs: number; }

class SearchHit { record: FileRecord; score: number; highlights: HighlightRange[]; }

class SearchResult {
  hits: SearchHit[]; total: number;        // total 为过滤后的精确总数（截断前）
  elapsedMs: number; totalIndexed: number; truncated: boolean;
}
```

### 4.2 索引位置、扫描与异常

```ts
enum RootStatus { EMPTY='empty', READY='ready', NEEDS_AUTH='needs_auth', UNAVAILABLE='unavailable' }

class IndexRoot {
  id: string; uri: string; path: string; name: string;
  addedAt: number; lastScanAt: number; lastFullScanAt: number;
  scanDurationMs: number; fileCount: number; folderCount: number;
  persistent: boolean;        // 授权是否已持久化
  status: RootStatus; error: string;
}

class DirCacheEntry {         // 增量扫描的目录快照
  path: string; mtime: number;
  names: string[]; dirNames: string[];
  sigs: string[];             // name + '\u0001' + mtimeMs + '\u0001' + size，与 names 平行
}

class ScanProgress {
  rootId: string; rootName: string; phase: ScanPhase;   // ENUMERATING/APPLYING/SAVING/DONE
  dirsVisited: number; dirsSkipped: number; filesSeen: number;
  currentPath: string; elapsedMs: number; issueCount: number;
}

class ScanReport {
  rootId: string; rootName: string; full: boolean; fatal: boolean; errorMessage: string;
  dirsVisited: number; dirsSkipped: number; recordsSeen: number;
  upserts: number; removed: number; issueCount: number;
  durationMs: number; saveOk: boolean;
}

class IndexIssue {
  id: string; time: number; code: IssueCode;   // PERMISSION_DENIED/NOT_FOUND/IO_ERROR/PERSIST_FAILED/CACHE_CORRUPTED/SCAN_LIMIT
  path: string; message: string; rootId: string; detail: string;
}

class IndexStats { total: number; files: number; folders: number; dead: number; trigrams: number; }

class Notice {                // UI 横幅
  id: string; tone: NoticeTone; title: string; detail: string;
  action: NoticeAction; actionLabel: string;
}
```

### 4.3 持久化快照

```ts
class PersistedSnapshot {
  version: number = 1; savedAt: number;
  roots: IndexRoot[]; excludes: string[];
  records: FileRecord[]; dirCaches: DirCacheEntry[]; issues: IndexIssue[];
}
```

---

## 5. 关键接口与流程

### 5.1 应用服务接口（`IndexService`）

| 方法 | 说明 |
| --- | --- |
| `init(): Promise<InitResult>` | 读取快照（损坏则隔离并返回 `cacheCorrupted`）；对 `persistent` 根目录调用 `activatePermission`，失败或仅会话授权的标记 `NEEDS_AUTH` 并写入异常；返回总数与需授权数 |
| `addRoot(uri): Promise<AddRootResult>` | 解析路径、查重；`persistPermission` 成功与否都添加为根目录，失败降级为会话级并登记 `PERSIST_FAILED` |
| `reauthorizeRoot(rootId, uri)` | 重新授权；路径变化时清除旧索引与快照，保留原 `id`，回收旧 URI 授权 |
| `removeRoot(rootId)` | 扫描中拒绝；移除索引记录、目录快照、异常；`revokePermission`；落盘 |
| `scanRoot(rootId, full, hooks)` | 串行执行（`scanning` 标志），无缓存或从未全量时自动升级全量；成功时替换/增量应用记录与快照；`fatal` 时保留旧索引并把根目录置为 `NEEDS_AUTH` / `UNAVAILABLE`；未预期异常兜底登记 `IO_ERROR` |
| `canScanIncremental(rootId)` | 存在目录快照且曾扫描过才可增量 |
| `addExclude(rule)` | 规范化、去重；立即 `pruneWhere` 从内存索引剔除命中记录并清理命中目录快照，立即生效无需重扫 |
| `removeExclude(rule)` | 仅删除规则并落盘；调用方随后对全部可访问根目录做全量扫描，重新收录目录 |
| `search(request)` | 透传 `SearchIndex.search` |
| `getRoots/getExcludes/getIssues/getStats/getRoot/wasLastSaveOk/getLastSaveMessage/isScanning` | 返回副本或只读值 |
| `clearIssues()` | 清空全部异常记录并落盘 |

### 5.2 搜索流程

```text
SearchHeader.onChange ──► Index.onQueryChanged ──► scheduleSearch (110ms 防抖)
        │                                               │
        │ 筛选/排序/范围点击 ─► Index.runSearch（立即）   ▼
        └───────────────────────────────────────► Index.runSearch()
                                                       │ parseQuery(query, now)
                                                       │ 组装 SearchFilters（rootId/matchPath/kind/time/size/sort/limit=300）
                                                       ▼
                                               IndexService.search(SearchRequest)
                                                       │
                                                       ▼
                                               SearchIndex.search()
   ┌───────────────────────────────────────────────────┼──────────────────────────────────────┐
   │ 1. 候选集：                                            │ 2. 逐项过滤：                          │ 3. 评分与排序：                    │
   │  · 文件名模式 + 正向文本词 ≥3 字符：取最稀有词的三元组 posting 交集； │  rootId、kind、time、size、            │  · 完全匹配 300 / 去扩展名词干 280 / │
   │    任一所选词无三元组 → 直接空结果；                    │  每个 QueryTerm 的 AND / 否定 / 集合   │    前缀 190 / 词边界 120 / 子串 65 / │
   │  · 路径模式 / path: / 短词：回退全量扫描；              │                                  │    仅路径命中 24                  │
   │  · 空查询：直接全量参与过滤。                           │                                  │  · sortBy 排序（空查询 + RELEVANCE │
   │                                                       │                                  │    自动回落为 mtime 降序）        │
   │                                                       │                                  │  · 取前 300，total 仍为精确值      │
   └───────────────────────────────────────────────────────┴──────────────────────────────────────┘
                                                       │
                                                       ▼
                  hits / total / elapsedMs / truncated / totalIndexed / queryErrors → @State
                                                       │
                                  selectedPath 仍在新结果中则保留并更新为最新记录，否则清空选中
```

### 5.3 增量扫描算法（`FileSystemScanner`）

1. 从根目录开始前序深度遍历，最大深度 `MAX_DEPTH = 40`。
2. 每个目录 `fs.lstat` 取 `mtime`，与旧快照 `DirCacheEntry` 比较：
   - **mtime 相同**：跳过本次 `listFile`，但**仍递归进入快照中记录的 `dirNames`**，并保留该目录旧快照与旧子项（跳过的目录计入 `dirsSkipped`）。这样不会漏掉子目录内部的新增/删除。
   - **mtime 变化或首次扫描**：`fs.listFile(path, { listNum: 0 })` 枚举全部直接子项；排除规则命中的目录/文件跳过；符号链接跳过（不跟随，避免环）；对其余直接子项按 `STAT_CHUNK = 32` 分批 `fs.lstat` 并发。
3. 子项签名 `name + '\u0001' + mtimeMs + '\u0001' + size`：只有新增、类型变化、mtime 或 size 变化的直接子项才 `upsert`；未变化的复用旧记录（并保留其子树旧记录）。
4. 删除处理：旧快照有而新枚举不存在的文件 → `removedPaths`；不存在的目录 → `removedPrefixes` 整棵子树删除；`IndexService` 全量时用 `replaceRoot`、增量时用 `applyDelta`。
5. I/O 抖动保护：某个子项 `lstat` 失败（非根目录不可访问）时，若旧缓存存在该子项，则保留旧记录并把对应子树加入 `preservedPrefixes`，不误删；异常去重后最多登记 40 条，其余合并为 `SCAN_LIMIT` 计数。
6. 只有根目录本身不可访问才 `fatal`：权限类错误码（`201`、`13900012`、`13900001`）标记 `NEEDS_AUTH`，其余标记 `UNAVAILABLE`，保留旧索引供继续搜索。
7. 每处理约 `YIELD_INTERVAL_MS = 12ms` 让出事件循环，`PROGRESS_INTERVAL_MS = 70ms` 节流上报进度，界面不冻结。
8. `IndexService` 应用完结果后：更新统计与 `lastScanAt`（全量还更新 `lastFullScanAt`）、替换目录快照、`persist()` 原子落盘，最后上报 `DONE`。

### 5.4 权限生命周期

```text
用户点击「添加文件夹」
   └─► PermissionService.pickFolder()           系统文件选择器（FOLDER 模式，2in1 每次 1 个目录）
         └─► IndexService.addRoot(uri)
               ├─ path = new uri.URI(uri).path     结构化绝对路径，供 fs 枚举/stat
               ├─ persistRead(uri)                 fileShare.persistPermission(READ_MODE)
               │     ├─ 成功：persistent = true   应用重启后 init() 调 activatePermission 自动激活
               │     └─ 失败：persistent = false  会话级可用，登记 PERSIST_FAILED 横幅，重启后标 NEEDS_AUTH
               └─ scanRoot(id, full = true)        首次全量建立索引
```

- 声明权限：`module.json5` 中 `requestPermissions: [{ name: "ohos.permission.FILE_ACCESS_PERSIST" }]`。
- 能力判定：`canIUse('SystemCapability.FileManagement.UserFileService.FolderSelection')` 与
  `SystemCapability.FileManagement.AppFileService.FolderAuthorization`，不支持时给出明确错误而非崩溃。
- 重新授权：设置抽屉中对 `NEEDS_AUTH` 根目录点「重新授权」→ 再次拉起 Picker → `reauthorizeRoot` 续期或改绑路径。
- 移除位置时 `revokePermission` 回收持久授权，并删除本地索引与快照。

### 5.5 异常与降级矩阵

| 场景 | 检测点 | 用户可见反馈 | 系统行为 |
| --- | --- | --- | --- |
| 持久化授权失败 | `persistRead` 返回失败 | 顶部琥珀横幅「授权仅在本次会话有效」+ 设置卡片说明 | 仍添加根目录并索引，标记 `persistent=false` |
| 重启后授权失效 | `init()` 中 `activatePermission` 失败 | 琥珀横幅「X 需要重新授权」+ 侧栏「需授权」徽标 | 保留缓存可搜索、可打开；不自动扫描；引导重新授权 |
| 仅会话级授权（重启） | `init()` 发现 `persistent=false` | 同上（`NEEDS_AUTH`） | 缓存可搜索，等待重新授权 |
| 目录被删除/介质移除 | 扫描根目录 `fatal`（非权限错误） | 红色横幅「X 当前不可访问」+ 侧栏「不可用」 | 保留旧索引可用；`UNAVAILABLE` |
| 扫描根目录权限被拒 | `fatal` 且错误码为权限类 | 按授权失效处理 | `NEEDS_AUTH`，保留旧索引 |
| 子目录/文件 I/O 异常 | 单个目录 `listFile` 或 `lstat` 失败 | 设置抽屉异常列表（去重，最多 40 + 汇总） | 不影响其余目录；失败子项保留旧记录 |
| 索引缓存损坏 / 版本不符 | `Persistence.load()` 解析或校验失败 | 琥珀横幅「缓存损坏，已备份原文件并重新建立空索引」 | 坏文件改名 `*.corrupt-<ts>`，以空索引启动，可重新添加扫描 |
| 写入缓存失败（磁盘满等） | `Persistence.save()` 返回失败 | 红色横幅「索引未能写入本地缓存」+ toast | 内存索引继续可用；下次操作重试写入 |
| 查询语法非法 | `parseQuery` | 搜索框下方琥珀提示「已忽略：…」 | 非法子句降级为普通词或忽略，其余条件继续生效 |
| 结果被截断 | `truncated=true` | 摘要栏「仅显示 300 项 · 缩小范围可看到更多」 | `total` 仍为精确总数 |
| 打开/定位/复制失败 | `FileActions` 返回 `ok=false` | toast 具体原因 | 定位失败自动回退显式拉起文件管理器 |
| 扫描中重复触发 | `IndexService.scanning` | toast「正在更新索引，请稍候」 | 拒绝并发的扫描/移除/规则修改 |

---

## 6. 性能注意点

1. **倒排索引而非每次全表扫描**：文件名模式且查询词 ≥ 3 字符时走三元组 posting 交集，从最稀有的词开始求交，避免逐条 `indexOf`。60k 记录冒烟：构建约 175ms，`"report"` 查询平均约 4.7ms（命中 12,000 条，三元组 1,404 个）。
2. **候选集早退**：任一必需正向词的三元组不存在即返回空结果；否定词、类型/时间/大小/位置过滤在候选集内进行，减少评分次数。
3. **增量扫描的分层策略**：目录 mtime 未变只做 `lstat` 校验并递归已知子目录，不 `listFile`；mtime 变化也只对签名变化的直接子项重新 `lstat`/`upsert`。对大型 `node_modules`、照片库等“目录多、变化少”的场景收益明显。
4. **增量扫描的边界**：仅依赖目录 mtime 无法发现“文件内容被原地改写但目录 mtime 未变”的情况（文件自身 mtime 变化需重新 `lstat` 才能发现）。因此保留 `Shift+F5` 完整重建作为兜底，并在设置面板明确提示用户定期重建。
5. **I/O 调度**：子项 `lstat` 分 32 个一批并发，每约 12ms 让出事件循环，进度 70ms 节流，避免长任务阻塞 UI 线程与输入响应。
6. **安全上限**：最大目录深度 40；单次扫描最多登记 40 条异常；服务层异常上限 80 条；搜索结果最多返回 300 行（`total` 仍精确），防止极端通配结果导致渲染与评分开销失控。
7. **列表渲染**：`LazyForEach` + `IDataSource`，数据整批替换才 `onDataReloaded`；行内选中/悬停由行组件自身 `@State` 处理，避免每次方向键移动重建全部行；`cachedCount(8)`；选中变化用 `Scroller.scrollToIndex(index, true, ScrollAlign.AUTO)` 只在必要时滚动。
8. **内存与更新**：`SearchIndex` 以整数 id + 数组存储记录、墓碑删除，达到 `deadCount >= 2048 && deadCount * 10 >= aliveCount * 3` 才压缩重建映射，摊薄删除成本；`lowerName/lowerPath` 预计算避免查询时重复小写化。
9. **持久化**：JSON 快照便于调试；数据量达到数十万级或频繁增量保存导致卡顿时，应演进为列式/二进制格式，并把 `persist()` 移出 UI 线程（TaskPool / Worker）。当前每次扫描完成后同步写入，属已知可优化点。
10. **查询输入防抖**：110ms 防抖，筛选/排序/范围切换立即搜索；导航（↑/↓）不触发搜索，仅移动选中并更新右侧详情。

---

## 7. 权限与合规注意点

1. **不能读取 NTFS MFT/USN**：Windows 上 Everything 依赖管理员权限读取 NTFS 主文件表；HarmonyOS 第三方应用没有等价能力，也无法申请“全盘文件读取”。因此采用 **系统 Picker 主动授权 + 持久化只读授权 + 授权范围内扫描** 的合规模型。切勿尝试绕过 Picker 或申请超出范围的系统权限。
2. **只读**：`OperationMode.READ_MODE`；应用不修改、不移动、不删除用户文件，仅在本应用沙箱 `filesDir` 写入索引快照与设置。
3. **最小权限**：`module.json5` 只声明 `ohos.permission.FILE_ACCESS_PERSIST`；通过 `canIUse` 做能力判定，避免在不支持持久化的设备上直接调用失败。
4. **授权可回收**：移除索引位置时调用 `revokePermission` 并删除本地记录；卸载应用时沙箱内索引与快照随应用清除。
5. **重启重激活**：持久化授权在应用或设备重启后不会自动生效，必须 `activatePermission`；失败时不能假设授权仍有效，应把根目录标记 `NEEDS_AUTH` 并提示用户重新授权。
6. **静默降级**：持久化能力不可用时降级为会话级授权，功能不至于完全不可用，但必须明确告知用户“重启后需重新授权”。
7. **路径与 URI 分离**：`fs` API 使用结构化 `path`（`/storage/Users/currentUser/...`），打开/定位与 Picker 使用 `file://docs/...` URI；不要混淆，也不要把带编码的 `file://docs` 字符串直接传给 `fs`。
8. **受限 ACL 目录**：即便在授权目录树内，少数系统保护目录/文件仍可能被 ACL 拒绝访问；扫描器逐项 `lstat` 并登记异常，不因单项失败中断整次扫描，也不会误删旧记录。
9. **隐私**：索引、目录快照、异常详情只保存在本机应用沙箱 `filesDir/flashfind-index.json`，不包含文件内容，不上传网络。

---

## 8. 桌面端交互注意点

1. **三栏布局与最小窗口**：侧栏 232px（索引范围，可滚动）、中间自适应（搜索 + 摘要栏 + 结果列表/空状态）、右侧 340px 详情；窗口最小 1024×640 在 `module.json5` 的 `minWindowWidth/minWindowHeight` 与 `EntryAbility` 的 `setWindowLimits` 双重约束，避免窄窗口下三栏挤压。
2. **焦点策略**：启动后自动聚焦搜索框；点击结果区域（列表/空状态）后重新聚焦搜索框，使键盘快捷键始终可用；点击设置抽屉内部时根容器不抢焦点（遮罩层不在结果区域内），保证排除规则输入框可正常输入中文/英文。
3. **键盘优先**：`SearchHeader` 的 `TextInput.onKeyEvent` 与页面根 `Stack.onKeyEvent` 共用 `handleKey`；已处理的按键调用 `stopPropagation()`，未处理按键继续冒泡，不阻断输入法正常输入。重命名对话框打开时按键交给输入框处理（`Enter` 提交、`Esc` 取消），其余快捷键不穿透；设置抽屉打开时仅保留 `Ctrl+K`、`F5`、`Esc`。
4. **修饰键兼容**：通过 `event.getModifierKeyState(['Ctrl'])` / `['Shift']` 读取修饰键，并对不支持该方法的设备做降级（不崩溃，相关组合键失效）。
5. **单击/双击/右键**：单击选中并刷新右侧详情（零延迟）；双击打开（文件夹交给文件管理器），双击在 `ResultRow.onClick` 内按「同一行两次点击间隔 ≤ 400ms」判定，不叠加 `TapGesture({count: 2})`，避免与单击手势竞争导致 2in1 上双击不触发；右键先选中再弹出 `bindContextMenu` 自定义菜单（打开 / 在文件管理器中显示 / 重命名… / 复制文件 / 复制完整路径 / 复制文件名），每项先关闭菜单再执行动作；同时保留 `bindMenu` 下拉筛选与排序。`F2`、详情面板「重命名」按钮与右键「重命名…」共用同一 `openRename` 对话框与 `IndexService.renameRecord` 服务。
   - **复制文件策略**：`Ctrl + C`、右键「复制文件」与详情面板「复制文件」均调用 `FileActions.copyFile`——先 `accessSync` 确认文件仍存在且可访问（索引过期时给出明确提示），再经 `PermissionService.toOpenableUri` 生成 `file://docs/...`（或沙箱 `file://<bundle>/...`）并以 `pasteboard.MIMETYPE_TEXT_URI` 写入剪贴板。剪贴板中只有 URI 引用：系统在接收方读取剪贴板时，按复制方对该 URI 的读授权（闪搜经 Picker 持久化授权持有）向粘贴应用临时授予读权限，接收方即可直接读取原文件并发送；不复制文件内容、不产生副本、不占用额外磁盘。`Ctrl + Shift + C` 仍复制完整路径文本；详情面板的复制按钮行按「复制文件 / 复制路径 / 复制文件名」排列，复制文件为强调色。
6. **打开与定位策略**：
   - 文件：`want.action.viewData` + URI + MIME + `FLAG_AUTH_READ_URI_PERMISSION`，由系统匹配默认应用；带 `type` 失败后自动去掉 `type` 重试（部分文件仅按后缀匹配应用）；仍失败则回退为在文件管理器中显示并 toast 说明，避免「双击无反应」；
   - 目录：直接定位（由文件管理器打开）；
   - 定位：优先 `context.openLink('filemanager://openDirectory', { parameters: { fileUri } })`，失败回退显式 `startAbility` 文件管理器并携带 `fileUri`；
   - 不同系统版本文件管理器参数可能有差异，代码已做两层回退与失败 toast，真机需重点验证。
7. **长文本与长路径**：结果行文件名单行省略，单击选中后详情面板展示完整名称（最多 4 行换行）；路径 `friendlyPath` 将 `/storage/Users/currentUser` 缩写为 `~` 但复制得到真实完整路径；详情面板路径支持选中复制（`CopyOptions.LocalDevice` + `WordBreak.BREAK_ALL`）。
8. **状态不打断输入**：异常提示采用顶部非阻断横幅（最多 2 条 + 聚合入口）与 toast，不清空搜索词、不弹模态对话框；设置抽屉内的移除操作使用行内二次确认（“移除”→“确认移除/取消”），避免误删索引位置或误删排除规则触发全量重扫。
9. **空状态引导**：未添加位置时引导添加文件夹；首次全量扫描时显示旋转指示与已发现项数；索引为空时提示刷新或检查设置；无结果时提示语法示例与一键清空搜索和筛选。
10. **视觉与深浅色**：语义色板集中在 `resources/base/element/color.json`（浅色：`#F2F5FB` 背景、`#F7F9FE→#EAF0FA` 背景渐变、`#FFFFFF` 卡片、`#3E63F4` 强调、`#7B5CF5` 次强调、`#4A6CFA→#7C5CF6` 强调渐变、`#ECF1FF` 柔和强调底）与 `resources/dark/element/color.json`（深色：`#0A0E17` 背景、`#0D1320→#090C14` 渐变、`#151C2B` 卡片、`#7C9BFF` / `#B18BFF` 强调、对应低饱和徽标底色与更深的选中渐变），两边各 80 个同名令牌；组件只引用 `Theme.ets` 的 `C_*` 常量，系统切换深浅色时资源限定词自动生效。布局采用「渐变底 + 三层卡片」：左侧 240px 渐变侧栏（品牌、索引范围、底部悬浮卡片）、中间搜索大卡片 + 圆角投影结果列表（选中行渐变 + 左侧指示条）、右侧 376px 详情卡片（渐变主按钮、元信息卡、路径框）。「索引设置 → 外观」可固定浅色/深色或恢复跟随系统，偏好保存在 Preferences。

---

## 9. 构建、运行与测试

### 9.1 命令行构建 HAP（DevEco Studio 26.0.1+ / SDK API 26）

工程已升级到 **API 26**（`build-profile.json5` 中 `"targetSdkVersion": "26.0.1"`、`"compatibleSdkVersion": "26.0.1"`；`minAPIVersion` 编出为 `260001026`），需要 DevEco Studio 26.0.1 及以上（SDK `HarmonyOS 26.0.1`）。

```bash
cd FlashFind
export FF_DEVECO_HOME="$HOME/Applications/DevEco-Studio.app"   # 按实际安装位置修改
export JAVA_HOME="$FF_DEVECO_HOME/Contents/jbr/Contents/Home"
export DEVECO_SDK_HOME="$FF_DEVECO_HOME/Contents/sdk"
export PATH="$JAVA_HOME/bin:$FF_DEVECO_HOME/Contents/tools/node/bin:$FF_DEVECO_HOME/Contents/tools/hvigor/bin:$PATH"
hvigorw --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap \
  --analyze=normal --parallel --incremental --no-daemon
```

- 产物：`entry/build/default/outputs/default/entry-default-unsigned.hap`（`bundleType=app`、`deviceTypes=["2in1"]`、`minAPIVersion=260001026`）。
- 工程不把签名配置写进仓库（`build-profile.json5` 的 `signingConfigs` 为空），`assembleHap` 输出 unsigned HAP：可直接装**模拟器**；真机/鸿蒙 PC 分发见 §11（本地安装 `.app` 用 `scripts/sign-app.sh`，调试白名单 HAP 用 `scripts/sign-hap.sh`）。
- API 26 的版本号写作 `"26.0.1"`，**不要**写旧格式 `"26.0.1(26)"`——否则 hvigor 报 `api version parameter is illegal! Expected format: <major>[.<minor>][.<patch>]`（旧 SDK 的 `"6.1.1(24)"` 写法仅适用于 API ≤ 24）。
- 脚本会自动挑选 SDK API ≥ 26 的 DevEco 安装（本机同时存在旧版 `/Applications/DevEco-Studio.app`（API 24）与新版 `~/Applications/DevEco-Studio.app`（API 26）时优先后者），也可用 `FF_DEVECO_HOME` 指定。
- 也可使用官方 **Command Line Tools 26.0.1+**（Linux / macOS 压缩包，无需 IDE；GitHub Actions 即用此方式）：解压后设 `FF_COMMANDLINE_TOOLS_DIR=/path/to/command-line-tools`（或 `FF_DEVECO_HOME` 指向解压目录）并配置 `JAVA_HOME` 指向 JDK 21，`scripts/_deveco_env.sh` 会自动识别并导出 `HVIGOR` / `DEVECO_SDK_HOME` / 工具 jar 路径，`scripts/sign-app.sh` 等脚本可直接使用。
- 亦可用 DevEco Studio 26 打开工程目录直接 Sync 与运行到 2in1 模拟器/设备（自动签名会自动写入本机配置）。

### 9.2 核心逻辑单元测试

```bash
/Applications/DevEco-Studio.app/Contents/tools/node/bin/node scripts/run-core-tests.mjs
```

- 脚本用 DevEco 自带 TypeScript 将 `entry/src/main/ets/core/*.ets` 转译到 `.core-build/` 后执行。
- 当前结果：**26/26 通过**；含 60k 条记录构建/查询性能冒烟输出。

### 9.3 真机验证清单（建议）

- 首次添加桌面/文档/下载目录：Picker 可拉起、权限持久化成功、首次全量扫描与进度展示正常。
- 重启应用：`activatePermission` 自动激活、无需重新授权即可增量刷新；若手动撤销授权/重装或迁移设备，验证「需授权」横幅与重新授权流程。
- 添加文件夹内新增/删除/重命名文件后按 F5：结果正确；`Shift+F5` 完整重建可捕获目录 mtime 不变的原地修改。
- 打开文件、文件夹、在文件管理器中定位、复制路径/文件名；观察不同系统版本文件管理器定位回退是否生效。
- 复制文件：选中结果按 `Ctrl + C`（或右键「复制文件」、详情面板「复制文件」），到聊天窗口 / 文件管理器中粘贴，确认识别为文件并能发送 / 粘贴；再把磁盘上的源文件删除（不刷新索引）后复制，应提示文件不存在而非静默成功。
- 重命名：结果右键「重命名…」/ `F2` 打开对话框，默认只选中主文件名并保留扩展名；输入合法新名称回车后，磁盘文件、结果列表与详情路径立即更新，重启应用后索引仍显示新名称；同名、空名称、含 `/` 等非法输入被拦截并显示原因；对只读授权位置给出重新授权提示。
- 删除已有根目录或拔除存储介质后启动：验证「不可访问」提示与旧索引仍可搜索。
- 手动破坏 `filesDir/flashfind-index.json`（写入非法 JSON）后启动：验证缓存损坏横幅、`.corrupt-*` 备份文件生成与空索引回退。
- 最大窗口/最小窗口(1024×640)、高 DPI 缩放下三栏与详情面板排版。

---

## 10. 已知限制与可扩展方向

- 增量扫描基于目录 mtime 与直接子项签名，无法发现“目录 mtime 未变但文件内容/文件 mtime 原地变化”的情况，需要 `Shift+F5` 完整重建；可演进为定期后台全量校验或使用系统文件变更通知（若后续版本开放）。
- JSON 快照在数十万级记录下体积与写入耗时偏大，可改为二进制/分片快照，并将写入放到 TaskPool/Worker。
- 暂未支持自定义文件类型规则、索引位置内的多目录选择（2in1 Picker 限制每次 1 个）、结果列表的拖拽/多选操作、文件内容全文检索（需额外权限与独立内容索引，注意隐私与存储成本）。
- 当前仅面向 `2in1`；如需适配手机/平板，可调整 `deviceTypes`、侧栏折叠与详情面板弹出方式，核心逻辑与权限模型可直接复用。
- 重命名依赖授权目录的写入能力：部分系统中文件夹授权允许读写文件内容但拒绝直接 `rename`（返回 `13900012`），此时文件改名回退为同目录复制 + 校验 + 删除原文件，修改时间会变为改名时间；文件夹改名与仅大小写改名在该环境下需到文件管理器中操作。
- 文件关联类型由系统默认应用决定；MIME 表覆盖常见文档/图片/音视频/压缩包，未知类型退回 `application/octet-stream`。
- 复制文件依赖系统剪贴板的 URI 授权机制与接收应用对文件粘贴的支持，且一次仅复制当前选中的单个文件/文件夹（多选批量复制尚未支持）；仅接受文本/图片的输入框可能忽略文件 URI，此时可打开文件或改用「复制完整路径」。

---

## 11. 签名、安装与 GitHub 分发

### 11.1 先明确限制与可行路线

| 机制 | 事实 |
| --- | --- |
| 未签名 HAP | 只能装**模拟器**（模拟器不校验签名）；真机 `hdc install` 会被拒 |
| 调试证书 + 调试 Profile（debug） | 真机 `hdc install` 侧载的标准方式，但 Profile 由华为 AGC 签发，绑定 `bundle-name` 与 **`device-ids` UDID 白名单（最多 100 台）**；不在白名单的设备安装会报「签名证书profile文件中缺少当前设备的udid配置」 |
| 发布证书 + 发布 Profile（release） | 不绑定 UDID，但官方仅允许通过 AppGallery（内部测试 / 上架）分发；直接 `hdc install` 会被系统拒绝，因此不能作为 GitHub 直装包 |
| **Developer ID 证书 + Developer ID Profile（本地安装）** | **鸿蒙 PC 侧载/本地安装专用**：产物是 **`.app`** 安装包，不绑 UDID、不依赖应用市场，可任意渠道分发；系统要求 **HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+）**，用户需在「设置 > 隐私和安全 > 高级」打开「允许来自非应用市场的应用」。证书**受限开放**，需向 `agconnect@huawei.com` 邮件申请；每账号最多 5 个证书、每应用最多 100 个 Profile；**不允许上架华为应用市场** |
| 私钥（`.p12`）与 Profile | 不能提交到仓库：私钥泄露 = 他人可冒名给 `com.longge.flashfind` 签名；调试 Profile 会暴露设备 UDID 白名单 |

因此「让其他鸿蒙设备安装调试」实际有四条路径：

| 方案 | 适用对象 | 对方要做什么 | 你要做什么 |
| --- | --- | --- | --- |
| **A. 自助自动签名**（零维护） | 装有 DevEco Studio、有华为账号的开发者/用户 | 下载 unsigned HAP 或克隆仓库 → DevEco 打开 → 登录华为账号 → 连接设备 → 勾选自动签名 → Run（见 11.3） | 保持工程可编译；Release 附 `*-unsigned.hap` 与说明 |
| **B. UDID 白名单**（≤ 100 台） | 固定的测试者/群友 | 运行 `scripts/device-udid.sh` 把 UDID 发给你；安装 `hdc install -r flashfind-<ver>-signed.hap` | AGC 把 UDID 加入调试设备 → 重新下载 `.p7b` → `scripts/sign-hap.sh` 重签 → 发 Release |
| **C. AppGallery 分发 / 上架** | 面向所有鸿蒙用户 | 从应用市场安装 | AGC 创建应用 → 申请发布证书与发布 Profile → 上传 `.app`（需审核） |
| **D. Developer ID + `.app` 本地安装**（鸿蒙 PC 推荐） | 鸿蒙 PC（HarmonyOS 7.0.0.130 SP9+）用户 | 打开「允许来自非应用市场的应用」开关后双击 `flashfind-<ver>-signed.app` 安装 | 发邮件开通 Developer ID 权限 → 申请 Developer ID 证书 + Profile → `scripts/sign-app.sh` 出签名 `.app` → 上传 GitHub Release（见 11.5） |

### 11.2 本仓库的签名工具链（自用 / 方案 B）

材料全部放在 `signing/`（被 `.gitignore` 排除，仅 `signing/README.md` 入库）：

| 脚本 | 作用 |
| --- | --- |
| `scripts/gen-keys.sh` | 生成项目专属 ECC P-256 密钥库 `signing/flashfind.p12`、证书请求 `signing/flashfind.csr`、凭据 `signing/credentials.txt`（`--force` 可重建） |
| `scripts/device-udid.sh` | 列出当前在线设备的型号、类型与 UDID（复制到 AGC「设备管理」） |
| `scripts/sign-hap.sh` | `hvigorw assembleHap` → `hap-sign-tool sign-app` → `verify-app` 校验 → 可选 `hdc install -r` 并 `aa start`；产物 `dist/flashfind-<ver>-signed.hap` |
| `scripts/sign-app.sh` | 方案 D：`hvigorw assembleHap`（API 26 release）→ 签 HAP → `app_packing_tool.jar --mode installer` 打 `.app` → 签 `.app` → 校验；产物 `dist/flashfind-<ver>-signed.app` |
| `scripts/_deveco_env.sh` | 上述脚本共用：自动挑选 SDK API ≥ 26 的工具链——官方 Command Line Tools（`FF_COMMANDLINE_TOOLS_DIR` 或 `~/command-line-tools`）或 DevEco Studio（`FF_DEVECO_HOME` 或 `~/Applications`、`/Applications`），导出 `HVIGOR` / `JAVA_HOME` / `DEVECO_SDK_HOME` / 工具 jar 路径 |
| `scripts/release.sh` | 构建并整理 `dist/`（unsigned HAP；有调试材料时附 signed HAP；有 Developer ID 材料时附 signed `.app`；`SHA256SUMS`），并打印 `gh release create` 命令 |
| `.github/workflows/release.yml` | **CI 自动构建签名并发布**：推送 `v*` tag（或手动触发）时下载官方 Command Line Tools 26.0.1、导入 Secrets 里的签名材料、构建并签名 `.app`、`verify-app` 校验后创建 GitHub Release（详见 §11.4） |

一次性申请流程（约 5 分钟，需要已登录的华为开发者账号）：

1. `./scripts/gen-keys.sh` → 得到 `signing/flashfind.csr`
2. AGC 创建应用，包名 **`com.longge.flashfind`**；「证书管理」→ 新增**调试证书** → 上传 `flashfind.csr` → 下载保存为 `signing/flashfind.cer`（AGC 下载的文件含 3 级证书链，请整体保留）
3. `./scripts/device-udid.sh` → 在 AGC「设备管理」添加这些 UDID
4. AGC「HAP Provision Profile 管理」→ 添加 → 类型选**调试** → 选证书并勾选设备 → 下载保存为 `signing/flashfind.p7b`
5. `./scripts/sign-hap.sh --install`

```bash
./scripts/sign-hap.sh                 # 仅签名，产物 dist/flashfind-<版本>-signed.hap
./scripts/sign-hap.sh --install       # 签名 + 安装到唯一在线设备 + 启动
./scripts/sign-hap.sh --install --device 127.0.0.1:5555   # 多设备时指定
./scripts/sign-hap.sh --skip-build    # 复用已有 unsigned 产物
```

真机安装常见错误对照：

| 错误 | 原因 | 处理 |
| --- | --- | --- |
| `9568322 ... not trusted app source` / `profile文件中缺少当前设备的udid配置` | 设备不在 Profile 白名单 | 把 UDID 加入 AGC 调试设备，重新下载 `.p7b` 重签 |
| `9568332 install sign info inconsistent` | 设备上已有同包名、不同签名的版本 | `hdc uninstall com.longge.flashfind` 后再装 |
| `Profile cert must a cert chain` | `.cer` 只放了叶子证书 | 使用 AGC 下载的原始 `.cer`（含完整证书链） |
| 安装成功但无法启动/调试 | 用发布证书 + 发布 Profile 签名 | 换调试证书 + 调试 Profile |

### 11.3 方案 A：使用者在 DevEco Studio 里自动签名（给 Release 下载者的指引）

1. 用 DevEco Studio **26.0.1+**（SDK API 26）打开工程根目录（或先 `git clone` 仓库），等待 Sync 完成；
2. 菜单 File → Project Structure → Project → **Signing Configs**，勾选 **Automatically generate signature**，按提示登录华为账号；
3. 连接鸿蒙设备（开启开发者模式 + USB 调试），在设备列表选中它并点 Run。
   DevEco 会自动生成该账号下的调试证书、绑定本机 UDID 的调试 Profile，并把签名配置写回本地 `build-profile.json5`（这份本地改动不要提交）。

不想用 IDE：按 11.2 的 1–4 步用自己的华为账号申请证书与 Profile，然后执行 `./scripts/sign-hap.sh --install`。

### 11.4 GitHub Actions 自动构建带签名的 Release（推荐）

仓库内置 `.github/workflows/release.yml`：**推送 `v*` tag 即在 GitHub 上重新编译、用 Developer ID 签名并创建 GitHub Release**，产物下载即可安装；也可以在 Actions 页手动触发（Run workflow），只构建、校验并上传 workflow artifact，不创建 Release，适合先验证链路。

工作流（`ubuntu-latest`，无需本机安装 DevEco Studio）：

1. 安装 JDK 21，释放磁盘空间；
2. 下载华为官方 **Command Line Tools for HarmonyOS 26.0.1.450（Linux x64）**（内含 hvigorw / SDK API 26 / `hap-sign-tool.jar` / `app_packing_tool.jar`），校验大小与 SHA-256，压缩包用 `actions/cache` 缓存复用；直链可用仓库 Variable `CLT_LINUX_X64_URL` 覆盖；
3. 运行 `node scripts/run-core-tests.mjs`（26 项核心逻辑单测）；
4. 从仓库 Secrets 写出 `signing/flashfind.p12`、`signing/flashfind-developerid.cer`、`signing/flashfind-developerid.p7b`、`signing/credentials.txt`（权限 600，日志不打印内容）；
5. 运行 `./scripts/sign-app.sh`：编译 release HAP → 签名 HAP → 打包 `.app`（`--mode installer`）→ 签名 `.app` → `verify-app` 双重校验；
6. 生成 `SHA256SUMS`，上传 workflow artifact；若由 tag 触发，则创建 Release，附件为 `flashfind-<ver>-signed.app.zip`（内含签名 `.app`；GitHub Release 不允许 `.app` 扩展名附件，故原样 zip 封装）、`flashfind-<ver>-unsigned.hap`、`SHA256SUMS`，并把本次构建信息、实际校验和与解压后 `.app` 的 SHA-256 追加到 Release 说明末尾。

**一次性配置仓库 Secrets**（Settings → Secrets and variables → Actions → New repository secret；本机值来自 `signing/`，该目录不入库）：

| Secret | 内容 | 本机取值（工程根目录执行） |
| --- | --- | --- |
| `SIGNING_P12_B64` | 密钥库 `signing/flashfind.p12` 的 Base64（单行） | `base64 -i signing/flashfind.p12`（Linux 用 `base64 -w0`） |
| `SIGNING_P12_PASSWORD` | `signing/credentials.txt` 的 `STORE_PWD` | 查看该文件 |
| `SIGNING_KEY_ALIAS` | 密钥别名（`flashfind`） | `signing/credentials.txt` 的 `KEY_ALIAS` |
| `SIGNING_KEY_PASSWORD` | `signing/credentials.txt` 的 `KEY_PWD` | 查看该文件 |
| `SIGNING_CERT_B64` | Developer ID 证书链 `signing/flashfind-developerid.cer` 的 Base64 | `base64 -i signing/flashfind-developerid.cer` |
| `SIGNING_PROFILE_B64` | Developer ID Profile `signing/flashfind-developerid.p7b` 的 Base64 | `base64 -i signing/flashfind-developerid.p7b` |

**发布新版本**：

```bash
git tag v1.3.0 && git push origin v1.3.0   # 触发工作流：构建 → 签名 → verify → 创建 Release
gh release view v1.3.0                      # 查看附件与 URL
gh run watch                                # 或实时查看本次 Actions 日志
```

- **附件策略**：`*-signed.app.zip`（解压得 `*-signed.app`）面向鸿蒙 PC 用户（方案 D，开启「允许来自非应用市场的应用」后双击安装）；`*-unsigned.hap` 面向模拟器 / 自助签名（方案 A）；发布说明写明各产物适用系统版本。`SHA256SUMS` 随附件发布，并同步写入 Release 说明末尾（另附解压后 `.app` 的 SHA-256）。GitHub Release 不接受 `.app` 扩展名附件（`HTTP 422: name has a file extension that is not allowed`），因此签名安装包始终以 zip 形式作为 Release 附件，本地产出的原始 `.app` 用于自测与归档。
- **工具链直链维护**：`CLT_URL_DEFAULT` 是华为下载中心 CDN 的长效签名直链（约 10 年有效），工作流用 `CLT_SHA256` / `CLT_SIZE` 强校验；若日后返回 403/404，到华为下载中心复制 Linux(x86) 新链接写入仓库 Variable `CLT_LINUX_X64_URL`（优先于默认值），升级版本时同步更新 `CLT_VERSION` / `CLT_SHA256` / `CLT_SIZE`。
- **安全须知**：签名私钥只应放在仓库 Secrets。Secrets 不会传给 Fork 仓库的 PR，但**任何能向本仓库推送代码或修改工作流的人都可能读取它们**——请保持仓库归个人所有、不要给他人 write 权限，并开启分支保护。`.p12`、`credentials.txt`、`.cer`、`.p7b` 仍被 `.gitignore` 排除，**绝不入库**；一旦泄露，立即在开发者中心吊销 Developer ID 证书、重建密钥并重新申请证书与 Profile。
- **本地等价命令**（不走 CI）：
  ```bash
  ./scripts/release.sh
  gh release create v<ver> dist/flashfind-<ver>-*.* dist/SHA256SUMS \
    --title "闪搜 FlashFind v<ver>" --notes-file docs/release-notes-v<ver>.md
  ```

### 11.5 方案 D：Developer ID + `.app` 本地安装（鸿蒙 PC 推荐）

这是「推到 GitHub，让其他鸿蒙 PC 直接装」的路线：**不绑 UDID、不依赖应用市场、不限设备数量**，产物为 `flashfind-<ver>-signed.app`。

**当前状态（2026-12-24）**

- 应用已在开发者中心创建：**FlashFind 闪搜** / `com.longge.flashfind` / 支持设备 **PC/2in1**；`deviceTypes: ["2in1"]`、API 26 工程配置与 `.app` 打包签名脚本均已就绪。
- Developer ID 权限已开通，证书与 Profile 已签发并下载到 `signing/flashfind-developerid.cer`（含完整证书链）与 `signing/flashfind-developerid.p7b`（有效期至 2027-12-24，不入库）。
- `./scripts/sign-app.sh` 已实测通过 `verify-app` 双重校验；签名材料已配置到 GitHub 仓库 Secrets，推送 `v*` tag 由 `.github/workflows/release.yml` 在 GitHub 上自动构建、签名并发布 Release（见 §11.4）。
- 证书/Profile 轮换或续期后：重新执行 §11.4 的 Secrets 更新（`SIGNING_CERT_B64`、`SIGNING_PROFILE_B64` 等），再重新发布 Release。

**完整步骤**见 [`docs/developer-id-application.md`](docs/developer-id-application.md)（含邮件模板、控制台逐项填写、`.app` 内部结构与常见报错对照）。核心命令：

```bash
./scripts/gen-keys.sh          # 已有 signing/flashfind.p12 与 flashfind.csr 时跳过
# （权限开通后）网页申请 Developer ID 证书 + Profile，分别存为 signing/flashfind-developerid.cer / .p7b
./scripts/sign-app.sh          # 构建 HAP → 签 HAP → 打包 .app → 签 .app → verify
./scripts/release.sh           # 一并整理 dist/ 并写入 SHA256SUMS
```

**给使用者的安装说明**：系统升级到 HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+）→ 设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」→ 从 [Releases](https://github.com/gaowanlong/flashfind/releases) 下载最新版 `flashfind-<版本>-signed.app.zip`（当前 `flashfind-1.4.1-signed.app.zip`）解压得到 `.app` → 双击安装（已装旧版可直接覆盖安装）。注意：Developer ID 签名的包**不允许上架华为应用市场**。

**本仓库实现说明**：官方文档要求在 `build-profile.json5` 的 `buildOption.packOptions` 写 `installerMode: true` 后在 IDE 里执行「编译 APP(s)」。实测 DevEco Studio 26.0.1（hvigor 6.26.22）的 schema 尚未收录该字段（写入会报 `installerMode` 校验失败），因此工程**不写**该字段，改由 `scripts/sign-app.sh` 直接调用同一套 SDK 工具（`hap-sign-tool.jar` + `app_packing_tool.jar --mode installer`）完成等价流程；待后续 DevEco 版本支持后，也可改回 IDE 的「编译 APP(s)」。

---

## 12. 开源许可与版权

| 项目 | 内容 | 所在位置 |
| --- | --- | --- |
| 作者 | Allen Gao <gaowanlong@gmail.com> | `LICENSE`、`oh-package.json5`、`entry/oh-package.json5`、应用内「索引设置 → 关于」 |
| 版权声明 | Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com> | 同上；应用内显示为「© 2026 Allen Gao」 |
| 开源协议 | **MIT License**（全文见 [`LICENSE`](LICENSE)） | 仓库根目录 `LICENSE`；应用内「关于 → MIT License → 查看全文」可展开完整协议（文本可选中复制） |
| 版本号 | `versionName: 1.4.1` / `versionCode: 1040100` | 唯一来源 `AppScope/app.json5`；应用包信息（系统「应用管理」）与应用内「关于」均读取该值，界面通过 `bundleManager.getBundleInfoForSelfSync` 动态获取，不维护第二份版本号 |
| 作者 / 许可元数据 | `author` / `license: MIT` | 根目录与 `entry/` 的 `oh-package.json5` |

- 发版时只需更新 `AppScope/app.json5` 的 `versionName` / `versionCode`，并把 `common/AppInfo.ets` 的 `APP_VERSION_FALLBACK` 同步为新版本（该值仅在预览器等读不到包信息的环境兜底展示，正常安装运行时不会用到）。
- 应用内版权与许可文案集中在 `entry/src/main/ets/common/AppInfo.ets`，修改许可时请同步更新根目录 `LICENSE` 与本节内容，保持三处一致。
- 第三方依赖：当前工程未引入第三方库（`oh-package.json5` 的 `dependencies` / `devDependencies` 为空），无额外许可清单需要分发。
