# 更新日志（Changelog）

本项目遵循 [语义化版本](https://semver.org/lang/zh-CN/)。每个版本的条目即 GitHub Release 说明的来源
（发布说明文件见 `docs/release-notes-v<版本>.md`）。

## [Unreleased]

## [1.4.2] - 2027-01-02

本版本依据 `FlashFind-code-review-2027-01-01.md` 代码评估报告，完成全部可自动化的改进项（P0-1 ~ P0-4、P1-1 ~ P1-10、P2-1、P2-3 ~ P2-6；P2-2 经核实无需改动），共 16 轮迭代，覆盖数据安全、性能与响应性、可维护性、可测试性与质量门槛、可观测性、隐私加固、文案集中与无障碍。以下 17 组条目即本版本全部变更。

### 本版验证

- 核心逻辑与服务层单测：**210/210 通过**（v1.4.1 为 26 项），含 60k / 200k 记录检索、200k×200k 求交、120k Top-K、100k 快照解码、300k 次按键裁决、服务层 `FileSystemScanner` 13 例（经 `core/FsPort` 注入内存 `FakeFs`）等性能与回归用例
- 静态检查：`scripts/lint-sources.mjs` 规则自测 19/19 通过，全仓 59 个 `.ets` 文件与 `module.json5` 0 处违规（7 条规则）
- 构建：API 26 release 构建通过（DevEco Studio 26.0.1 / hvigor）
- 模拟器实测：条目中标注「模拟器端到端」的各轮（P0-1 ~ P0-4、P1-1 ~ P1-4、P1-6 等）已在 HarmonyOS 6.1.1 / API 24 的 2in1 模拟器上实测通过；其余后续轮次（P1-5、P1-8、P1-9 + P2-1、P2-3 + P2-4、P2-5、P1-7 + P2-6、P1-10）以单元测试、静态检查与 API 26 release 构建验证，未重新跑模拟器端到端，新增的时钟边界刷新、扫描器真实文件系统扫描与无障碍朗读需按 `README.md` §9.3 在设备上复核

### 改进（可维护性与无障碍 / 共享文案集中与可点击区域读屏语义，P1-10）

- **新增 `common/Strings.ets`**（共享文案单一来源，15 个 `STR_*` 常量）：`STR_ADD_FOLDER`、`STR_INDEX_SETTINGS`、`STR_REFRESH_INDEX`、`STR_CANCEL`、`STR_CLEAR_ALL`、`STR_REAUTH`、`STR_REBUILD`、`STR_REMOVE`、`STR_CONFIRM_REMOVE`、`STR_COPY_DIAGNOSTICS`、`STR_FULL_VERIFY`、`STR_DIAGNOSTICS_COPIED`、`STR_COPY_PATH_OK`、`STR_COPY_NAME_OK`、`STR_CLIPBOARD_UNAVAILABLE`；`Sidebar` / `EmptyState` / `SettingsPanel` / `RootsSection` / `IssuesSection` 与 `pages/Index.ets`（复制路径 / 复制文件名 / 复制文件失败的 toast）统一引用
- **新增 `core/A11y.ets`**（无障碍语义纯函数，不依赖 ArkUI）：`searchInputA11y(matchPath, scopeName)` / `searchInputDesc()`、`resultRowA11y(record, selected, dayAnchorMs)` / `resultRowDesc(selected)`、`allRootsItemA11y(count, totalCount, active)`、`rootItemA11y(root, active, scanning)` / `rootItemDesc(active)`、`addFolderA11y()`、`rootReauthA11y(name)`、`rootRebuildA11y(name)`、`rootRemoveA11y(name)`、`rootRemoveConfirmA11y(name)`、`rootRemoveCancelA11y(name)`；结果行语义使用 `friendlyPath` 不暴露 `/storage/Users/currentUser`，文件夹不读出大小；根状态读出「需要重新授权 / 不可访问 / 尚未扫描 / N 个文件」并叠加「正在更新索引 / 当前已选中」；移除确认明确「同时删除本地索引缓存」
- **组件接线**：`Sidebar`（全部位置 / 根目录项 / 添加文件夹 / 索引设置含异常计数 / 刷新索引）、`ResultRow`、`SearchHeader`（新增 `@Prop scopeName`，`Index.ets` 传入当前活动根目录名）、`RootsSection`（`SmallButton` 新增 `a11y` 参数，移除确认取消与添加文件夹）、`EmptyState`、`IssuesSection`（全部清除）、`SettingsPanel`（`Chip` 新增 `a11y` 参数，扫描中禁用时 `accessibilityLevel('no')`）统一补充 `.focusable(true)` / `.accessibilityLevel('yes')` / `.accessibilityText(...)` / `.accessibilityDescription(...)`
- 测试：`scripts/run-core-tests.mjs` 新增 4 个用例（用例总数 206 → 210）：搜索框语义、结果行语义（文件 / 文件夹 / 路径缩写 / 选中态）、侧栏索引位置四状态与扫描 / 选中组合及危险操作按钮文案精确断言、`common/Strings.ets` 常量完整性（数量 / 非空 / 无首尾与连续空白 / 无重复 / 关键值）
- 静态检查扫描 59 个 `.ets` 文件 0 处违规；API 26 release 构建通过

### 改进（可测试性与质量门槛 / 服务层扫描器单测 + 静态检查与 CI，P1-7 + P2-6）

- **文件系统端口 `core/FsPort.ets`**（纯接口）：`FsStatInfo(isDirectory, isSymbolicLink, size, mtimeMs)` 与 `FsPort`（`lstat`、`listFile`）；生产适配器 `services/SystemFs.ets` 包装 `@kit.CoreFileKit` 的 `fileIo`（`mtime * 1000` 转毫秒）；`FileSystemScanner` 不再直接 import `@kit.CoreFileKit`，`ScanRequest.fs` / `ScanState.fs` 注入端口，`IndexService.scanRoot` 传入 `new SystemFs()`
- **服务层单测（Node 侧，内存 `FakeFs` 注入 `FsPort`）**：`scripts/run-core-tests.mjs` 新增编译 `services/` 输出（`@kit.*` 导入替换为自动生成的 no-op 桩），新增 13 个 `FileSystemScanner` 用例（用例总数 193 → 206）：全量扫描缓存 / 签名 / 软链接跳过 / 非法名称 / 进度；增量仅子目录变化时父目录跳过且只重列变化目录；新增 / 删除 / 改名 / 整目录删除；仅 touch 目录无 upsert；原地修改兜底（7 天内直接子文件触发重列、超窗口不触发、近期子目录不触发父目录）；子目录不可读 / 子项不可 stat 时保留旧缓存与旧签名并登记权限异常；根目录失效 fatal（权限 / 不再是目录）与子目录失败不 fatal；排除规则（名称 / 绝对路径 / 相对片段）；取消令牌（预取消不访问文件系统、枚举中途取消不输出部分结果）；收录上限 `capped` 与目录深度上限；异常条数上限 40 与汇总条目；1,860 条全量约 130 ms、无变化增量 0 ms（0 次 `listFile`）
- **零依赖静态检查 `scripts/lint-sources.mjs`**：7 条规则 `no-console / no-empty-catch / no-any / no-ts-ignore / no-color-literal / no-network / hilog-in-log-only`，支持 `--self-test`（19 组样例自测）与 `--list-rules`；全仓 57 个 `.ets` 文件 + `module.json5` 当前 0 处违规
- **颜色令牌收口**：`common/Theme.ets` 新增 `C_TRANSPARENT = '#00000000'`，`SearchHeader` / `Sidebar` 中 4 处阴影关闭占位的 `'#00000000'` 改引用 `C_TRANSPARENT`（`no-color-literal` 规则因此可对 `components/`、`pages/` 全面生效）
- **CI 门禁**：`.github/workflows/release.yml` 在单测前新增「静态检查（自测 + 全仓）」步骤，单测步骤更名为「核心逻辑与服务层单元测试（含性能阈值门禁）」；新增 `.github/workflows/ci.yml`（push main / PR）仅运行 Node lint 规则自测 + 全仓检查
- API 26 release 构建通过

### 改进（性能 / 界面时钟按边界刷新，结果行不再随 30 秒时钟重算，P2-5）

- **新增 `core/ClockPolicy.ets`**（纯逻辑，可单测）：`MAX_CLOCK_DELAY_MS = 60000`、`MIN_CLOCK_DELAY_MS = 250`；`startOfLocalDay(nowMs)`（本地日期锚点，非法输入返回 0）、`nextLocalMidnightMs(nowMs)`、`relativeChangeAtMs(ts, nowMs)`（相对时间文案下一次可能变化的时刻：未来 / 刚刚 → `ts + 1 分钟`；分钟 / 小时 / 天桶的下一整单位边界；超过 30 天 → 下一个本地零点；`ts` 非法 → 0）、`nextClockDelayMs(nowMs, timestamps)`（取所有时间戳变化时刻与次日零点的最早者，`+1 ms` 对齐边界后夹在 `[250, 60000]`，`nowMs` 非法返回上限，不修改入参）
- **页面时钟两档拆分**：`Index.ets` 删除固定 30 秒 `setInterval`，改为 `scheduleClock()` 单次 `setTimeout` 链式排程；新增 `@State dayAnchorMs`（当天本地零点）只传给 `ResultList → ResultRow`（prop 更名 `dayAnchorMs`，仅用于 `formatListTime` 的今天 / 昨天 / 同年判定，跨天才变化），`@State nowMs` 只传给真正显示相对时间的 `Sidebar` 与 `SettingsPanel`；待追踪时间戳只包含可见项（侧栏各位置最近扫描时间，设置抽屉打开时加入完整校验时间与异常时间）；根目录 / 异常 / 设置抽屉状态变化时重新排程，页面销毁置 `clockStopped` 并清理定时器（销毁后的保存回调不会重新挂起定时器）
- **移除未使用的 `DetailPanel.nowMs`**（该组件从未读取）
- 测试：`scripts/run-core-tests.mjs` 新增 6 个用例（用例总数 187 → 193）：常量与本地日期边界（跨月 / 跨年 / 闰年 / 非法输入）、`relativeChangeAtMs` 全部区间边界、日期锚点与真实 `now` 的 `formatListTime` 400 组随机等价 / 边界前 1 ms 不变且边界时刻必变 / 30 天阈值、`nextClockDelayMs` 取最早 / +1 对齐 / 上下限夹紧 / 跨天零点 / 不改入参、3,000 组随机对照穷举候选边界的独立参考模型、50,000 次相对变化与 2,000×500 个时间戳排程性能（实测各约 5 ms，阈值 500 ms）
- API 26 release 构建通过

### 改进（可维护性 / 快照版本迁移链与内部对象副本安全，P2-3 + P2-4）

- **快照版本迁移链（P2-3）**：`core/SnapshotSchema.ets` 新增 `SnapshotMigration(fromVersion, apply)`、`SNAPSHOT_MIGRATIONS`（当前 v1 为首版、迁移表为空）与 `migrateSnapshot(raw, targetVersion, steps?)`——版本等于目标直接通过；低于目标按 `fromVersion` 逐级迁移，每步校验输出为对象且 `version === fromVersion + 1`，缺失步骤 / 步骤抛错 / 结果无效 / 版本不符各有明确失败消息；版本缺失、非正整数或高于目标仍返回「索引缓存版本不兼容」（与既有损坏判定兼容）；`SnapshotDecodeResult.migratedFrom` 与 `LoadResult.migratedFrom` 携带来源版本
- **迁移后写回**：`sanitizeSnapshot` 先迁移再做结构校验；`IndexService.runInit` 对 `migratedFrom > 0` 登记 `CACHE_REPAIRED` 异常「索引缓存已从旧版本（vN）自动迁移到当前格式」，触发启动后保存写回新格式
- **内部对象副本安全（P2-4）**：`core/Models.ets` 新增 `cloneIssue(issue)` 深拷贝单条异常；`IndexService.getIssues()` 逐条克隆并按时间倒序返回；`buildSnapshot()` 拷贝 `roots` / `excludes` / `issues` 与 `dirCaches` 数组（`records` 保留只读引用供同步序列化，避免数十万条克隆开销）
- 测试：`scripts/run-core-tests.mjs` 新增 6 个用例（用例总数 181 → 187）：`migrateSnapshot` 版本边界与非法入参、v1→v2→v3 链式迁移（乱序步骤取首个 / 调用顺序 / 不改入参）、缺步骤 / 步骤抛错 / 结果无效 / 步骤版本错误、旧版本快照解码集成 `migratedFrom` 且非法版本按损坏隔离、20,000 次两步迁移性能（实测约 10 ms）、`cloneIssue` 深拷贝与 5,000 条克隆性能（实测约 1 ms）
- API 26 release 构建通过

### 改进（可观测性 / 统一日志与「复制诊断信息」，P1-8）

- **新增 `common/Log.ets`**：`LOG_DOMAIN = 0xF1A5`、`LOG_TAG = 'FlashFind'`、`logInfo / logWarn / logError`（`hilog` 包装，`%{public}s` 输出 `[场景] 细节`，自身异常全部吞掉不影响主流程）
- **路径标识 `core/FileClassifier.pathTag(path)`**：稳定哈希前 8 位（空串返回 `-`），日志只记路径哈希标识、rootId、错误码与系统错误消息，不写完整路径与文件名
- **失败分支日志埋点**：`IndexService`（init 应用快照异常、保存失败、重命名权限拒绝 / 复制回退失败 / 其他改名失败 / 索引更新异常）、`Persistence`（缓存不可读 / 解析损坏 / 同步写入失败）、`FileSystemScanner`（目录列举失败，含 depth 与 pathTag）、`PermissionService`（persistRead / activateRead 每次模式尝试失败）、`FileActions`（文件管理器定位回退失败）
- **新增 `core/Diagnostics.ets`**（纯逻辑，可单测）：`DiagnosticsInput`、`buildDiagnostics(input)`、`DIAGNOSTICS_MAX_ISSUES = 5`、`DIAGNOSTICS_MAX_TEXT = 120`；输出多行文本：版本（空回退「未知」）、生成时间、索引条目 / 文件 / 文件夹 / 三元组键、索引位置状态计数（已就绪 / 需授权 / 不可访问 / 其他）、最近保存（正常 / 失败（消息））、最新最多 5 条异常（`[标签] 时间 根目录名|已移除的位置|全局：消息（详情）`，空白压缩为单行、超长截断为 119 字符 + 省略号）
- **设置抽屉「索引信息」**：新增 `Chip` 按钮样式（`复制诊断信息`、`完整校验全部位置`，扫描中禁用后者）；`SettingsPanel.onCopyDiagnostics` → 页面 `copyDiagnostics()` 生成文本并经 `FileActions.copyText` 写入剪贴板并 toast「已复制诊断信息，可直接粘贴到反馈中」
- 测试：`scripts/run-core-tests.mjs` 新增 7 个用例（用例总数 174 → 181）：`pathTag` 稳定性与不泄露内容、空输入/最小输入行结构、统计千分位与四种根状态计数、保存失败消息压缩截断、最近异常最多 5 条与位置回退文案、120 字符边界、纯函数不改入参 + 2,000 次生成性能（实测约 17 ms，阈值 500 ms）
- API 26 release 构建通过

### 修复与加固（隐私 / 安全 / 可维护性：隔离文件清理、路径段校验与未用接口清理，P1-9 + P2-1）

- **新增 `core/SnapshotRetention.ets`**（纯逻辑，可单测）：`QUARANTINE_PREFIX`、`QuarantineFile(name, mtimeMs)`、`isQuarantineName(name)`（前缀 `flashfind-index.json.corrupt-` 且后缀非空）、`pickQuarantineToDelete(files, keep = 1)`（只考虑隔离文件、按 mtime 从旧到新、NaN 视为最旧、同时间按名称升序、保留最新 keep 份、keep ≤ 0 按 1 处理、不改入参）
- **隔离文件留存清理**：`IndexPersistence.cleanupQuarantine(keep = 1)`（`await fs.listFile` + `statSync` 取 mtime，仅删除前缀匹配的旧隔离文件，失败静默，返回删除数）；`IndexService.runInit` 在加载快照（含损坏隔离）后调用，旧隔离文件不再无限累积，降低含全部文件名 / 路径的敏感元数据留存面
- **路径安全加固**：`core/FileClassifier.ets` 新增 `hasRelativeSegment(path)`（识别 `.` / `..` 段，不误伤 `.hidden` / `file..txt` / `...`）与 `collapsePathSegments(path)`（折叠 `.` / `..`，根以上的 `..` 丢弃，保留绝对/相对性质与反斜杠归一化）；`SnapshotSchema.cleanAbsolutePath` 拒绝含 `.` / `..` 段的根目录、记录与目录缓存路径（计为被剔除条目）；`PermissionService.toOpenableUri` 在拼接 URI 前折叠路径段，`file://` 前缀原样保留
- **未用接口清理（P2-1）**：删除无调用点的 `IndexService.rebuildStructures` / `displayRootName` / `childPath` / `clearGlobalIssues`（及随之未使用的 `normalizeDirPath` 导入）；`SearchIndex.rebuildStructures` 与 `SearchIndex.clear` 仅作测试辅助保留
- 测试：`scripts/run-core-tests.mjs` 新增 7 个用例（用例总数 167 → 174）：隔离前缀识别、保留最新 keep 份与混合列表、入参不被修改、3,000 组随机列表对照独立参考模型、100,000 个文件名筛选性能（实测 1 ms，阈值 500 ms）、`collapsePathSegments` 16 组边界（绝对/相对/根以上/反斜杠/`...`）、`hasRelativeSegment` 12 组边界、快照拒绝 `.` / `..` 路径（记录 / 根目录 / 目录缓存）且合法快照不受影响
- API 26 release 构建通过

### 改进（正确性 / 原地修改兜底策略，P1-5）

- **新增 `core/ScanPolicy.ets`**（纯逻辑，可单测）：`shouldAutoFull(root, nowMs, intervalMs?)`（距上次完整校验 ≥ 24 小时返回 true；缺失记录 / 时钟回拨 / 非法时间返回 false）、`sigMtimeMs(sig)` / `sigName(sig)`（解析目录缓存签名 `name\u0001mtimeMs\u0001size`，畸形返回 0 / 空串）、`dirNeedsFullListing(entry, nowMs, windowMs?)`（旧缓存中存在 7 天内修改过的直接子文件时返回 true；子目录不计、未来时间保守视为近期）、`latestFullScanAt(roots)`、`describeFullScanAge(roots, nowMs)`
- **超期自动完整校验**：`IndexService.scanRoot` 收到增量请求且 `shouldAutoFull` 为真时自动以完整校验执行（`wantFull`，清空旧目录缓存、全量扫描并更新 `lastFullScanAt`），`ScanReport` 新增 `autoFull`；`IndexRoot.lastFullScanAt` 语义与存储不变
- **活跃目录定向重列**：`FileSystemScanner` 的「目录 mtime 未变可跳过」判定先检查 `dirNeedsFullListing(cached, state.nowMs)`，命中则强制重新列举该目录（按签名差异只刷新被原地改写的文件，其余仍跳过）；`ScanState` 新增整轮固定的 `nowMs`
- **界面显眼化**：设置抽屉「索引信息」显示 `describeFullScanAge` 文案并新增「完整校验全部位置」按钮（`onFullRefresh → refreshAll(true)`，扫描中禁用）；索引位置卡片显示「上次完整校验 X 前」；提示文字更新为 24 小时自动完整校验 / 7 天活跃目录重列 / 可手动完整校验
- 测试：`scripts/run-core-tests.mjs` 新增 8 个用例（用例总数 159 → 167）：常量与 Limits 一致、`shouldAutoFull` 间隔边界 / 缺失 / 时钟回拨 / 自定义间隔 / 非法入参、签名解析（正常 / 名称含分隔符 / 8 类畸形）、`dirNeedsFullListing` 窗口边界与非法入参、子目录近期修改不计入与真实场景（2 天 / 8 天）、`describeFullScanAge` 全分支、4,000 组随机输入对照独立参考模型、10×100,001 条签名判定（实测约 90 ms）与 100,000 次签名解析（约 10 ms）性能
- API 26 release 构建通过

### 改进（可维护性 / 页面与设置抽屉拆分，P1-1）

- **新增 `core/Notices.ets`**（纯逻辑，可单测）：`NoticeInput / Notice` 类型与 `findRootName(roots, rootId)`、`deriveNotices(input)`——从根目录、异常、保存状态、额外提示与已忽略 id 派生顶部横幅，顺序固定为 `extraNotices → save_fail → auth_<n> → persist_<n> → unavail_<n> → global_<code>（最多 2 条）→ issues_<n>`，按 rootId 去重、不修改入参；页面 `buildNotices()` 删除，改为 `refreshNotices()` 调纯函数
- **`core/ScanControl.ets` 新增 `describeScanStatus(cancelRequested, progress)`**：统一摘要栏扫描状态文案（取消请求 → 「正在停止更新索引…」；写入阶段 → 「正在更新索引「X」… 写入 x / y 项」；枚举阶段 → 「正在索引「X」… 已发现 N 项」，规模达阈值追加提示），`Index.ets` 原 `scanStatusText()` 改为单行委托
- **新增 `services/IndexController.ets`**：`IndexHost` 回调集合（`onToast / onDataChanged / onSearch / onOpenSettings / onActiveRoot / onScanState`）+ `IndexController`（扫描编排、令牌与取消、进度、根目录/排除/异常流程，`runScan` 的延迟停止与跳过计数逻辑与原页面逐行等价）；`pages/Index.ets` 只保留页面状态、搜索调度、文件动作、快捷键、空状态与委托方法（2038 → 约 1280 行），所有扫描/根目录/排除/异常流程经控制器转发，启动流程与 `refreshFromService` 末尾补充 `refreshNotices()`
- **新增 `components/RenameDialog.ets`**：重命名弹窗改为自持状态组件（输入值/错误/忙碌/复制进度/取消标记、定时聚焦与全选主文件名），经 `renameAction(target, newName, hooks)`、`onRenamed / onClosed / onBusyChange` 与页面交互，UI 与文案和原 `RenameOverlay` 一致；页面只保留 `renameTarget` 与忙碌标记，快捷键守卫条件（`renameTarget !== null`）与点击空白判断不变
- **设置抽屉拆分**：`SettingsPanel.ets`（1008 → 约 300 行）只保留遮罩、抽屉容器、统计格与分区编排；新增 `components/settings/`——`SectionHeader`、`RootsSection`（根目录卡片、移除二次确认、重新授权/重建索引/移除）、`ExcludeSection`（规则增删与移除确认条）、`IssuesSection`（异常列表、保存失败告警、全部清除）、`AppearanceSection`（三选一切换）、`AboutSection`（版本号读取、作者/版权、MIT 协议全文展开），各分区行为与原实现逐项等价
- 测试：`scripts/run-core-tests.mjs` 编译输出改为 `.core-build/core` 与 `.core-build/common`（保持相对导入可解析），新增 14 个用例（用例总数 145 → 159）：空输入与根目录查找、保存失败、重新授权单/多/去重/缺失根目录回退文案、持久化横幅单/多/去重、不可访问根目录与首个非空 error 提取、全局异常上限与空 detail 回退、其余异常聚合与完整 id 顺序、`dismissedIds` 过滤且不改入参、纯函数无副作用（入参 JSON 不变 + 2000 轮交替调用一致）、20,000 组随机输入对照独立参考模型、50,000 条异常派生性能（实测 0 ms，阈值 500 ms）、`describeScanStatus` 取消/空进度/写入/枚举/根名缺失、规模阈值边界（49999 / 50000 / 1234567）与千分位、纯函数不改 progress 与 100,000 次调用性能（实测 7 ms，阈值 500 ms）
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针与种子数据，仓库未加测试代码）：探针全 true——`init.total=0 busy=false`、添加根目录、扫描 4 文件 2 文件夹 0 异常、添加不存在路径得 `unavailable` 根与 `NOT_FOUND` 异常且提示「已添加，但未能持久化授权，重启后需重新授权」、重启加载快照统计一致；界面实测：横幅「「probe9-missing」需要重新授权 / 去授权」与「索引更新发现 1 条异常 / 查看」、列表 6 项；设置抽屉最大化后滚动可见索引位置卡片（已就绪/需授权、`文件 4 · 文件夹 2 · 更新于 刚刚 · 耗时 51 ms`、移除/重新授权/重建索引）、排除规则内置标签、异常与提示条目、外观三选一、索引信息统计、关于（`闪搜 FlashFind v1.4.1`、作者、版权、`MIT License 查看全文` 展开显示全文）；选中结果按 `F2` 弹出重命名弹窗（默认名称与提示一致），输入新名称回车两次后重命名成功、toast 提示且列表与磁盘同步；搜索 `report` 得 2 项，`Esc` 清空；`F5` 刷新后快照 `lastScanAt` 前进

### 改进（可维护性 / 错误码映射与统一阈值收拢）

- **新增 `core/FileErrors.ets`**（纯逻辑，可单测）：集中定义鸿蒙文件系统错误码常量（`201 / 13900012 / 13900001` 权限类、`13900002` 不存在、`13900015` 已存在、`13900027` 只读文件系统、`13900030` 名称过长）与 `PERMISSION_DENIED_CODES`；提供 `errorCodeOf / errorMessageOf`（畸形错误对象安全取值，非数值 / NaN / 缺失一律 `-1` / `''`）、`isPermissionDeniedCode / isPermissionDeniedError / isNotFoundCode / isNotFoundError`、`issueCodeFromNumber / issueCodeForError`（错误 → `PERMISSION_DENIED / NOT_FOUND / IO_ERROR`）、`scanIssueMessage / scanFatalMessage`、`renamePermissionMessage / renameExistsMessage / renameNotFoundMessage / renameNameTooLongMessage / renameReadOnlyMessage / fileMissingMessage`、`messageForRenameError(error, newName)`、`describeRenameFsError(error, fallback)`、`issueCodeLabel` 与 `isIssueWarningCode`
- **扫描器复用统一映射**：`FileSystemScanner` 删除本地重复的 `mapErrorCode / mapErrorCodeFromCode / issueFor / fatalMessageFor / errorCode / errorMessage`，目录读取失败、条目 lstat 失败与根目录 fatal 全部改用 `FileErrors`
- **索引服务收拢重命名与探测判定**：`IndexService` 删除 `describeRenameError / isRenameDenied / describeFsError`，重命名错误文案、复制回退路径错误描述、同名目标提示与 `removeFileQuietly / probePath` 的「不存在」判定统一由 `FileErrors` 提供；权限类提示（重新授权）不再在多处重复拼接
- **文件操作提示统一**：`FileActions` 的缺失文件提示、权限拒绝提示与系统错误详情提取改用 `FileErrors`（权限类拒绝给出「请在「索引设置」中重新授权」指引）；`SettingsPanel` 的异常标签与严重级别改由 `issueCodeLabel / isIssueWarningCode` 决定，不再各自枚举 `IssueCode`
- **新增 `core/Limits.ets`**（统一可调阈值）：`SEARCH_LIMIT = 300`、`MAX_STORED_ISSUES = 80`、`MAX_SCAN_ISSUES = 40`、`MAX_SCAN_DEPTH = 40`、`MAX_SCAN_RECORDS = 300000`、`APPLY_BATCH_RECORDS = 2000`、`COMPACT_BATCH_RECORDS = 4000`、`RENAME_JOURNAL_MAX_AGE_MS = 7 天` 单一来源；`Models.SearchFilters.limit` 默认值与 `SearchIndex` 的 `limit <= 0` 回落改为引用 `SEARCH_LIMIT`（不再硬编码 300），`FileSystemScanner / IndexService / Index.ets` 引用统一常量，`ScanBudget` 只保留预算逻辑
- 测试：`scripts/run-core-tests.mjs` 新增 13 个用例（用例总数 132 → 145）：Limits 常量与模块间一致性（`SearchFilters` 默认上限、`ScanBudget` 不再导出上限）、检索默认上限回落（limit 为 0 / 负数 / NaN 时取 `SEARCH_LIMIT` 且 `total` 精确）、错误码常量与权限码集合、`errorCodeOf / errorMessageOf` 畸形入参表、权限与不存在判定边界、错误 → `IssueCode` 映射与对象/码路径一致性、重命名错误文案全分支（含 13900030 与 `validateNewName` 文案一致）、`describeRenameFsError` 全分支、扫描异常 / fatal 文案、异常标签与警告级别全枚举、纯函数无状态、20,000 组随机错误对象对照参考模型、300,000 轮判定+映射+文案性能
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针，仓库未加测试代码）：探针 31 项全 true —— 真实扫描 326 条记录、`limit=0` 检索返回 300 行且 `total=320`；重命名同名目标提示「同一目录下已存在名为「beta.txt」的项目」且文件不动、非法名称与原记录缺失提示不变、正常重命名后磁盘与索引同步；删除磁盘文件后 `FileActions.copyFile` 提示「文件已不存在，请按 F5 更新索引后重试」；移除索引位置返回 `MutationResult` 成功文案并清空统计；扫描不存在的目录时真实 `lstat` 错误（`No such file or directory`）被映射为 `NOT_FOUND`，根目录变为 `unavailable`，fatal 文案为「索引位置「probe8-missing」不存在或已被移动」，异常标签为「路径不存在」
- 界面实测：325 项索引时摘要栏显示「共索引 325 项 … 仅显示 300 项 · 缩小范围可看到更多」；重启后横幅显示「「probe8-missing」需要重新授权」与「索引位置「probe8-missing」不存在或已被移动」，设置抽屉根目录卡片显示「文件 323 · 文件夹 2 · 耗时 45 ms」，异常列表渲染「权限」「路径不存在」标签

### 改进（体验与健壮性 / 扫描可取消、规模提示与最近耗时）

- **新增扫描取消模块 `core/ScanControl.ets`**（纯逻辑，可单测）：`ScanCancelState(ACTIVE / REQUESTED / HONORED)`、一次性 `ScanCancelToken`（`requestCancel(now?)` 幂等——仅首次返回 true；`abortAtCheckpoint(now?)` 未请求返回 false、请求后首次生效并记录时间、之后持续返回 true；`isRequested / isHonored / state / requestedAt / honoredAt / requestCount / checkpointCount`）、`decideScanCancel(token, phase, now?)`（仅 `ENUMERATING` 阶段调用检查点并返回 `ABORT`；`APPLYING / SAVING` 返回 `CONTINUE` 由调用方延后处理）、`scanCancelledMessage / scanCancelDeferredMessage`、`ScanStopSummary` + `describeScanStop`（批量停止汇总文案）、`LARGE_SCAN_WARN_RECORDS = 50000` + `isLargeScan`
- **扫描循环可中止且不产生部分结果**：`ScanRequest` 新增 `cancel` 令牌；`FileSystemScanner` 在每个目录入口、每个 32 条目 `STAT_CHUNK` 分块前检查取消，命中后立即退出所有递归层；`ScanOutput` 新增 `cancelled`，为 true 时 `upserts / removedPaths / removedPrefixes / cache / issues` 全部为空，调用方不会误应用半截结果
- **服务层取消语义（取消后保留旧索引）**：`scanRoot(rootId, full, hooks, batchToken?, cancel?)`——进入时已请求取消则直接返回 `cancelled=true`（不扫描、不占闸门）；枚举阶段或枚举刚结束写入前取消 → 丢弃结果，**索引、目录快照、根目录计数与时间、异常列表、磁盘快照全部保持更新前的内容且不写盘**，上报 `ScanPhase.CANCELLED` 进度与「已停止更新「X」，索引保持为更新前的内容」；写入阶段才收到取消 → 不中途丢弃已写批次，写完当前根目录并落盘后返回 `cancelled=true, cancelDeferred=true` 与「已停止更新：「X」已完成写入」，由页面停止后续根目录。新增 `ScanPhase.CANCELLED`、`ScanReport.cancelled / cancelDeferred`
- **页面停止按钮与批次停止汇总**：摘要栏右侧固定显示「停止」按钮（固定在右侧，不随左侧进度文字长度移动；扫描中点击后变为「正在停止…」），`stopScan()` 只向本轮令牌请求取消；`runScan` 在根目录循环顶部检查令牌（剩余位置计入「未开始位置数」），结束后用 `describeScanStop` 生成提示（如「已停止更新：已完成 2 个位置，「大目录探针」保持更新前的内容」）；已发现条目达到规模提示阈值时状态文案追加「（条目较多，可随时停止）」，停止请求期间显示「正在停止更新索引…」
- **设置页展示最近扫描耗时**：根目录卡片新增「· 耗时 286 ms / 1.5 s / 1 分 5 秒」；新增 `formatScanDuration(ms)`（<1s 毫秒、<60s 秒保留 1 位小数、≥60s 分秒、≥1h 小时分，非法值 `0 ms`）；设置面板进度标签支持「已停止」
- 测试：`scripts/run-core-tests.mjs` 新增 12 个用例（用例总数 120 → 132）：状态/文案/规模阈值常量、令牌初始状态、请求幂等与首次请求时间、检查点语义（未请求不生效 / 首次生效 / 生效后短路 / 生效时间不被覆盖）、默认时间戳与先生效再请求、多令牌隔离（1000 个令牌半数取消）、`decideScanCancel` 4 种令牌状态 × 6 个阶段全矩阵（null 令牌不经过检查点、仅枚举阶段生效、写入阶段保持 `REQUESTED`、未知阶段不中止）、`describeScanStop` 全部文案分支（含负跳过数按 0、入参不被修改）、随机操作序列 20,000 步逐步对照参考模型、50,000 个令牌独立取消/检查稳定性、300,000 轮令牌请求+检查性能（约 5 ms）、`formatScanDuration` 边界与单位换算
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针与慢速扫描，仓库未加测试代码）：
  - 探针 70 余项全 true：进入前取消（不扫描、`checkpointCount=0`、不占闸门、不生效）；枚举中途取消（令牌生效、检查点 ≥2、`upserts=0`、索引/根目录/异常/磁盘快照逐字节不变、`cancelled` 进度）；枚举结束写入前取消（未进入 `APPLYING`、丢弃已枚举的 6 条记录、旧索引与快照不变）；写入阶段取消（`cancelDeferred=true`、`upserts=6`、根目录计数与时间更新、落盘且另一位置数据保留、最后进度 `CANCELLED`）；批量扫描中取消后 `scanRoot` 对后续位置直接返回取消且不修改该位置、`endScanBatch` 首次 true 重复 false、闸门释放；取消后重新扫描与不传令牌（`cancel=null`）增量扫描均正常
  - 界面实测：首次扫描大目录时摘要栏显示「正在索引「大目录探针」… 已发现 480 项（条目较多，可随时停止）」与右侧固定「停止」按钮；点击后提示「已停止更新：已完成 2 个位置，「大目录探针」保持更新前的内容」，界面回到「共索引 8 项 / 索引已就绪」，大目录卡片保持「文件 0 · 尚未扫描」（未应用任何部分结果）；索引设置中已扫描位置显示「· 耗时 286 ms」「· 耗时 42 ms」

### 改进（健壮性 / 服务层互斥守卫与统一 busy 结果）

- **新增互斥闸门模块 `core/OperationGate.ets`**（纯逻辑，可单测）：`GateKind(FREE / SCAN_BATCH / ROOT_SCAN / MUTATE)`、`GateLease(token, kind, acquiredAt)`、`OperationGate`（`tryAcquire(kind, now?)` / `release(token)` / `isBusy` / `activeKind` / `activeToken` / `activeSince` / `isScanning` / `holds` / `isBatch` / `permitsScan` 与拒绝/无效释放计数）以及 `gateKindLabel` / `gateBusyMessage` / `isAcquirableKind`。单写者租约：任意时刻至多一个持有者，令牌严格递增永不复用；获取失败不改变任何持有状态；只有当前持有者的令牌能释放租约，过期 / 重复 / 伪造令牌的释放一律无效
- **服务层统一守卫**：`IndexService` 用 `OperationGate` 取代原 `scanning` 布尔标志；`init` / `addRoot` / `reauthorizeRoot` / `removeRoot` / `renameRecord` / `addExclude` / `removeExclude` / `clearIssues` / `clearGlobalIssues` 统一在入口取 `MUTATE` 租约并覆盖其中的 `await`（如重命名复制回退全程持锁、权限调用与落盘），被占用时返回 `busy=true` 与统一提示（「正在更新索引，请稍候再试」/「正在执行其他修改操作，请稍候再试」），不再依赖调用方自觉检查
- **跨根目录批量扫描整体持锁**：新增 `beginScanBatch()` / `endScanBatch(token)`；页面 `runScan` 在循环外取批次租约、`finally` 中释放，循环内调用 `scanRoot(rootId, full, hooks, batchToken)` 沿用批次租约，消除「根目录之间服务端未加锁」的窗口；`isScanning()` 在根目录之间保持为 true；未在批次内或令牌已失效的 `scanRoot` 自行获取 `ROOT_SCAN` 租约，被占用时返回 `fatal + busy + errorMessage`
- **统一 busy 结果**：`InitResult / AddRootResult / RenameResult / MutationResult`（`IndexService.ets`）与 `ScanReport / ExcludeChangeResult`（`Models.ets`）新增 `busy` 字段；`removeRoot` 由 `Promise<boolean>` 改为 `Promise<MutationResult(ok, busy, message)>`、`clearIssues / clearGlobalIssues` 返回 `MutationResult`；页面 `removeRootFlow`、`clearIssuesFlow`、`initialize`（处理 `init.busy`）按结果提示，空闲时的业务错误与提示文案保持原语义；空闲协作式重建（`runIdleCompaction`）在任意占用期间自动延后
- 测试：`scripts/run-core-tests.mjs` 新增 12 个用例（用例总数 108 → 120）：类别常量/标签/文案、初始状态与三类租约字段语义、3×3 互斥矩阵、`FREE` 不可获取且不计拒绝、释放归属语义（0 / 负数 / 未来令牌 / 重复释放 / 旧令牌不释放新持有者 / 无效释放无副作用）、批量扫描场景（根目录之间持锁、修改与新批次及无令牌扫描被拒、释放后恢复、单根扫描自行持锁）、过期批次令牌不放行、1000 轮令牌单调递增不复用、随机状态机 50,000 步逐步对照参考模型（获取成功 / 被拒 / 有效释放 / 无效释放四类路径全覆盖 + 计数与不变量）、压力 20,000 轮无泄漏最终回到空闲、租约与闸门状态解耦、300,000 次获取+释放性能（约 5 ms）
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针，仓库未加测试代码）：探针 33 项全 true —— 批次租约持有期间 `addRoot / reauthorizeRoot / removeRoot / renameRecord / addExclude / removeExclude / clearIssues / clearGlobalIssues` 均返回 `busy=true` 且提示非空，第二次 `beginScanBatch` 返回 0，无令牌 `scanRoot` 返回 `fatal + busy`，带批次令牌的 `scanRoot` 正常完成且 `isScanning()` 在根目录之间仍为 true，`endScanBatch` 首次 true、重复 false；独立 `scanRoot` 期间 `renameRecord / removeRoot / beginScanBatch` 被拒；空闲后各修改操作恢复 `busy=false`；过期批次令牌调用 `scanRoot` 自动退化为单根扫描完成；界面 F5 批量刷新（快照 `lastScanAt` 前进、状态回到「索引已就绪」）、F2 重命名（磁盘与索引同步更新且 `savedAt` 更新）、设置内「移除索引位置」确认后界面与快照均清零

### 修复（健壮性 / 数据安全）

- **快照加载不再因单条坏记录卡死启动**：新增纯逻辑模块 `core/SnapshotSchema.ets`，把快照解码与校验从 `Persistence` 中抽出并做两级处理：
  - 顶层损坏（JSON 无法解析、版本不符、`roots / excludes / records / dirCaches` 非数组）→ 整份判损坏，沿用 `*.corrupt-<时间戳>` 隔离并回退空索引；
  - 单条条目非法或重复（字段缺失/类型错误、非法路径、引用不存在的根目录、`names/sigs` 长度不一致等）→ 逐条剔除并计数（`SnapshotData.dropped*`），其余数据继续可用；记录只信任 `path / isDir / size / mtime / rootId`，派生字段由 `makeFileRecord` 重建；根目录被丢弃时其记录、目录快照与异常一并剔除；重复路径保留最后一条
- `IndexService.init()` 应用快照的步骤整体包进 `try/catch`：即使校验通过后仍抛异常，也清空状态、隔离坏文件、从空索引启动并登记 `CACHE_CORRUPTED`，不再让异常冒泡导致每次启动都失败
- 自动修复时保持可用并登记新异常码 `CACHE_REPAIRED`：横幅显示「索引缓存中发现 N 条无效或重复条目，已自动忽略并继续使用其余索引」，设置页异常标签显示「缓存已修复」，本次启动后的保存写回干净快照
- `Persistence.LoadResult` 新增 `droppedEntries`；`IndexPersistence.quarantine()` 改为公开方法供上层在应用快照异常时调用
- 测试：`scripts/run-core-tests.mjs` 新增 12 个用例（用例总数 26 → 38），覆盖完整/空快照、顶层损坏、根目录级联剔除、无效记录逐条过滤、重复路径覆盖、根目录字段默认值、目录快照一致性、排除规则与异常过滤、往返幂等、全字段类型变异矩阵（893 组畸形输入不抛出且结果自洽）、100k 条记录 22.8 MB 快照校验与重建性能（实测约 202 ms）

### 修复（性能 / 持久化写入可靠性）

- **快照写入检查短写并校验落地结果**：新增纯逻辑模块 `core/ChunkWrite.ets`（`writeAllChunks`），UTF-8 字节按 1 MiB 分块循环写入并逐次检查 `fs.writeSync` 返回值——短写继续写完剩余字节，返回 `0 / 负数 / 非整数 / NaN / 越界` 或抛异常立即判失败并反馈已写字节数；写入后 `fsync` 并校验临时文件大小必须等于编码后的字节数，再 `rename` 原子替换。修复原先忽略 `writeSync` 返回值、短写时仍报告成功导致快照被静默截断的问题
- **写入不再阻塞主线程**：新增 `services/SnapshotWriter.ets`（`@Concurrent writeSnapshotTask`），把 UTF-8 编码、分块写入、`fsync`、大小校验与 `rename` 放到 TaskPool 工作线程执行；`IndexPersistence.saveAsync()` 异步返回 `SaveStatus`，TaskPool 提交/执行异常时自动退回当前线程 `saveTextSync()` 按同一套校验流程写入；每次写入使用独立临时名 `*.tmp-<时间戳>-<序号>`，失败清理临时文件
- **合并去抖与在途互斥**：新增纯逻辑状态机 `core/SaveScheduler.ets`（`SAVE_DEBOUNCE_MS = 400`、`SAVE_MAX_WAIT_MS = 3000`），`IndexService` 用 `requestPersist()` 替代原同步 `persist()`：普通修改合并去抖后落盘、连续修改最长等待 3 秒必落盘一次、同一时刻仅一次保存在途；重命名、扫描收尾与页面销毁前改用 `flushSave()` 立即写入并等待结果；新增 `setOnSaveSettled()` 回调让页面在保存结束后刷新「索引未能写入缓存」横幅
- **无变化不再重写快照**：`IndexService.init()` 仅在本次启动确实改变了持久化状态（修复缓存条目、授权激活结果变化、新增异常）时才安排保存；修复原先每次启动无条件整份重写快照，导致首次启动就创建空快照、磁盘异常时无改动也会弹出保存失败横幅的问题
- 测试：`scripts/run-core-tests.mjs` 新增 25 个用例（用例总数 38 → 63）：
  - `ChunkWrite`：单块/恰好整块/跨块分块偏移与内容一致、空数据、3 种短写策略补齐、返回 `0/负数/越界/小数/NaN/Infinity/非数字` 判失败、回调抛异常保留已写字节数、非法总量不调用回调、40 组随机总量×随机短写与 30 组随机注入失败压测、32 MiB 分块（32 次调用）与 4 KiB 短写吞吐
  - `SaveScheduler`：初始与空闲态、单次去抖、连续修改重置去抖、持续修改不超过 3 秒上限、`immediate` 立即保存、保存在途时请求合并与完成后续写、`force` 冲洗、完成后再修改重新起算窗口、20000 步随机请求/虚拟定时器驱动的不变量与饥饿检查（11031 次请求 / 830 次落盘）、100 万次调度循环性能（7 ms）
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针与载荷，仓库未加测试代码）：
  - 全新安装启动：沙箱 `files` 目录为空，不再创建空快照（旧实现会写入 `flashfind-index.json`），界面正常
  - 干净空快照重启：文件逐字节保持不变（`savedAt` 未更新），无写入标记
  - 60,002 条记录（含 1 条非法大小 + 1 条重复路径）快照：自动修复为 60,000 条并写回 19.9 MB（约 19 个 1 MiB 块），`.used-taskpool` 标记出现、无 `.used-fallback` 与 `.tmp-*` 残留，应用存活，界面显示「共索引 60,000 项」与修复横幅
  - 生产路径（无种子钩子）再次重启：快照 `savedAt` 与字节内容保持不变，确认无改动不重写
  - 人为让 TaskPool 任务抛错：`.used-fallback` 标记新出现，快照仍被正确修复写回（5,000 条），回退同步写入有效

### 修复（数据安全 / 重命名回退路径一致性与元数据）

- **重命名回退全程由日志保护，进程中断后可自动恢复**：新增纯逻辑模块 `core/RenameJournal.ets`（`RenamePhase`、`encodeRenameJournal` / `decodeRenameJournal`、`decideRenameRecovery`、`nextCopyChunk`、`copyPercent`）。当系统授权拒绝直接 `rename`（如 `13900012`）而走「复制为新文件 → 校验 → 删除原文件」时，`IndexService` 先把 `{oldPath, newPath, size, mtime, phase}` 原子写入 `filesDir/flashfind-rename-journal.json`（分块写 + `fsync` + `rename`），删除原文件前把阶段改为 `deleting_old`，完成后清除条目。`init()` 启动时逐条恢复：
  - 未提交的副本（原文件仍在）→ 删除副本、保留原文件，索引不变；
  - 原文件已删且新文件存在 → 视为完成，索引迁移到新路径并采用磁盘真实大小 / 修改时间；
  - 无法判定（原文件与副本并存但大小不一致等）或目录暂不可访问 → 不改动任何文件，交由刷新扫描核对（目录不可访问超过 7 天的日志自动放弃）
  恢复结果经 `InitResult.recoveredRenames` 返回，并登记新的全局异常 `RENAME_RECOVERED`（设置页标签「重命名已恢复」），顶部横幅汇总「完成 / 回滚 / 待重试」数量
- **副本真实元数据写回索引**：回退复制产生的新文件具有新的修改时间，`applyRenameToIndex` 支持传入副本的 `size / mtime`，重命名成功后索引与磁盘一致（不再沿用旧 mtime 导致排序、时间筛选和「修改时间」列失准）；直接 `rename` 路径行为不变
- **流式复制、进度与取消**：回退路径不再调用不可观测的 `fs.copyFile`，改为 1 MiB 分块读取 + 循环补齐短写 + `fsync`，每块让出事件循环并通过 `RenameCopyHooks`（`onCopyStart / onCopyProgress / isCancelled`）报告进度与响应取消；复制后核对副本大小等于原文件且复制期间原文件未被修改；取消或失败自动删除未完成副本并保留原文件（「已取消重命名，原文件未改动」）
- **回滚失败不再静默**：副本清理失败时保留日志供下次启动重试，并在提示中明确给出需手动删除的副本路径（例如「原文件未改动，但未能自动清理新建的副本，请手动删除：…」）
- **重命名弹窗显示复制进度并可取消**：进入复制回退后弹窗展示进度条、「系统授权不支持直接改名，正在复制为新文件 N%（已复制 / 总量）」与「取消复制」按钮；成功时提示「已复制为新文件，修改时间已更新」；重命名结果新增 `RenameResult.usedCopyFallback`
- **修复重命名与扫描收尾可能不写盘**：`IndexService` 新增 `persistNow()`（先 `requestPersist(true)` 标记 dirty 再 `flushSave()`），`renameRecord` 与 `scanRoot` 的收尾保存改走它。此前只调用 `flushSave()`，若当时没有其他未落盘的修改（dirty 为 false）会直接返回，导致重命名后的索引没有写入快照、重启后回退为旧名称（模拟器端到端复现并验证修复）
- 测试：`scripts/run-core-tests.mjs` 新增 12 个用例（用例总数 63 → 75）：日志编码/解码往返与整体损坏容错、条目级过滤（缺字段/跨目录/非法阶段/非法尺寸等 24 种畸形输入）、同 `oldPath` 保留最后一条与 `newPath` 冲突丢弃后来者、不可变操作与克隆、上限 32 条、恢复判定完整矩阵（两种阶段 × 文件存在性 × 大小，含 0 字节文件）、6 个崩溃点 × 6 种文件大小的状态模拟、2000 轮随机崩溃压力、32 条 × 10,000 轮编解码与判定性能（约 0.6 s）、`nextCopyChunk` 分块规划（含 0 / 整块 / 多块余数累计守恒）、`copyPercent` 边界与单调性
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针与强制回退开关，仓库未加测试代码）：
  - 自动探针 40 项检查全部通过：启动恢复（回滚未提交副本 + 完成迁移并采用真实 mtime）、复制取消（原文件保留、副本删除、提示文案）、5 MB+123 字节文件强制走复制回退成功（内容校验和一致、进度单调到 100%、旧路径消失、副本真实大小与 mtime 写入索引）、清理后落盘快照包含新记录且旧记录移除、日志清空
  - 界面实测：`F2` 打开弹窗输入新名称 → 复制中显示进度条与「取消复制」→ 点击取消后弹窗保留并提示「已取消重命名，原文件未改动」→ 再次提交复制成功、列表与详情更新为 `ui-renamed.bin`、快照记录 mtime 与磁盘 `stat` 一致、日志文件清空

### 改进（体验 / 键盘事件路由与模态守卫）

- **新增键盘事件路由模块 `core/KeyRouting.ets`**（纯函数，可单测）：`KeyToken / KeySource / KeyAction`、`KeyInput`、`KeyContext`、`routeKey(input, ctx)`、`shouldConsume(action)`。裁决顺序：非按下事件不处理 → 重命名弹窗仅 `Esc` 关闭、其余 `PASS_THROUGH` 交还输入框 → 设置抽屉仅 `Esc` 关闭、其余 `SWALLOW` 拦截不动作 → 搜索框来源且存在文本选区时 `Ctrl+C / Ctrl+Shift+C` 留给文本复制 → 主界面快捷键（`Ctrl+K`、`F5`、`Esc` 清空搜索 → 取消选中、`F2`、上下方向键、`Enter / Ctrl+Enter`、`Ctrl+C / Ctrl+Shift+C`）
- **修复弹窗打开时快捷键穿透**：此前 `Ctrl+K` 与 `F5` 在模态判断之前处理——重命名弹窗打开时按 `F5` 会启动扫描（随后确认改名被拒），按 `Ctrl+K` 会把焦点移到背后的搜索框；设置抽屉打开时 `Ctrl+K` / `F5` 也会穿透。现在两者均被模态守卫拦截，重命名弹窗内 `Ctrl+C` 不再复制背后选中的文件；`Esc` 关闭设置抽屉后同时把焦点归还搜索框；`Esc` 清空搜索时同步取消尚在去抖等待中的搜索定时器
- **修复搜索框内 `Ctrl+C` 误复制文件**：`SearchHeader` 改为通过 `onTextSelectionChange` / `onChange` / `onBlur` 实时上报搜索框是否存在非空文本选区，并按「来源=搜索框」调用页面 `handleKey`。存在文本选区时 `Ctrl+C / Ctrl+Shift+C` 透传为文本复制；不存在选区时（输入查询词后用方向键选结果、焦点仍在搜索框的主流程）仍按全局快捷键复制选中文件 / 路径，不破坏原有键盘工作流
- **页面接线**：`Index.ets` 的 `handleKey(event, source)` 只负责把 `routeKey` 的裁决经 `applyKeyAction` 落到页面状态（`NONE` 不消费；其余动作含 `PASS_THROUGH` / `SWALLOW` 均消费并 `stopPropagation`）；根容器来源为 `GLOBAL`，搜索框来源为 `TEXT_INPUT`
- 测试：`scripts/run-core-tests.mjs` 新增 16 个用例（用例总数 92 → 108）：默认构造与 `shouldConsume` 约定、非按下事件全组合不处理、重命名弹窗全组合矩阵（576 组，仅 `Esc` 关闭、其余绝不产生主界面动作，含旧实现中 F5 / Ctrl+K / Ctrl+C 穿透回归断言与 `Ctrl+Esc` 边界）、设置抽屉全组合矩阵（576 组，仅 `Esc` 关闭、其余 `SWALLOW`）、重命名优先于设置抽屉、搜索框文本选区分流（有选区透传 / 无选区回退复制文件 / 全局来源）、`Ctrl+K` 任意来源、`F5` 与修饰键边界、`Esc` 优先级链、`F2` 仅选中且无 `Ctrl`、方向键导航、`Enter / Ctrl+Enter / 选中第一项`、无关按键不消费、全组合笛卡尔积（576 组）+ 5000 组随机不变量、纯函数无副作用（交替上下文 5000 轮 + 重复裁决一致 + 入参不被修改）、300,000 次裁决性能（约 4 ms）
- 模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针，仓库未加测试代码）：选中结果在搜索框聚焦（无文本选区）按 `Ctrl+C` 正常出现「已复制文件…」提示；搜索框内用 `Shift + ←` 选中查询文字后按 `Ctrl+C` 不再出现文件复制提示，`Esc` 清空后 `Ctrl+V` 粘贴出文本 `report`（确认剪贴板为文本而非文件）；重命名弹窗打开时按 `F5` 快照 `savedAt / lastScanAt` 不变且弹窗保持、按 `Ctrl+K` 后输入字符仍进入重命名输入框（搜索框值与结果数不变）；设置抽屉打开时按 `F5` 不触发扫描、按 `Ctrl+K` 抽屉保持打开，`Esc` 后正常关闭并聚焦搜索框

### 改进（性能与响应性 / 搜索与索引应用移出 UI 线程）

- **多词倒排求交**：新增纯逻辑模块 `core/PostingOps.ets`（`intersectTwo` / `intersectAll`）。`SearchIndex` 的候选选择不再只取「某一个词的最短 posting」，而是对每个长度 ≥ 3 的正向文本词，先对其全部三元组 posting 求交，再对多个词的交集按长度从短到长依次求交；读取 posting 时顺带原地剔除已删除（墓碑）记录 id，避免重复结果。任一必需词无 posting 时直接返回空结果
- **有界 Top-K 取代全量排序**：新增 `core/TopK.ets`（`TopKCollector` / `RankedItem`）。检索不再收集全部命中数组再整体排序，而是用小顶堆保留排序列前 `limit` 项（默认 300），比较次数由 O(n log n) 降为 O(n log K)；堆内比较同分时按入队序号决胜，与稳定全量排序结果逐项一致；`total` 仍为过滤后的精确总数，界面「共 N 项 / 仅显示 300 项」语义不变
- **协作式检索与界面防抖竞态**：`SearchIndex.searchCooperative(request, control)` 与同步 `search` 共用同一检索上下文，每处理 `chunkSize`（默认 20,000）个候选让出一次事件循环并检查 `shouldCancel`，取消即返回 `null`；`IndexService.searchAsync(request, shouldCancel)` 接入 `yieldToUi`。`pages/Index.ets` 按索引规模分流：≤ 4,000 条同步出结果，超过后异步检索，并用递增 `searchSeq` 丢弃过期结果；协作式检索期间候选 id 做快照、禁止 `compact` 重排 id，避免让出期间增删记录造成结果错位/重复
- **扫描结果分批写入 + 空闲协作式重建**：`scanRoot` 在应用阶段改为 `beginBulk` → `applyRemovals` / 每批 2,000 条 `addRecordsBatch` → `endBulk(true)`，批次之间让出事件循环并通过 `ScanPhase.APPLYING` 的 `applied / applyTotal` 更新进度，界面状态栏显示「正在更新索引「X」… 写入 x / y 项」。新增 `SearchIndex.compactCooperative` 与 `IndexService.scheduleIdleCompaction`：墓碑达到阈值时不再在扫描/检索/重命名路径同步重建，而是在空闲时分批重建新结构，过程中旧结构继续可查，若期间索引被修改则放弃本次重建并稍后重试
- **扫描条目上限保护**：新增 `core/ScanBudget.ets`（`MAX_SCAN_RECORDS = 300000`、`ScanBudget`）。`FileSystemScanner` 达到上限后停止收录并登记 `SCAN_LIMIT` 异常（「索引条目已达上限…」），避免误选整盘/主目录导致索引与快照体积失控；`ScanRequest` 新增 `maxRecords` 可覆盖上限
- **测试**：`scripts/run-core-tests.mjs` 新增 17 个用例（用例总数 75 → 92，并支持异步用例）：`TopKCollector` 边界与与全量稳定排序的随机逐项对照（80 轮 × 5 比较器）、120,000 项 × limit 300 性能（约 62 ms）；`intersectTwo / intersectAll` 边界、不修改入参、600 轮随机性质测试、200k × 200k 求交性能（约 23 ms）；`ScanBudget` 边界与 500 轮随机不变量；多词倒排求交结果与强制全量扫描逐项一致（11 组查询）、Top-K 截断与全量排序前 K 对照（5 种排序 × 两方向）、墓碑剔除与同路径重建无重复；协作式检索与同步结果一致（多 chunkSize）、取消语义、让出期间并发增删（含 3,500 条删除触发 compact 阈值但 id 不重排）、`compactCooperative` 正常/并发/被修改放弃/无需清理；批量应用与 `applyDelta` 等价、越界与 rootId 过滤、`beginBulk/endBulk(suppressCompact)`；200k 记录多词查询（单次约 10–14 ms）与协作式检索（空查询 10 次让出、单次约 14 ms）性能
- **模拟器端到端（HarmonyOS 6.1.1 / API 24，临时副本注入探针，仓库未加测试代码）**：24 项检查全部通过——实际创建 5,000 个文件并扫描（5,010 条含目录，耗时约 0.5 s），应用阶段 4 次分批进度事件且 `applied` 单调到达 5,010、`applyTotal` 一致，快照写盘成功；`report` 命中 1,667 条截断为 300、多词 `report doc` 同为 1,667、空查询 5,010、`zzz` 为 0，异步与同步结果逐条一致；取消检索返回 `null`；`maxRecords=1200` 时 `capped=true`、仅产出 1,200 条并登记 `SCAN_LIMIT`；批量删除 3,006 条后墓碑保留、`needsCompact=true`，空闲协作式重建完成后墓碑归零且存活 2,004 条不变。界面实测：状态栏「共索引 5,010 项」、空查询走异步路径显示 300 项，输入 `report` 后显示「找到 1,667 个匹配项 · 5.0 ms · 仅显示 300 项」并高亮命中

## [1.4.1] - 2026-12-28

### 新增

- 新增仓库根目录 `LICENSE`：**MIT License**，版权声明 `Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com>`
- 应用内新增「索引设置 → 关于」区块：
  - 展示应用名「闪搜 FlashFind」与版本号徽标（运行时通过 `bundleManager.getBundleInfoForSelfSync` 读取 `AppScope/app.json5` 的 `versionName`，不维护第二份版本号；读取失败时回退内置值）
  - 展示作者 `Allen Gao <gaowanlong@gmail.com>`、版权 `© 2026 Allen Gao`、开源协议 `MIT License`
  - 「查看全文 / 收起协议」可展开或收起 MIT 协议全文，作者、版权与协议文本均支持选中复制
- 新增 `common/AppInfo.ets`：集中维护应用名、标语、版本兜底值、作者、版权与 MIT 协议全文，界面与 `LICENSE` 保持一致
- `oh-package.json5` 与 `entry/oh-package.json5` 补充 `author: "Allen Gao <gaowanlong@gmail.com>"` 与 `license: "MIT"`
- README 新增「12. 开源许可与版权」章节（作者 / 版权 / 协议 / 版本号位置与各落点清单），顶部信息列表同步补充版本、作者与协议

## [1.4.0] - 2026-12-24

### 新增

**结果右键重命名（真实改名 + 索引同步）**

- 右键结果行菜单新增「重命名…」（快捷键提示 `F2`）；选中结果后按 `F2` 或点击详情面板顶部「重命名」按钮同样可打开重命名对话框
- 新增模态重命名对话框：显示所在位置与原名、输入框自动聚焦并**默认选中主文件名（保留扩展名）**，随时展示实时规则校验错误；`Enter` 确认、`Esc` 取消、`点击遮罩` 取消，提交期间防重复触发
- 新增 `core/RenameRules.ets`（纯逻辑，可单测）：UTF-8 字节长度（不依赖 TextEncoder，手写代理对计数）、名称合法性校验（非空/非全空白/首尾空白/未变化/`.`、`..`/含 `/` 或 `\`/控制字符/超过 255 字节）与默认选区计算（文件选主文件名不选扩展名，文件夹与隐藏文件全选）
- 新增 `IndexService.renameRecord`：校验名称、阻止被重命名文件夹包含已添加索引位置、同目录重名预检（仅大小写变化时跳过）、真实改名后同步内存索引与目录快照（文件重建记录并更新分类/扩展名/高亮键；文件夹整棵子树迁移路径并把 `dirCaches` key/path 一并迁移；移除父目录快照使下次增量扫描刷新），最后 `persist()` 原子落盘并刷新列表与选中详情
- 权限模型升级为**读写优先**：`PermissionService` 优先持久化/激活 `READ_MODE | WRITE_MODE`，失败逐级降级为只读；`IndexRoot.writable` / `PermissionOutcome.writable` 记录写入能力，只读授权时在打开重命名前即提示到「索引设置 → 重新授权」
- **改名回退策略**：部分设备（实测 HarmonyOS 6.1.1 / API 24 模拟器）文件夹授权允许读写/创建/删除文件内容，但 `fs.renameSync` 仍返回 `13900012 Permission denied`。此时文件改名自动回退为「同目录复制新名称 → 校验文件大小一致 → 删除原文件」，删除失败自动回滚新文件；仅大小写变化与文件夹不走回退并给出明确提示（请在文件管理器中操作）
- 错误码映射为可操作的中文提示：无权限（重新授权）、源文件不存在（F5 刷新）、同名冲突、名称过长、只读文件系统；索引更新异常时优先保证真实文件已改名成功并提示 `F5` 恢复一致
- 更新 `SearchIndex.getRecord(path)` 按路径读取存活记录；`reauthorizeRoot` / `addRoot` / `init` 同步维护 `writable`
- 权限与文案：设置面板授权状态区分「读写授权已持久化（支持搜索与重命名）」与「只读授权已持久化；重命名需点重新授权」；空状态说明改为「文件保留在原位置，支持搜索、打开与在结果中直接重命名」

**整体界面视觉升级（浅色 / 深色双主题）**

- 重写浅色与深色语义色板（各 80 个同名令牌）：蓝紫渐变体系、分层背景渐变、卡片阴影、浮层阴影、选中行渐变、强调色渐变、遮罩与边框细化；`Theme.ets` 同步新增 `C_*` 常量（`C_BG_GRAD_*`、`C_SIDEBAR_GRAD_*`、`C_SELECTED_GRAD_*`、`C_ACCENT_2/GRAD_*`、`C_SHADOW_CARD/FLOAT` 等），组件继续零颜色字面量
- 主窗口：背景改为 145° 蓝紫渐变；侧栏改为 180° 渐变 + 右侧细描边，品牌图标/字标重做，索引入口与「添加文件夹」按钮卡片化，底部设置/刷新/健康状态合并为一张悬浮白卡片
- 搜索头：整合为一张圆角大卡片，搜索图标底座随聚焦变色，新增可点击清除按钮 / `Ctrl K` 键帽提示；范围切换改为分段控件，筛选与排序 chip 统一圆角与激活描边/底色
- 结果列表：卡片化圆角 + 投影，行高 60；选中行使用水平渐变叠层 + 左侧渐变指示条，悬停态独立；徽标 34×34 圆角 10，目录/时间/大小列对齐；右键菜单新增「重命名…」项
- 详情面板：整体卡片化（圆角 20 + 投影），顶部「重命名」快捷按钮；文件身份卡 + 类型胶囊；「打开」改为蓝紫渐变主按钮并配阴影；元信息卡、完整路径框、底部提示卡重排；快捷键列表新增 `F2 重命名选中项`
- 修复详情面板在列表切换选中项时不刷新的问题：`record` 改为 `@Link` 绑定，并以路径 / 修改时间 / 大小 / 根目录名为键重建详情子树，规避 `@Builder` 按值传参不更新

### 改进

- 重命名时输入框选区的焦点时序调整（先请求焦点、延时设置选区），确保默认只选中主文件名而非整段追加
- 搜索头筛选栏改为可换行的 `Flex` 并收紧芯片内边距与字号：修复窗口较窄时「不限大小」与排序「最近修改」互相挤压重叠的问题，默认窗口内保持单行，更窄或标签变长时自动换行
- 结果列表「修改时间 / 大小」列宽由 118 / 72 收窄为 96 / 60，常见长文件名（如 `会议纪要-2026-12-18.docx`）可完整显示
- 应用商店截图 `docs/store/screenshots/` 更新为新界面（4 张重拍），并新增 `05-rename.png` 展示重命名对话框
- `scripts/run-core-tests.mjs` 新增重命名规则与 `SearchIndex.getRecord` 用例，共 26 项全部通过
- 新增 `resources/base/media/ic_edit.svg` 编辑图标

### 已知限制

- 在系统拒绝直接 `rename` 的设备上，文件改名采用复制 + 删除回退：文件修改时间会更新为改名时间，超大文件改名耗时取决于复制速度；仅大小写变化与文件夹重命名在该环境下不受支持（需在文件管理器中操作；支持原生 rename 的设备不受此限）
- 保存的授权仍以读写为主，`CREATE/DELETE/RENAME` 模式按系统文档仅支持临时授权，不作为持久化权限申请

## [1.3.0] - 2026-12-24

### 改进

**空格分隔多关键词（AND）更明确、更稳健**

- 搜索框直接提示多关键词用法：文件名范围占位符改为「搜索文件名，空格分隔多个关键词同时匹配」，路径范围同步更新；右侧详情「搜索语法」新增示例 `年度 报告` →「空格分隔多个关键词，需同时包含（与顺序无关）」
- 分词规则统一为任意空白字符：半角空格、全角空格（U+3000）、Tab、换行，以及输入法/粘贴常见的不换行空格（U+00A0）与 BOM，避免复制关键词后带特殊空白导致搜不到
- 语义保持不变并补充回归测试：空格分隔的多个普通词在文件名模式下要求**全部出现在文件名中**（顺序无关，如 `2026 年度` 可命中 `2026年度总结.xlsx`、`年度报告2026.pdf`）；可与非否定词、否定词（`-draft`）、`ext:` / `kind:` / `size:` / `date:` 子句及界面筛选任意组合；引号内的空格仍视为字面短语（`"annual report"` 不做拆分）；路径范围下每个词匹配完整路径
- `scripts/run-core-tests.mjs` 新增「空格分隔多关键词」用例（顺序无关、多空格、Tab、全角空格、不换行空格、三词以上、组合否定与筛选、路径范围、高亮），22 项全部通过

## [1.2.0] - 2026-12-24

### 新增

**复制文件到剪贴板（可直接粘贴发送）**

- 新增 `FileActions.copyFile`：先 `fileIo.accessSync` 确认文件仍存在且可访问（索引过期时给出明确提示），再通过 `PermissionService.toOpenableUri` 生成文件 URI（公共目录 `file://docs/storage/...`，沙箱 `file://<bundle>/...`），以 `pasteboard.MIMETYPE_TEXT_URI` 写入系统剪贴板；剪贴板只保存 URI 引用，不复制文件内容、不产生副本
- 系统在粘贴应用读取剪贴板时，依据复制方对该 URI 的读授权（闪搜经 Picker 持久化授权持有）临时授予读权限，接收方（聊天窗口、文件管理器等）可直接读取原文件并发送或粘贴
- 详情面板新增「复制文件」按钮（强调色，与「复制路径」「复制文件名」并排；文件夹显示「复制文件夹」）
- 结果行右键菜单新增「复制文件」「复制文件名」，「复制完整路径」快捷键提示更新为 `Ctrl + Shift + C`
- 快捷键调整：`Ctrl + C` 复制选中文件 / 文件夹本身，`Ctrl + Shift + C` 复制完整路径；空状态快捷键提示与详情面板图标按钮同步更新
- 复制成功 toast 提示「已复制文件「名称」，可粘贴发送」；文件不存在、无权限、剪贴板不可用均给出具体原因

## [1.1.0] - 2026-12-24

### 新增

**深色模式**

- 新增语义色板：`resources/base/element/color.json`（浅色）与 `resources/dark/element/color.json`（深色），68 个同名语义令牌（背景/容器/描边/文本层级/强调色/状态色/遮罩阴影/文件类型徽标）
- 全部组件与页面移除颜色字面量，统一引用 `common/Theme.ets` 的 `C_*` 资源常量；`kindBadgeBackground/kindBadgeColor` 从 `core/Formatters.ets` 迁至 `Theme.ets` 的 `kindBadgeBg/kindBadgeFg`（返回 `Resource`）
- 默认跟随系统深浅色（`EntryAbility` 在页面加载后调用 `ApplicationContext.setColorMode`）；「索引设置 → 外观」新增 跟随系统 / 浅色 / 深色 手动切换，切换即时生效并持久化到 Preferences（`services/AppearanceService.ets`）
- 启动窗口背景 `start_window_background` 增加深色值；深色下提亮强调色/状态色、适配徽标底色、浮层遮罩与阴影

**双击打开与打开动作增强**

- `ResultRow` 双击打开改为在 `onClick` 内按「同一行两次点击间隔 ≤ 400ms」判定，移除与单击冲突的 `TapGesture({ count: 2 })`，单击选中零延迟、2in1 鼠标/触控板双击稳定触发；右键菜单「打开」提示更新为「双击 / Enter」
- `FileActions.open` 扩充常见扩展名 MIME 映射（文档/图片/视频/音频/压缩包/源码等 80+）；带 `type` 的 `viewData` 失败后自动不带 `type` 重试；仍失败则回退到文件管理器并 toast 说明，不再出现「双击无反应」

### 修复

- 修复结果行单击与双击手势竞争导致双击常不触发的问题
- 修复设置面板异常标签背景用颜色值相等比较的问题（改为按异常码选择语义色 `issueBg`）

## [1.0.0] - 2026-12-24

首个正式版本：面向 HarmonyOS PC（2in1 / 桌面形态）的本地文件快速搜索工具，交互参考 Everything。

### 新增

**索引与增量更新**

- 通过系统 Picker 授权文件夹，首次全量扫描建立本地索引，索引数据保存在应用沙箱内
- `F5` 增量刷新（基于目录 mtime 与快照签名，跳过未变更目录）；`Shift + F5` 完整重建
- 排除规则：内置 `.git`、`node_modules`、`__pycache__`、`$RECYCLE.BIN` 等；支持目录名（任意层级同名）、绝对路径前缀、含 `/` 的相对路径片段；规则可增删，删除排除项后自动全量重扫
- 单目录 I/O 异常逐条登记并汇总提示，不中断整次扫描

**即时搜索与查询语法**

- 输入 110ms 防抖即时搜索，支持「文件名 / 路径」两种搜索范围
- 相关度评分排序与命中片段高亮
- 查询语法：普通词、引号短语、`-否定`、`name:`、`path:`、`ext:`、`kind:`、`size:`、`date:`、`after:`、`before:`；非法值降级为普通词并在界面提示

**筛选与排序**

- 类型筛选：文件夹 / 文档 / 图片 / 视频 / 音频 / 压缩包 / 代码 / 应用 / 其他
- 修改时间筛选：今天 / 近 7 天 / 近 30 天 / 今年
- 大小筛选：< 1MB / 1–100MB / 100MB–1GB / > 1GB
- 索引位置筛选
- 排序：相关度、名称、修改时间、大小、类型；表头与下拉均可切换，重复点选切换升降序

**结果操作与桌面交互**

- 打开文件 / 文件夹（文件夹交给系统文件管理器）、在文件管理器中定位、复制完整路径、复制文件名、右键菜单
- 三栏式桌面布局（侧栏索引范围 + 结果列表 + 右侧详情），窗口最小尺寸 1024 × 640
- `LazyForEach` 虚拟列表
- 完整键盘操作：`Ctrl+K` 聚焦搜索框、`↑/↓` 切换选中、`Enter` 打开、`Ctrl+Enter` 定位、`Ctrl+C` 复制路径、`Esc` 逐级关闭 / 清空 / 取消选中、`F5` 增量刷新、`Shift+F5` 重建索引

**异常与提示**

- 授权失效 / 仅会话有效 / 目录不可访问时的页面横幅提示
- 缓存损坏自动隔离并回退重建
- 索引写入失败提示、查询语法纠错提示、空状态引导

**签名与分发（鸿蒙 PC 本地安装）**

- 新增 `scripts/sign-app.sh`：构建未签名 HAP → 用 Developer ID 证书与 Developer ID Profile 签名 HAP → `app_packing_tool`（installer 模式）打包 `.app` → 对 `.app` 再签名 → `verify-app` 双重校验，产物 `dist/flashfind-1.0.0-signed.app`（`distributionType: developer_id`，`minAPIVersion: 260001026`）
- 新增 `scripts/_deveco_env.sh`：自动定位 DevEco Studio 或官方 Command Line Tools（优先 API ≥ 26）并导出工具链环境（含统一入口 `HVIGOR`）
- 新增 `.github/workflows/release.yml`：推送 `v*` tag（或手动触发）时在 GitHub Actions（`ubuntu-latest` + JDK 21）下载并 SHA-256 校验官方 **Command Line Tools for HarmonyOS 26.0.1.450（Linux x64）**，导入仓库 Secrets 中的签名材料，执行 `scripts/sign-app.sh` 构建并签名 `.app`，`verify-app` 校验通过后发布 GitHub Release（`flashfind-<ver>-signed.app.zip`（内含签名 `.app`，GitHub 不接受 `.app` 扩展名附件）、`flashfind-<ver>-unsigned.hap`、`SHA256SUMS`），并在 Release 说明末尾追加构建信息、校验和与解压后 `.app` 的 SHA-256
- `scripts/sign-app.sh` 构建输出写入工程根目录 `hvigor-build.log`（失败时打印末尾 40 行）；`scripts/run-core-tests.mjs` 支持从 Command Line Tools 查找 TypeScript
- `scripts/sign-hap.sh`、`scripts/gen-keys.sh`、`scripts/release.sh` 接入该工具链辅助脚本；`release.sh` 有 Developer ID 材料时一并整理 `.app` 与 `SHA256SUMS`
- 新增 `docs/developer-id-application.md`（Developer ID 证书 / Profile 申请全流程与邮件模板）与 `signing/README.md`
- 工程升级到 SDK API 26（`build-profile.json5` 中 `targetSdkVersion` / `compatibleSdkVersion` 为 `"26.0.1"`，DevEco Studio 26.0.1 验证编译通过）

**测试与文档**

- `scripts/run-core-tests.mjs`：将 `core/*.ets` 转译后运行 Node 单元测试与性能冒烟（21 项全部通过）
- `README.md`：项目结构、模块职责、关键数据结构、接口与流程、性能 / 权限 / 桌面交互注意点、构建运行与签名分发章节
- 模拟器（HarmonyOS 6.1.1 / API 24，`2in1` 模拟器）实测通过核心流程

### 已知限制

- `.app` 本地安装需要 HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+），且需在「设置 > 隐私和安全 > 高级」打开「允许来自非应用市场的应用」
- 使用 Developer ID 签名的包不允许提交上架华为应用市场
- 索引范围为 Picker 授权的文件夹，不包含未授权目录；搜索结果不索引文件内容（仅文件名 / 路径）

[Unreleased]: https://github.com/gaowanlong/flashfind/compare/v1.4.2...HEAD
[1.4.2]: https://github.com/gaowanlong/flashfind/releases/tag/v1.4.2
[1.4.1]: https://github.com/gaowanlong/flashfind/releases/tag/v1.4.1
[1.4.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.4.0
[1.3.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.3.0
[1.2.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.2.0
[1.1.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.1.0
[1.0.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.0.0
