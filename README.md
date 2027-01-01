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
| 索引 | 系统 Picker 授权文件夹 → 首次全量扫描 → 之后 F5 增量更新（目录 mtime + 快照签名）；Shift+F5 完整重建；**扫描可随时停止**：摘要栏右侧固定「停止」按钮（枚举阶段立即中止并保留旧索引，写入阶段写完当前位置后停止后续位置），已发现条目较多时给出可停止提示；单次扫描最多收录 300,000 条（超出登记 `SCAN_LIMIT`）；设置页展示各位置最近一次扫描耗时 |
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
| `Ctrl + K` | 聚焦搜索框（重命名弹窗、设置抽屉打开时不生效，需先 `Esc` 关闭） |
| `↑ / ↓` | 切换选中结果（列表自动滚动到可见；焦点在搜索框时同样有效） |
| `Enter` | 打开选中文件 / 文件夹；无选中时选中第一项 |
| `Ctrl + Enter` | 在文件管理器中显示 |
| `Ctrl + C` | 复制选中文件 / 文件夹本身到剪贴板（可直接粘贴到聊天窗口发送）；搜索框内已选中文本时优先复制文本，不复制文件 |
| `Ctrl + Shift + C` | 复制选中项完整路径（搜索框内已选中文本时留给文本编辑） |
| `F2` | 重命名选中项（默认选中主文件名、保留扩展名；`Enter` 确认，`Esc` 取消） |
| `Esc` | 关闭重命名对话框 → 关闭设置 → 清空搜索 → 取消选中 |
| `F5` | 增量刷新索引（当前限定某个位置时只刷新该位置；弹窗 / 设置抽屉打开时不触发） |
| `Shift + F5` | 完整重建索引 |

> **弹窗优先**：重命名弹窗打开时只响应 `Esc`（关闭），其余按键全部交给输入框（`Enter` 提交）；设置抽屉打开时只响应 `Esc`（关闭），其余快捷键被拦截不穿透。

> **停止扫描**：扫描进行中摘要栏右侧固定显示「停止」按钮（不随进度文字长度移动），点击后按钮变为「正在停止…」且状态提示「正在停止更新索引…」；随后提示 `已停止更新：…`（保留旧索引 / 写出当前位置 / 未开始位置数）。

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
│   ├── run-core-tests.mjs              # 把 core/、common/、services/ 转译后跑 Node 单测与性能冒烟（服务层经 FsPort 注入内存 FakeFs）
│   ├── lint-sources.mjs                # 零依赖静态检查（no-console / no-empty-catch / no-any / no-ts-ignore / no-color-literal / no-network / hilog-in-log-only），带 --self-test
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
            │   ├── Notice.ets          # 顶部横幅数据模型 Notice / NoticeTone / NoticeAction
            │   ├── Log.ets             # 统一轻量日志（固定 domain/tag 的 hilog 包装，只记场景/错误码/rootId/路径哈希，不记完整路径）
            │   └── Strings.ets         # 跨组件共享文案常量（按钮 / 标题 / 剪贴板提示单一来源，P1-10）
            ├── core/                   # 纯逻辑（可在 Node 中单测，不依赖 ArkUI / 系统 Kit）
            │   ├── Models.ets          # 枚举、FileRecord、查询/结果/扫描/异常等全部数据结构
            │   ├── FsPort.ets          # 文件系统只读端口：lstat / listFile 接口与 FsStatInfo（扫描器依赖抽象，Node 单测注入内存 FakeFs）
            │   ├── FileClassifier.ets  # 扩展名分类、路径规范化、记录构造、显示名推导
            │   ├── ExcludeRules.ets    # 排除规则规范化与 ExcludeMatcher（目录名/绝对路径/相对片段）
            │   ├── QueryParser.ets     # 查询词法、语法解析、时间/大小边界计算
            │   ├── RenameRules.ets     # 重命名名称校验（UTF-8 字节长度/非法字符）与默认选区
            │   ├── SnapshotSchema.ets  # 快照解码与逐条校验/修复：顶层损坏判定、版本迁移链、记录/根目录/目录快照/异常过滤与计数
            │   ├── ChunkWrite.ets      # 分块写完整缓冲区：短写循环补齐、返回值越界/中断判定（Persistence 与单测共用）
            │   ├── SaveScheduler.ets   # 保存调度状态机：合并去抖、最长等待上限、在途互斥、立即冲洗
            │   ├── RenameJournal.ets   # 重命名回退日志与恢复判定：崩溃后回滚未提交副本 / 完成迁移，流式复制分块与进度
            │   ├── TopK.ets            # 有界 Top-K 收集器（小顶堆）：O(n log K) 保留排序列前 K 项，平分按入队序号稳定决胜
            │   ├── PostingOps.ets      # 倒排 posting 纯函数运算：双指针求交（多个列表按长度从短到长依次求交）
            │   ├── ScanBudget.ets      # 扫描收录预算：单次扫描条目上限 MAX_SCAN_RECORDS，超出置 capped 并停止收录
            │   ├── KeyRouting.ets      # 键盘事件路由：模态守卫、搜索框文本选区分流 Ctrl+C、主界面快捷键裁决
            │   ├── OperationGate.ets   # 操作互斥闸门：单写者租约（批量扫描 / 单根扫描 / 修改类），令牌递增不复用
            │   ├── ScanControl.ets     # 扫描取消令牌与提示：请求/检查点/生效状态机、按阶段裁决、批量停止汇总文案、规模提示阈值
            │   ├── Limits.ets          # 统一可调阈值：检索默认上限、异常存储/单次扫描上限、扫描深度与条目上限、批大小、日志保留期
            │   ├── FileErrors.ets      # 文件系统错误码映射与文案：权限/不存在判定、IssueCode 分类、重命名/扫描/文件操作提示、异常标签与级别
            │   ├── Notices.ets         # 顶部横幅派生纯函数：由根目录/异常/保存状态/附加通知/已关闭 id 生成 Notice 列表，按固定顺序分组与去重
            │   ├── ScanPolicy.ets      # 原地修改兜底扫描策略：超期自动完整校验、活跃目录强制重列判定、上次完整校验年龄文案
            │   ├── SnapshotRetention.ets # 损坏隔离文件留存清理：隔离前缀识别与保留最新 keep 份的删除列表选择
            │   ├── Diagnostics.ets     # 诊断信息纯函数：版本、统计、位置状态、保存状态与最近异常汇总（供「复制诊断信息」）
            │   ├── ClockPolicy.ets     # 界面时钟刷新策略：本地日期锚点、相对时间文案下一次变化时刻、下一次刷新延迟（上下限与跨天零点）
            │   ├── A11y.ets            # 无障碍语义纯函数：搜索框 / 结果行 / 侧栏位置 / 危险操作按钮的 accessibilityText 与 Description
            │   ├── Highlights.ets      # 高亮区间定位、合并与分段
            │   ├── Formatters.ets      # 大小、数量、时间、友好路径（~）、扫描耗时、徽标文字
            │   └── SearchIndex.ets     # 内存倒排索引：三元组、过滤、评分、排序、增量变更与压缩
            ├── services/               # 系统能力封装与索引编排
            │   ├── PermissionService.ets  # 文件夹 Picker、URI↔路径、持久化/激活/回收授权
            │   ├── FileSystemScanner.ets  # 文件树增量扫描器（lstat 分块、快照、删除/异常收集、取消检查点；只经 core/FsPort 访问文件系统）
            │   ├── SystemFs.ets           # 生产环境 FsPort 实现：包装 @kit.CoreFileKit fileIo（lstat mtime 秒 → 毫秒，listFile）
            │   ├── Persistence.ets        # 索引快照原子写入（TaskPool 分块写入 + 同步回退）、损坏隔离（解码校验委托 core/SnapshotSchema）
            │   ├── SnapshotWriter.ets     # @Concurrent 写入任务：UTF-8 编码 → 1 MiB 分块写 → fsync → 大小校验 → rename
            │   ├── IndexService.ets       # 应用层编排：根目录、排除、扫描与修改互斥（OperationGate）、异常、搜索入口、去抖后台保存
            │   ├── IndexController.ets    # 页面操作控制器：扫描编排（refreshAll/runScan/stopScan/启动增量刷新）、根目录/排除/异常流程，经 IndexHost 回调页面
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
            │   ├── RenameDialog.ets    # 重命名弹窗：输入值、实时校验、提交中状态与复制回退进度/取消由组件自身持有
            │   ├── settings/           # 索引设置抽屉分区子组件
            │   │   ├── SectionHeader.ets    # 分区标题 + 说明
            │   │   ├── RootsSection.ets     # 索引位置卡片：状态、统计、最近耗时、重新授权/重建/移除（二次确认）
            │   │   ├── ExcludeSection.ets   # 排除规则输入、标签列表与移除确认
            │   │   ├── IssuesSection.ets    # 保存失败横幅、异常条目与全部清除
            │   │   ├── AppearanceSection.ets# 跟随系统 / 浅色 / 深色
            │   │   └── AboutSection.ets     # 版本号（读包信息）、作者、版权、MIT 协议展开/收起
            │   └── SettingsPanel.ets   # 索引设置抽屉外壳：遮罩、标题、滚动容器、扫描进度与索引统计，组合上述分区子组件
            └── pages/
                └── Index.ets           # 主页面：页面状态与搜索调度、文件动作、快捷键分发、空状态；扫描/根目录流程委托 IndexController，横幅读取 derived notices，弹窗委托 RenameDialog
```

### 分层关系

```text
┌──────────────────────────── ArkUI 层 ────────────────────────────┐
│ pages/Index.ets  ──►  components/*（Sidebar / SearchHeader /      │
│                         ResultList / DetailPanel / SettingsPanel  │
│                         + settings/* / RenameDialog /            │
│                         NoticeBanner / EmptyState）              │
│        │ 转发操作 / 状态回调                                       │
│        └──► services/IndexController ──► IndexService             │
└───────────────▲──────────────────────────────┬──────────────────┘
                │ 状态与回调                    │ 调用
┌───────────────┴──────────── services 层 ──────▼──────────────────┐
│ IndexService  ──►  FileSystemScanner / Persistence                │
│      │  ▲             │  PermissionService                        │
│      │  └─ IndexController（扫描编排、根目录/排除流程）           │
│      │                └► CoreFileKit（fs / picker / fileShare）   │
│      └──────────►  FileActions（Want / openLink / pasteboard）    │
└───────────────▲──────────────────────────────────────────────────┘
                │ 纯函数 / 内存数据结构
┌───────────────┴──────────────── core 层 ─────────────────────────┐
│ SearchIndex · QueryParser · ExcludeRules · FileClassifier ·       │
│ SnapshotSchema · ChunkWrite · SaveScheduler · RenameJournal ·     │
│ TopK · PostingOps · ScanBudget · KeyRouting · OperationGate ·     │
│ ScanControl · Limits · FileErrors · Notices · Highlights ·        │
│ Formatters · Models                                               │
└──────────────────────────────────────────────────────────────────┘
```

`core/` 不导入任何系统 Kit，因此 `scripts/run-core-tests.mjs` 可以直接用 DevEco 自带的 TypeScript
把 `.ets` 转成 CommonJS 在 Node 中运行（210 个用例，含异步服务层用例，覆盖分类、排除、语法、空格多关键词 AND、过滤、排序、高亮、格式化、重命名规则、快照校验与修复、分块写入与短写处理、保存调度状态机、重命名回退日志与恢复判定（含崩溃点模拟与随机崩溃压测）、有界 Top-K 堆（与全量稳定排序逐项对照）、倒排求交性质测试、扫描收录预算、多词倒排求交与全量扫描一致性、Top-K 截断正确性、墓碑剔除、协作式检索（取消语义 / 让出期间并发增删 / compact 延迟）、协作式重建（分批 / 放弃 / 互斥）、批量应用与 `applyDelta` 等价性、键盘事件路由（模态守卫全组合矩阵 / 搜索框文本选区分流 / 全笛卡尔积 + 5000 组随机不变量 / 纯函数无副作用）、操作互斥闸门（3×3 互斥矩阵 / 释放归属 / 批量扫描整段持锁 / 过期令牌 / 50,000 步随机状态机对照参考模型 / 压力无泄漏）、扫描取消与规模提示（令牌幂等与检查点语义 / 状态×阶段全矩阵 / 批量停止文案全分支 / 20,000 步随机走查对照参考模型 / 50,000 令牌稳定性 / 耗时格式化边界）、错误码映射与统一阈值（错误码常量与权限码集合 / 畸形错误对象取值 / 权限与不存在判定边界 / IssueCode 映射与一致性 / 重命名与扫描文案全分支 / 异常标签与警告级别全枚举 / 纯函数无状态 / 20,000 组随机错误对象对照参考模型 / Limits 默认上限回落）、顶部横幅派生与扫描状态文案（NoticeInput 全类别组合与顺序 / 权限与持久化去重 / 不可访问错误汇总 / 全局异常上限 / dismissedIds 过滤 / 20,000 组随机输入对照参考模型 / 50,000 条异常派生性能 / `describeScanStatus` 取消优先、各阶段、空根名、5 万阈值边界与 100,000 次调用性能）、原地修改兜底扫描策略（24 小时自动完整校验边界 / 时钟回拨与非法入参 / 目录签名解析 / 7 天近期窗口边界 / 子目录近期修改不计入 / 4,000 组随机输入对照参考模型 / 10×100,001 条签名判定与 100,000 次解析性能）、隔离文件留存清理与路径安全（隔离前缀识别 / 保留最新 keep 份 / 非隔离文件不参与 / 3,000 组随机列表对照独立参考模型 / 100,000 个文件名筛选性能 / 路径段折叠与相对段识别 / 快照拒绝 `.` 与 `..` 路径）、日志路径标识与诊断信息（pathTag 稳定且不含路径内容 / 空输入行结构 / 统计与四种根状态计数 / 保存失败消息压缩与截断 / 最近异常仅列最新 5 条与位置回退文案 / 120 字符边界 / 纯函数不改入参 / 2,000 次生成性能）、快照版本迁移链与内部对象副本（版本边界 / v1→v2→v3 链式迁移 / 缺步骤与异常 / 迁移失败按损坏隔离 / 20,000 次两步迁移性能 / `cloneIssue` 深拷贝与 5,000 条克隆性能）、界面时钟刷新策略（常量与本地日期起点 / 次日零点的跨月跨年闰年边界 / 相对时间各区间边界 / 边界前 1 ms 文案不变且边界时刻必变 / 日期锚点与真实 now 的 `formatListTime` 等价 / 排程延迟的 +1 对齐、上下限夹紧与跨天零点 / 3,000 组随机对照独立参考模型 / 50,000 次相对变化与 2,000×500 排程性能）、服务层 FileSystemScanner 经 FsPort 注入内存 FakeFs（全量扫描缓存与签名 / 父目录跳过仅重列变化子目录 / 新增删除改名与整目录删除 / 仅 touch 目录 / 原地修改兜底与 7 天窗口 / 近期子目录不触发父目录 / 权限失败保留旧缓存与旧签名 / 根目录 fatal 与子目录不 fatal / 排除规则 / 取消令牌 / 收录与深度上限 / 异常条数上限与汇总 / 1,860 条全量与无变化增量性能）、无障碍语义文案与共享文案常量（搜索框语义 / 结果行语义与路径缩写 / 侧栏位置四状态与扫描选中组合 / 危险操作按钮文案与描述 / 共享常量完整性），以及 60k / 200k 记录查询、200k×200k 求交、120k Top-K、100k 快照解码、300k 次按键裁决、300k 次闸门获取+释放、300k 轮取消令牌、300k 轮错误码判定+映射+文案等性能用例）。编译输出按 `core/`、`common/`、`services/` 保持相对目录结构，使 `core/Notices.ets` 可以复用 `common/Notice.ets` 的模型；服务层被测模块（`services/FileSystemScanner.ets` 经 `core/FsPort` 抽象）加载时将 `@kit.*` 导入替换为自动生成的 no-op 桩（`.core-build/stubs/kit.js`），不接触真实系统能力。

---

## 3. 模块职责

| 模块 | 职责 | 关键点 |
| --- | --- | --- |
| `core/FsPort.ets` | `FsStatInfo(isDirectory, isSymbolicLink, size, mtimeMs)`、`FsPort` 接口（`lstat(path): Promise<FsStatInfo>`、`listFile(path): Promise<string[]>`） | 扫描器唯一的文件系统依赖：生产注入 `services/SystemFs`（`@kit.CoreFileKit` 包装），Node 单测注入内存 `FakeFs`（可注入 lstat / listFile 失败与取消触发）；失败时抛含 `code / message` 的对象，由 `core/FileErrors` 统一映射 |
| `core/Models.ets` | 所有跨层数据契约（含 `cloneIssue(issue)` 异常深拷贝） | 枚举与类全部显式声明类型，兼容 ArkTS 严格模式 |
| `core/FileClassifier.ets` | 扩展名 → `FileKind`；`normalizeDirPath` / `dirOfPath` / `nameOfPath` / `joinPath` / `makeFileRecord`；`hasRelativeSegment(path)`（检测 `.` / `..` 段）；`collapsePathSegments(path)`（折叠 `.` / `..` 段、根以上 `..` 丢弃）；`pathTag(path)`（日志用路径哈希前 8 位）；顶层目录友好名（Desktop→桌面、Documents→文档、Downloads→下载） | 不跟随符号链接；末尾点 / 隐藏文件扩展名处理 |
| `core/ExcludeRules.ets` | 规则规范化（trim、去尾部 `/`、反斜杠转 `/`）与 `ExcludeMatcher` | 名称类规则匹配任意层级同名目录；含 `/` 且非绝对路径按路径片段匹配；`isRecordExcluded` 从记录父目录逐级向上检查所有祖先 |
| `core/QueryParser.ets` | 词法（空白分词：半角/全角空格、Tab、不换行空格；引号保留空格、未闭合引号回退）、按前缀解析为 `QueryTerm[]`、非法值写入 `ParsedQuery.errors` | 词与子句间 AND（顺序无关）；单个子句逗号列表 OR；支持中英文类型别名、`size:>100mb`/`1mb..100mb`/`10mb-100mb`、`date:today\|7d\|30d\|year\|YYYY-MM-DD` |
| `core/SearchIndex.ets` | 路径↔整数 id；记录表 + 墓碑删除；文件名小写三元组倒排表；查询候选选择、过滤、评分、排序、截断 | 仅文件名模式且正向文本词长度 ≥ 3 时走三元组：每个词对其全部三元组 posting 求交，再对多个词的交集求交，任一必需词无 posting 直接空结果；结果用 `TopKCollector` 有界收集（`total` 仍为精确值，`hits` 为前 `limit` 项）；`searchCooperative` 每 `chunkSize` 个候选让出事件循环并检查取消，需与 `search` 结果完全一致；`beginBulk/addRecordsBatch/endBulk` 支持分批应用且批量期间抑制同步 compact；`compactCooperative` 分批重建结构（让出期间结构被修改则放弃）；检索/批量/重建期间不执行同步 `compact`（避免重排 id 影响在途候选） |
| `core/TopK.ets` | `RankedItem(record, score, order)` 与 `TopKCollector(limit, compare)`：`offer / total / size / items` | `compare(a,b) < 0` 表示 a 排在前；比较结果为 0 时按入队序号决胜，与稳定全量排序结果逐项一致；`limit <= 0` 时不保留但继续计数 |
| `core/PostingOps.ets` | `intersectTwo(a,b)` 双指针求交、`intersectAll(lists)` 多列表求交（按长度从短到长） | 输入必须升序；不修改入参；单列表直接返回原数组；任一为空立即返回空 |
| `core/ScanBudget.ets` | `ScanBudget(limit)`：`tryAccept(count)` / `remaining()` / `reachedLimit()`，字段 `accepted / capped / limit`（默认上限常量 `MAX_SCAN_RECORDS` 统一在 `core/Limits.ets` 定义） | 超出上限返回 false 并置 `capped`（粘性）；扫描器达到上限时登记 `SCAN_LIMIT` 异常并停止收录其余条目 |
| `core/KeyRouting.ets` | `KeyToken / KeySource / KeyAction`、`KeyInput(token, ctrl, shift, isDown, source)`、`KeyContext(renameOpen, settingsOpen, hasQuery, hasSelection, hasHits, hasTextSelection)`、`routeKey(input, ctx)`、`shouldConsume(action)` | 纯函数无副作用。裁决顺序：非按下事件不处理 → 重命名弹窗仅 `Esc` 关闭、其余 `PASS_THROUGH` → 设置抽屉仅 `Esc` 关闭、其余 `SWALLOW` → 搜索框来源且存在文本选区时 `Ctrl+C / Ctrl+Shift+C` 透传复制文本 → 主界面快捷键（`Ctrl+K`、`F5`、`Esc` 清空搜索→取消选中、`F2`、上下方向键、`Enter / Ctrl+Enter`、`Ctrl+C / Ctrl+Shift+C`）；搜索框无文本选区时 `Ctrl+C` 仍复制选中文件，保证键盘主流程 |
| `core/OperationGate.ets` | `GateKind(FREE / SCAN_BATCH / ROOT_SCAN / MUTATE)`、`GateLease(token, kind, acquiredAt)`、`OperationGate`：`tryAcquire(kind, now?)` / `release(token)` / `isBusy()` / `activeKind()` / `activeToken()` / `activeSince()` / `isScanning()` / `holds(token)` / `isBatch(token)` / `permitsScan(token)` 与计数；`gateKindLabel` / `gateBusyMessage` / `isAcquirableKind` | 单写者租约：任意时刻至多一个持有者，令牌严格递增永不复用；获取失败不改变任何持有状态且累加拒绝计数；只有当前持有者的令牌能释放（过期 / 重复 / 伪造令牌无效）；`FREE` 不是可获取类别；批次令牌 `SCAN_BATCH` 是唯一允许 `permitsScan` 的类别（批次内单根扫描不再单独取锁）；拒绝时返回统一 busy 提示（扫描类「正在更新索引，请稍候再试」/ 修改类「正在执行其他修改操作，请稍候再试」） |
| `core/ScanControl.ets` | `ScanCancelState(ACTIVE / REQUESTED / HONORED)`、`ScanCancelToken`：`requestCancel(now?)`（幂等，仅首次返回 true）/ `isRequested()` / `isHonored()` / `abortAtCheckpoint(now?)`（未请求 false；请求后首次生效并记录时间，之后持续 true）/ `state() / requestedAt() / honoredAt() / requestCount() / checkpointCount()`；`ScanCancelDecision`、`decideScanCancel(token, phase, now?)`（仅 `ENUMERATING` 调用检查点，`APPLYING / SAVING` 延后，其余阶段不中止）；`scanCancelledMessage` / `scanCancelDeferredMessage`、`ScanStopSummary` + `describeScanStop(summary)`；`LARGE_SCAN_WARN_RECORDS = 50000` + `isLargeScan(recordsSeen, warnAt?)`；`describeScanStatus(cancelRequested, progress)` | 纯逻辑；请求取消不会自动生效，必须在安全边界（目录入口 / 每 32 个条目分块 / 根目录边界）经过检查点；批量停止汇总文案区分「已完成 N 个位置 / 某位置保持更新前的内容 / 某位置已完成写入 / 未开始位置数」；`describeScanStatus` 统一生成摘要栏状态：「正在停止更新索引…」/「正在更新索引…」/ 写入阶段「写入 a / b 项」/ 枚举「已发现 n 项（条目较多，可随时停止）」 |
| `core/Limits.ets` | 统一可调阈值：`SEARCH_LIMIT = 300`、`MAX_STORED_ISSUES = 80`、`MAX_SCAN_ISSUES = 40`、`MAX_SCAN_DEPTH = 40`、`MAX_SCAN_RECORDS = 300000`、`APPLY_BATCH_RECORDS = 2000`、`COMPACT_BATCH_RECORDS = 4000`、`RENAME_JOURNAL_MAX_AGE_MS = 7 天`、`AUTO_FULL_INTERVAL_MS = 24 小时`、`RECENT_DIR_WINDOW_MS = 7 天` | 单一来源：`SearchFilters.limit` 默认值、`SearchIndex` 的 limit 回落、`FileSystemScanner` 的深度/异常/条目上限、`IndexService` 的异常存储上限、批大小与日志保留期、`Index.ets` 的 `filters.limit` 全部引用此处，不再各自硬编码 |
| `core/FileErrors.ets` | 错误码常量（`ERR_PERMISSION_CHECK = 201`、`ERR_PERMISSION_DENIED = 13900012`、`ERR_NOT_PERMITTED = 13900001`、`ERR_NOT_FOUND = 13900002`、`ERR_ALREADY_EXISTS = 13900015`、`ERR_READ_ONLY_FS = 13900027`、`ERR_NAME_TOO_LONG = 13900030`）与 `PERMISSION_DENIED_CODES`；`errorCodeOf / errorMessageOf`；`isPermissionDeniedCode / isPermissionDeniedError / isNotFoundCode / isNotFoundError`；`issueCodeFromNumber / issueCodeForError`；`scanIssueMessage / scanFatalMessage`；`renamePermissionMessage / renameExistsMessage / renameNotFoundMessage / renameNameTooLongMessage / renameReadOnlyMessage / fileMissingMessage`；`messageForRenameError(error, newName)`、`describeRenameFsError(error, fallback)`；`issueCodeLabel(code)`、`isIssueWarningCode(code)` | 纯函数、不抛异常、不修改入参；畸形错误对象（null / 缺字段 / 非数值 code / NaN）一律按未知错误处理（`-1` → `IO_ERROR`）；权限类错误码只在这一处定义，扫描器、`IndexService`、`FileActions`、`SettingsPanel` 全部复用 |
| `core/Notices.ets` | `NoticeInput`（roots / issues / saveOk / saveMessage / extraNotices / dismissedIds）、`deriveNotices(input)` 纯函数、`findRootName(roots, rootId)` | 输出顺序固定：附加通知 → 保存失败 → 需要重新授权（按 rootId 去重）→ 授权仅本次有效（去重）→ 不可访问位置 → 全局异常（最多 2 条）→ 其它异常汇总（计数 + 首条详情）；最后按 dismissedIds 过滤；不修改入参，页面只在状态变化时计算一次并写入 `@State notices`，`build()` 不再重复计算 |
| `core/ScanPolicy.ets` | 原地修改兜底：`shouldAutoFull(root, nowMs, intervalMs?)`、`sigMtimeMs(sig)` / `sigName(sig)`（解析目录缓存签名 `name\u0001mtimeMs\u0001size`）、`dirNeedsFullListing(entry, nowMs, windowMs?)`、`latestFullScanAt(roots)`、`describeFullScanAge(roots, nowMs)` | `IndexService.scanRoot` 在增量请求距上次完整校验 ≥ 24 小时时自动升级为完整校验（`ScanReport.autoFull`，时钟回拨不触发）；`FileSystemScanner` 对旧缓存中有 7 天内修改过的直接子文件的目录强制重新列举（子目录不参与）；设置页统计区显示「上次完整校验：X 前」与「完整校验全部位置」按钮 |
| `core/Highlights.ets` | 仅对正向 `PLAIN / NAME / PATH` 词生成高亮区间，去重、排序、合并相邻/重叠区间，切成 `TextSegment[]` 供 `Text + Span` 着色 | 不区分大小写 |
| `core/Formatters.ets` | `formatSize`、`formatNumber`、`formatListTime`（今天/昨天/同年省略年）、`formatFullTime`、`formatRelativeTime`、`formatScanDuration`（<1s 毫秒 / <60s 秒 1 位小数 / ≥60s 分秒 / ≥1h 小时分，非法值 `0 ms`）、`friendlyPath`（`/storage/Users/currentUser`→`~`，仅展示用） | 展示路径缩写不影响真实路径与文件操作 |
| `core/RenameRules.ets` | `MAX_NAME_UTF8_BYTES = 255`、`utf8ByteLength`（手写代理对计数，不依赖 TextEncoder）、`validateNewName`（空/空白/首尾空白/未变化/`.`、`..`/含 `/` 或 `\`/控制字符/超长）、`renameSelectionEnd`（文件不选扩展名、文件夹与隐藏文件全选） | 纯逻辑，供对话框校验与选中范围使用，可在 Node 单测 |
| `core/SnapshotSchema.ets` | `SNAPSHOT_VERSION`；`SnapshotMigration` / `SNAPSHOT_MIGRATIONS` / `migrateSnapshot(raw, targetVersion, steps?)`（逐版本迁移旧快照）；`decodeSnapshotText` / `sanitizeSnapshot` 对快照做两级校验：顶层非法（无法解析 / 版本不符 / 核心数组缺失）整份判损坏，单条非法或重复逐条剔除并计数（`dropped*` / `droppedTotal()`）；`SnapshotDecodeResult.migratedFrom` 记录来源版本 | 记录只信任 `path / isDir / size / mtime / rootId`，其余派生字段由 `makeFileRecord` 重建；根目录丢弃时连带剔除其记录、目录快照与异常；重复路径保留最后一条；路径含 `.` / `..` 段一律丢弃（纵深防御，避免改写后的路径带入 URI 拼接）；旧版本快照先迁移再做结构校验（每步校验输出为对象且 `version === fromVersion + 1`，缺失步骤 / 抛错 / 结果无效各有失败消息），迁移失败按顶层损坏隔离；版本缺失或非正整数一律「索引缓存版本不兼容」 |
| `core/SnapshotRetention.ets` | `QUARANTINE_PREFIX`、`QuarantineFile(name, mtimeMs)`、`isQuarantineName(name)`、`pickQuarantineToDelete(files, keep = 1)` | 启动加载后清理 `flashfind-index.json.corrupt-*` 隔离文件，仅保留最新 keep 份（非隔离文件永不入选；按 mtime 从旧到新删除，NaN 视为最旧，同时间按名称升序；不改入参） |
| `core/Diagnostics.ets` | `DiagnosticsInput`（version / nowMs / stats / roots / issues / saveOk / saveMessage）、`buildDiagnostics(input)`、`DIAGNOSTICS_MAX_ISSUES = 5`、`DIAGNOSTICS_MAX_TEXT = 120` | 生成多行纯文本诊断信息：版本、生成时间、索引条目、位置状态计数、最近保存与最新 5 条异常（含异常标签、时间、根目录名 / 已移除的位置 / 全局、消息与详情截断为单行）；纯函数、不改入参；`common/Log.ets` 提供 `logInfo/logWarn/logError`（固定 domain `0xF1A5` / tag `FlashFind`，只记场景、错误码、rootId 与 `pathTag` 路径哈希），在 rename / scan / persist / permission / file-op 失败分支埋点 |
| `core/ClockPolicy.ets` | 界面时钟刷新策略：`MAX_CLOCK_DELAY_MS = 60000`、`MIN_CLOCK_DELAY_MS = 250`；`startOfLocalDay(nowMs)`（本地日期锚点，非法输入返回 0）、`nextLocalMidnightMs(nowMs)`、`relativeChangeAtMs(ts, nowMs)`（相对时间文案下一次可能变化的时刻：未来 / 刚刚 → `ts + 1 分钟`，分钟 / 小时 / 天桶的下一整单位边界，超过 30 天 → 下一个本地零点，`ts` 非法 → 0）、`nextClockDelayMs(nowMs, timestamps)` | 下一次刷新延迟取所有时间戳变化时刻与次日零点中的最早者，`+1 ms` 对齐边界后夹在 `[250, 60000]`，`nowMs` 非法返回上限，不修改入参；页面 `nowMs` 与 `dayAnchorMs` 两档状态：相对时间（侧栏最近更新、设置抽屉位置 / 异常时间）按边界刷新，结果行只接收日期锚点（跨天才变化）；`ResultList` / `ResultRow` 的 `dayAnchorMs` 仅用于 `formatListTime` 的今天 / 昨天 / 同年判定，`DetailPanel` 不再接收未使用的 `nowMs` |
| `core/A11y.ets` | 无障碍语义文案纯函数（P1-10）：`searchInputA11y(matchPath, scopeName)` / `searchInputDesc()`、`resultRowA11y(rec, selected, dayAnchorMs)` / `resultRowDesc(selected)`、`allRootsItemA11y(count, totalCount, active)`、`rootItemA11y(root, active, scanning)` / `rootItemDesc(active)`、`addFolderA11y()`、`rootReauthA11y(name)` / `rootRebuildA11y(name)` / `rootRemoveA11y(name)` / `rootRemoveConfirmA11y(name)` / `rootRemoveCancelA11y(name)` | 不依赖 ArkUI、不修改入参；搜索框读出匹配模式与当前范围根名；结果行依次读类型 / 名称 / 类型标签 / `friendlyPath` 位置（不暴露 `/storage/Users/currentUser`）/ 大小（文件夹不读）/ 时间 / 选中态；根状态读出「需要重新授权 / 不可访问 / 尚未扫描 / N 个文件」并叠加「正在更新索引 / 当前已选中」；移除确认文案明确「同时删除本地索引缓存」；`Sidebar` / `ResultRow` / `SearchHeader` / `RootsSection` / `EmptyState` / `IssuesSection` / `SettingsPanel` 统一补齐 `focusable` / `accessibilityLevel` / `accessibilityText` / `accessibilityDescription` |
| `core/ChunkWrite.ets` | `WRITE_CHUNK_BYTES = 1 MiB`；`writeAllChunks(totalBytes, writeChunk)` 反复调用写入回调直到全部写完，逐次校验返回值：短写（`0 < n < length`）推进偏移继续写，返回 `0/负数/非整数/NaN/越界` 或回调抛异常均判失败并回报已写字节数 | 纯逻辑：回调由调用方提供（ArkTS 里是 `fs.writeSync`，Node 单测里是模拟 sink），32 MiB / 1 MiB 块与 4 KiB 短写均有用例 |
| `core/SaveScheduler.ets` | `SAVE_DEBOUNCE_MS = 400`、`SAVE_MAX_WAIT_MS = 3000`；`request(now, immediate)` 返回下次保存延迟、`take(now, force)` 取走并进入在途、`complete(now)` 返回后续延迟、`nextDelay(now)` 查询剩余延迟 | 合并去抖 + 最长等待上限 + 同一时刻仅一次保存在途 + `immediate/force` 供重命名、扫描收尾与退出前立即冲洗 |
| `core/RenameJournal.ets` | `RenamePhase`（`copying` / `deleting_old`）、`decodeRenameJournal` / `encodeRenameJournal`（容忍损坏、逐条校验、同 `oldPath` 保留最后一条、`newPath` 冲突丢弃后来者、上限 32 条）、`decideRenameRecovery(entry, oldExists, newExists, newSize)` 纯函数判定、`nextCopyChunk` / `copyPercent` | 所有删除只在能确认副本由本次操作创建时进行；无法判定（如原文件与副本并存但大小不一致）一律保留现状交由重扫描核对；`upsert / remove / setRenamePhase` 均为不可变操作 |
| `services/SystemFs.ets` | `SystemFs implements FsPort`：`lstat(path)`（`fs.lstat` → `FsStatInfo`，`mtime * 1000` 转毫秒）、`listFile(path)`（`fs.listFile`） | 生产环境唯一直接触碰 `@kit.CoreFileKit` 只读扫描能力的适配器；错误对象（`BusinessError`）原样上抛，不吞错、不改写错误码 |
| `services/PermissionService.ets` | `pickFolder`（`DocumentViewPicker` + `DocumentSelectMode.FOLDER`、`maxSelectNumber=1`）；`pathFromUri`（`uri.URI(uri).path`）；`toOpenableUri`；`persistRead` / `activateRead` / `revokeRead`；`canUseFolderPicker` / `canPersist`（`canIUse` 能力查询） | 授权模式优先 `READ_MODE \| WRITE_MODE`、失败降级只读；`PermissionOutcome(ok, message, writable)` 标记写入能力；持久化失败不抛错，交由上层降级并提示 |
| `services/FileSystemScanner.ets` | 递归目录树，快照对比，产出 `ScanOutput`（`upserts`、`removedPaths`、`removedPrefixes`、`cache`、`issues`、`capped`、`cancelled`、`fatal*`）；`ScanRequest.fs` 注入 `FsPort`（生产 `SystemFs`，单测内存 `FakeFs`）；`ScanRequest.maxRecords` 可覆盖单次扫描条目上限、`ScanRequest.cancel` 传入取消令牌 | 见 §5.3 增量扫描；只读扫描仅依赖 `core/FsPort`（已在 Node 侧用内存文件系统覆盖 13 组用例，见 §9.2）；每个目录入口与每个 `STAT_CHUNK`（32 个条目）分块前检查取消令牌；被取消时 `ScanOutput.cancelled=true` 且 `upserts / removals / cache / issues` 全部为空（不输出任何部分结果）；达到 `ScanBudget` 上限时登记 `SCAN_LIMIT`（「索引条目已达上限…」）并提前结束本次收录 |
| `services/Persistence.ets` | 快照读写（`filesDir/flashfind-index.json`）；解码委托 `core/SnapshotSchema`；顶层损坏隔离（改名 `*.corrupt-<ts>`）并返回 `corrupted`，逐条剔除时返回 `droppedEntries`，旧版本迁移成功时返回 `migratedFrom`；写入：UTF-8 编码后按 1 MiB 分块写临时文件（`core/ChunkWrite` 校验短写）→ `fsync` → 校验临时文件大小等于字节数 → `rename` 原子替换；每次写入使用独立临时名 `*.tmp-<时间戳>-<序号>`，失败清理 | `saveAsync` 经 `SnapshotWriter.writeSnapshotTask` 在 TaskPool 工作线程执行编码与写盘，序列化（`JSON.stringify`）仍在调用线程；TaskPool 提交/执行异常自动退回 `saveTextSync` 在当前线程按同一流程写入；写入失败返回 `SaveStatus` 而不抛错；`quarantine()` 供上层在应用快照异常时隔离坏文件；`cleanupQuarantine(keep = 1)` 在启动加载后清理历史隔离文件仅保留最新 1 份（不触碰快照本体与临时文件，失败静默） |
| `services/SnapshotWriter.ets` | `@Concurrent writeSnapshotTask(tempPath, filePath, text): string`：编码 → 分块写 → `fsync` → 大小校验 → `rename`，返回空串表示成功、非空为失败原因（内联关闭 fd 与清理临时文件） | 跨线程只传递字符串；与 `Persistence.saveTextSync` 共用同一套 `ChunkWrite` 校验逻辑 |
| `services/IndexService.ets` | 持有索引、根目录、排除规则、目录快照、异常列表；提供 `init/addRoot/reauthorizeRoot/removeRoot/scanRoot/canScanIncremental/addExclude/removeExclude/clearIssues/search/renameRecord` 等；扫描串行化、去重异常、上限 80 条；保存经 `requestPersist(immediate)` 去抖合并 / `persistNow()` 标记并立即冲洗 / `flushSave()` 仅冲洗未落盘修改 / `setOnSaveSettled(cb)` 回填状态 | `init`：解码后的快照在 try/catch 中应用，异常按缓存损坏隔离并回到空索引；有剔除条目时登记 `CACHE_REPAIRED` 异常并继续使用其余索引；随后按 `filesDir/flashfind-rename-journal.json` 恢复上次被中断的回退式重命名（回滚未提交副本或完成索引迁移，登记 `RENAME_RECOVERED` 并返回 `recoveredRenames`）；**仅当本次启动改变了持久化状态（修复缓存、授权激活结果变化、新增异常、恢复完成）才安排保存**；`renameRecord(oldPath, newName, hooks?)` 校验名称/冲突 → 真实改名；系统拒绝 rename 时文件走流式复制回退（1 MiB 分块、进度回调、可取消、fsync 后校验大小与原文件未变、写日志后再删原文件，副本真实 mtime/size 写入索引，失败/取消回滚并清理副本，清理失败明确提示手动删除路径）→ 同步索引/子树/目录快照并 `persistNow()`；扫描收尾同样 `persistNow()`；其他设置类修改只 `requestPersist()` 去抖后台落盘；`searchAsync(request, shouldCancel)` 走协作式检索（每 20,000 候选让出一次，取消返回 null）；`scanRoot(..., cancel?)` 支持取消令牌：进入前已请求取消则直接返回 `cancelled=true` 且不扫描，枚举阶段取消则丢弃结果、索引 / 目录快照 / 根目录状态 / 异常列表与磁盘快照全部保持原样且不写盘，写入阶段取消则写完当前根目录并落盘后返回 `cancelled=true, cancelDeferred=true`；应用阶段按每批 2,000 条写入索引（`beginBulk` → `applyRemovals` / `addRecordsBatch` → `endBulk(true)`），批次间让出并上报 `APPLYING` 进度（`applied / applyTotal`）；扫描与检索结束后通过 `scheduleIdleCompaction` 定时调用 `compactCooperative` 空闲分批重建；UI 只读副本 |
| `common/Theme.ets` | 语义色常量（`C_*` → `$r('app.color.*')`，含背景/侧栏/选中/强调渐变与卡片/浮层阴影）、`C_TRANSPARENT = '#00000000'`（阴影关闭占位；颜色字面量只允许出现在本文件）、`kindBadgeBg/kindBadgeFg` 文件类型徽标配色、`RENAME_INPUT_ID` | 组件禁止硬编码颜色（`scripts/lint-sources.mjs` 的 `no-color-literal` 规则强制）；浅/深色各 80 个同名令牌定义在 `resources/base` 与 `resources/dark`，随颜色模式自动切换 |
| `common/Strings.ets` | 跨组件共享文案常量（P1-10，全部 `export const STR_*: string`）：`STR_ADD_FOLDER`、`STR_INDEX_SETTINGS`、`STR_REFRESH_INDEX`、`STR_CANCEL`、`STR_CLEAR_ALL`、`STR_REAUTH`、`STR_REBUILD`、`STR_REMOVE`、`STR_CONFIRM_REMOVE`、`STR_COPY_DIAGNOSTICS`、`STR_FULL_VERIFY`、`STR_DIAGNOSTICS_COPIED`、`STR_COPY_PATH_OK`、`STR_COPY_NAME_OK`、`STR_CLIPBOARD_UNAVAILABLE` | 按钮 / 标题 / 剪贴板提示的单一来源，`Sidebar` / `EmptyState` / `SettingsPanel` / `RootsSection` / `IssuesSection` 与 `pages/Index.ets`（复制类 toast）统一引用，避免同类文案多处漂移；常量完整性由单测校验（数量 / 非空 / 无重复 / 关键值） |
| `services/AppearanceService.ets` | 外观偏好读写（Preferences）、`ColorMode` 映射、`apply`（`ApplicationContext.setColorMode`） | 取值与 `ConfigurationConstant.ColorMode` 一致：`-1` 跟随系统 / `1` 浅色 / `0` 深色 |
| `services/FileActions.ets` | `open`（目录走 `reveal`；文件用 `viewData` Want + `FLAG_AUTH_READ_URI_PERMISSION`，80+ 扩展名 MIME 映射；带 `type` 失败后不带 `type` 重试，仍失败回退文件管理器并提示）、`reveal`（`filemanager://openDirectory`，失败回退显式拉起文件管理器）、`copyFile`（`accessSync` 校验存在/可访问 → `MIMETYPE_TEXT_URI` 写入文件 URI，供其他应用粘贴读取）、`copyText`（系统剪贴板文本） | 统一返回 `ActionResult(ok, message)`；`open` / `copyFile` 失败不会静默 |
| `services/IndexController.ets` | 页面操作控制器（P1-1 从 `Index.ets` 抽出）：`IndexHost` 回调集合（onToast / onDataChanged / onSearch / onOpenSettings / onActiveRoot / onScanState）；`refreshOnStartup / refreshAll(full) / runScan(ids, full) / stopScan()` 扫描编排与批量租约、根目录切换 `selectRoot / setActiveRoot`、`addRootFlow / reauthorizeFlow / removeRootFlow / addExcludeFlow / removeExcludeFlow / clearIssuesFlow` | 流程逻辑不再与 ArkUI 页面状态耦合：控制器持有当前 `activeRootId`、扫描令牌与最近进度，通过 `IndexHost` 推送扫描状态与提示；`runScan` 根目录循环、取消令牌与汇总文案语义与原页面逐行等价 |
| `components/RenameDialog.ets` | 重命名弹窗组件：`@Prop target`、`renameAction(target, newName, hooks)`、`onRenamed / onClosed / onBusyChange`；内部 `@State value / error / busy / focused / copying / copyDone / copyTotal / cancelRequested` | 挂载时初始化输入值并按 `renameSelectionEnd` 选中主文件名（90ms 聚焦 + 80ms 选区），卸载时清理定时器；实时校验 `validateNewName`，提交中禁用关闭、复制回退显示进度与「取消复制」；页面只保留 `renameTarget` |
| `components/settings/*` | `SectionHeader` + `RootsSection`（位置卡片、状态徽标、耗时、移除二次确认）/ `ExcludeSection`（规则输入、标签、移除确认）/ `IssuesSection`（保存失败横幅、异常条目、全部清除）/ `AppearanceSection`（三选一外观）/ `AboutSection`（运行时版本号、作者、版权、MIT 协议展开） | 各分区自持局部状态（确认移除 id、待移除规则、新规则输入、协议展开等），`SettingsPanel` 仅保留抽屉框架、扫描进度与索引统计并向下传递 props/回调 |
| `pages/Index.ets` | 页面状态与搜索调度：初始化（调用控制器 `refreshOnStartup`）、防抖搜索、文件动作、快捷键分发、空状态判定、设置抽屉开关；扫描/根目录/排除流程经控制器委托方法转发，横幅读取 `deriveNotices` 计算结果，重命名渲染 `RenameDialog` | 所有失败路径转成 toast 或对话框内错误或横幅，不吞错；检索按索引规模分流：≤ `SYNC_SEARCH_MAX_RECORDS`（4000）同步出结果，超过则 `searchAsync` 协作式异步检索并用递增 `searchSeq` 丢弃过期结果；摘要栏状态文案来自 `describeScanStatus`；`build()` 中 `notices` 只读取一次 |
| `components/*` | 纯展示 + 回调，不直接调用系统服务（仅 `ResultRow` 关闭菜单用 `UIContext.getContextMenuController()`，`RenameDialog` 通过注入的 `renameAction` 完成提交） | `@Prop` 单向、`@Link` 用于搜索头部输入状态与详情面板选中记录；设置分区组件通过回调向页面转发操作 |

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

检索与索引应用（`core/SearchIndex.ets`、`core/TopK.ets`、`core/PostingOps.ets`、`core/ScanBudget.ets`）：

- **多词倒排求交**：每个长度 ≥ 3 的正向文本词，对其去重后的全部三元组 posting 用双指针求交（读取时顺带原地剔除墓碑 id），多个词的交集再按长度从短到长依次求交；任一必需词没有 posting 即必无结果。空查询、短词、路径模式回退全量扫描，倒排只作为候选加速结构，最终仍逐条做完整过滤校验。
- **有界 Top-K**：不再收集全部命中再全量排序，而是用大小上限为 `limit`（默认 300）的小顶堆只保留最优的 K 项，比较次数从 O(n log n) 降为 O(n log K)；堆内比较相同时按入队序号决胜，结果与稳定排序逐项一致；`total` 仍为过滤后的精确总数。
- **协作式检索**：`searchCooperative(request, control)` 与同步 `search` 共用同一 `prepareSearch / buildResult` 上下文，每处理 `chunkSize` 个候选让出一次事件循环并检查 `shouldCancel`，被取消时返回 `null`；候选 id 在开始时快照，让出期间新增/删除记录不会造成错位或重复，检索进行中禁止 `compact` 重排 id，结束后再转入空闲协作式重建。
- **空闲协作式重建**：墓碑达到阈值时不在扫描/检索/重命名路径上同步重建，而由 `IndexService.scheduleIdleCompaction` 在空闲时调用 `compactCooperative`，每批 4,000 条重建新结构并让出；重建期间旧结构继续可查，若期间索引被修改（`mutationSeq` 变化）则放弃本次结果、稍后重试。
- **扫描上限保护**：单次扫描最多收录 `MAX_SCAN_RECORDS = 300000` 条，超出后 `ScanBudget` 拒绝后续条目、扫描器登记 `SCAN_LIMIT` 异常并提前结束本次收录，避免误选整盘导致索引与快照无界膨胀。

键盘事件路由（`core/KeyRouting.ets`）：

- **模态守卫优先**：重命名弹窗（最上层）打开时只有 `Esc` 触发关闭，其余按键一律 `PASS_THROUGH` 交给定名输入框（`Enter` 提交由输入框 `onSubmit` 处理），`F5` 不再启动扫描、`Ctrl+K` 不再把焦点移到背后的搜索框、`Ctrl+C` 不再复制背后选中的文件；设置抽屉打开时只有 `Esc` 触发关闭，其余按键 `SWALLOW`（拦截且不动作）。
- **按来源与文本选区分流 `Ctrl+C`**：`SearchHeader` 的 `TextInput.onKeyEvent` 以降级来源 `TEXT_INPUT` 调用页面 `handleKey`，根容器 `Stack.onKeyEvent` 以 `GLOBAL` 调用；`SearchHeader` 通过 `onTextSelectionChange` / `onChange` / `onBlur` 实时上报搜索框是否存在非空文本选区。搜索框内有选区时 `Ctrl+C / Ctrl+Shift+C` 透传（复制查询文字），无选区时（输入查询词后用方向键选结果、焦点仍在搜索框的主流程）仍按全局快捷键复制选中文件 / 路径。
- **单点裁决**：`routeKey` 返回 `KeyAction`（`NONE` 不消费继续冒泡；其余动作含 `PASS_THROUGH` / `SWALLOW` 均消费并 `stopPropagation`），页面 `applyKeyAction` 只负责把动作落到界面状态上。

服务层互斥守卫（`core/OperationGate.ets`）：

- **单写者租约**：扫描、批量扫描与所有修改类操作共用一把互斥闸门。任一类操作持有租约期间，其它类操作的获取请求全部被拒绝并返回统一 `busy` 结果（「正在更新索引，请稍候再试」/「正在执行其他修改操作，请稍候再试」），并发约束由服务内部保证，不再依赖调用方自觉检查；租约令牌严格递增、永不复用，只有当前持有者的令牌能释放它，过期 / 重复 / 伪造令牌的释放一律无效且不改变状态。
- **跨根目录批量扫描整体持锁**：页面 `runScan` 在循环外调用 `beginScanBatch()` 取得批次租约、`finally` 中 `endScanBatch(token)` 释放；循环内每次 `scanRoot(..., batchToken)` 沿用批次租约，因此根目录之间索引服务仍处于「扫描中」（`isScanning()` 持续为 true），不存在可被修改操作插入的窗口。未在批次内或令牌已失效的 `scanRoot` 会自行获取单根扫描租约，被占用时返回 `fatal + busy` 报告。
- **修改类接口统一守卫**：`init` / `addRoot` / `reauthorizeRoot` / `removeRoot` / `renameRecord` / `addExclude` / `removeExclude` / `clearIssues` 入口先取 `MUTATE` 租约并覆盖其中的 `await`（如重命名复制回退、权限调用与落盘），被占用时返回 `busy=true`；空闲时的业务错误、提示文案与返回结构保持原有语义。空闲协作式重建（`runIdleCompaction`）在任何占用期间自动延后。
- **统一 busy 结果**：`InitResult / AddRootResult / RenameResult / MutationResult`（`IndexService.ets`）与 `ScanReport / ExcludeChangeResult`（`Models.ets`）均带 `busy` 字段；`removeRoot` 返回 `Promise<MutationResult>`、`clearIssues` 返回 `MutationResult`。页面只负责展示 `message`，未做任何穿透式绕过。

扫描取消与规模提示（`core/ScanControl.ets`）：

- **一次性取消令牌**：每轮批量扫描（`runScan`）创建一个 `ScanCancelToken`，页面「停止」按钮只调用 `requestCancel()`（幂等：首次返回 true 并记录时间，重复点击不改变状态，令牌不可恢复为 `ACTIVE`）；取消不会自动生效，必须由扫描循环在安全边界调用 `abortAtCheckpoint()`，首次生效记入 `honoredAt`，之后持续返回 true 使各层递归立即短路。
- **按阶段裁决（`decideScanCancel`）**：`ENUMERATING` 阶段立即中止并丢弃本次枚举结果（索引、目录快照、根目录状态、异常列表与磁盘快照保持更新前的内容，不写盘）；`APPLYING / SAVING` 阶段写入已开始，返回 CONTINUE 并标记 `cancelDeferred`，写完当前根目录后落盘以保证索引一致，再由页面停止后续根目录；`IDLE / DONE / CANCELLED` 不中止。
- **检查点位置**：`FileSystemScanner` 的每个目录入口与每个 32 条目的 `STAT_CHUNK` 分块前；`IndexService.scanRoot` 进入时（已请求取消直接返回，不占闸门）、枚举结束写入前（边界取消）、写入循环每批之间与落盘后；页面在根目录循环顶部检查（跳过尚未开始的位置）。
- **批量停止汇总（`ScanStopSummary` + `describeScanStop`）**：区分「已完成 N 个位置」「「X」保持更新前的内容」「「X」已完成写入」「N 个位置未开始」，未发生取消时返回空串按正常完成提示。
- **规模提示与最近耗时**：扫描已发现条目达到 `LARGE_SCAN_WARN_RECORDS = 50000` 时状态文案追加「（条目较多，可随时停止）」；硬上限仍由 `ScanBudget`（300,000 条）兜底；设置页根目录卡片显示「· 耗时 286 ms」等最近一次扫描耗时（`IndexRoot.scanDurationMs` 经 `formatScanDuration` 格式化）。

错误码映射与统一阈值（`core/FileErrors.ets` / `core/Limits.ets`）：

- **唯一错误码来源**：权限类错误码固定为 `201 / 13900012 / 13900001`（`PERMISSION_DENIED_CODES`），「不存在」为 `13900002`；扫描异常分类（`issueCodeForError`）、重命名拒绝判定（`isPermissionDeniedError`）、文件访问探测（`isNotFoundError`）与文件复制前的缺失提示共用同一组常量，系统错误码变化时只需改一处。
- **错误对象安全取值**：`errorCodeOf / errorMessageOf` 对 `null / undefined`、缺字段、非数值 code（如字符串 `'201'`）、`NaN / Infinity`、非字符串 message 一律返回 `-1` / `''`，不抛异常。
- **重命名与文件操作文案**：`messageForRenameError(error, newName)` 统一映射授权拒绝（提示重新授权）、原文件不存在（提示 F5 刷新）、同目录重名（含新名称）、名称过长（与 `validateNewName` 共用 `MAX_NAME_UTF8_BYTES` 文案）、只读文件系统与普通失败（附带系统 message）；回退复制路径的 `describeRenameFsError(error, fallback)` 对权限类错误给出统一重新授权提示；`FileActions.copyFile` 的缺失 / 权限提示同样来自本模块。
- **异常列表展示**：`issueCodeLabel` 与 `isIssueWarningCode` 集中定义 8 个 `IssueCode` 的标签与严重级别（缓存自愈 / 重命名恢复 / 扫描受限为警告级，其余为错误级），`SettingsPanel` 只负责选色。
- **统一可调阈值**：`SEARCH_LIMIT (300)`、`MAX_STORED_ISSUES (80)`、`MAX_SCAN_ISSUES (40)`、`MAX_SCAN_DEPTH (40)`、`MAX_SCAN_RECORDS (300000)`、`APPLY_BATCH_RECORDS (2000)`、`COMPACT_BATCH_RECORDS (4000)`、`RENAME_JOURNAL_MAX_AGE_MS (7 天)` 全部集中在 `core/Limits.ets`；`SearchFilters.limit` 默认值与 `SearchIndex` 的 `limit <= 0` 回落都取 `SEARCH_LIMIT`，`ScanBudget` 不再单独导出上限常量。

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
  rootId: string; rootName: string; phase: ScanPhase;   // ENUMERATING/APPLYING/SAVING/DONE/CANCELLED
  dirsVisited: number; dirsSkipped: number; filesSeen: number;
  applied: number; applyTotal: number;                   // APPLYING 阶段：已写入 / 待写入条数
  currentPath: string; elapsedMs: number; issueCount: number;
}

class ScanReport {
  rootId: string; rootName: string; full: boolean; fatal: boolean;
  busy: boolean;               // 被其它扫描 / 修改占用，未执行
  cancelled: boolean;          // 被用户取消，未完整完成
  cancelDeferred: boolean;     // 写入阶段才收到取消：当前根目录已完整写入，仅不再继续后续位置
  errorMessage: string;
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

加载校验分两级（实现与单测见 `core/SnapshotSchema.ets` 与 `scripts/run-core-tests.mjs`）：

- **顶层损坏**：JSON 无法解析、版本不等于 `SNAPSHOT_VERSION`、`roots / excludes / records / dirCaches` 任一不是数组 → 整份快照判为损坏，坏文件改名为 `flashfind-index.json.corrupt-<时间戳>` 留存，界面横幅提示「索引缓存损坏，已备份原文件并重新建立空索引」；
- **逐条修复**：单条根目录 / 记录 / 目录快照 / 排除规则 / 异常非法或重复时只剔除该条并计数，其余数据照常加载；记录只信任 `path / isDir / size / mtime / rootId`，派生字段一律由 `makeFileRecord` 重建（规范化路径、重新分类、生成小写键）；丢失的根目录其记录、目录快照与异常一并剔除；重复路径保留最后一条。剔除数量经 `LoadResult.droppedEntries` 返回，`init()` 登记 `CACHE_REPAIRED` 异常并在横幅说明，本次启动后的保存会写回修复后的快照。

版本迁移与副本安全（P2-3 + P2-4）：

- **快照版本迁移链**：`SnapshotSchema` 提供 `SnapshotMigration(fromVersion, apply)`、`SNAPSHOT_MIGRATIONS` 与 `migrateSnapshot(raw, targetVersion, steps?)`。当前 `SNAPSHOT_VERSION = 1` 为首版、迁移表为空；`sanitizeSnapshot` 先执行迁移再做原有结构校验：版本等于目标直接通过；低于目标按 `fromVersion` 逐级查找步骤（每步校验输出为对象且 `version === fromVersion + 1`，缺失步骤 / 抛错 / 结果无效 / 版本不符分别给出明确失败消息），迁移成功时 `SnapshotDecodeResult.migratedFrom` 与 `LoadResult.migratedFrom` 携带来源版本，`init()` 据此登记 `CACHE_REPAIRED` 异常「索引缓存已从旧版本（vN）自动迁移到当前格式」，使本次启动后的保存写回新格式。版本缺失、非正整数或高于当前版本仍按顶层损坏处理（「索引缓存版本不兼容」），迁移失败同样隔离坏文件。
- **内部对象副本安全**：`Models.cloneIssue(issue)` 深拷贝单条异常；`IndexService.getIssues()` 返回逐条克隆、按时间倒序的数组；`buildSnapshot()` 拷贝 `roots`（经 `getRoots()`）、`excludes`、`issues` 与 `dirCaches` 数组（仅 `records` 保留只读引用，仅供同步序列化，避免数十万条克隆开销），调用方修改返回值不再污染服务内部状态。

`init()` 应用快照的步骤整体包在 `try/catch` 中：即使校验通过后仍出现未预期异常，也会清空恢复状态、隔离坏文件、从空索引启动并登记 `CACHE_CORRUPTED`，不再让异常冒泡导致每次启动都失败。

隐私与安全加固（P1-9 + P2-1）：

- **隔离文件留存清理**：`init()` 加载快照后调用 `Persistence.cleanupQuarantine(1)`，只保留最新 1 份 `flashfind-index.json.corrupt-*`（按文件 mtime，NaN 视为最旧，同时间按名称升序），更早的隔离文件（同样含全部文件名与路径）删除；只匹配该前缀，不触碰快照本体、临时文件与重命名日志，失败静默不影响启动。
- **路径段校验**：`SnapshotSchema` 解码时拒绝任何含 `.` 或 `..` 段的根目录 / 记录 / 目录缓存路径（计为被剔除条目）；`PermissionService.toOpenableUri` 在拼接 URI 前用 `collapsePathSegments` 折叠 `.` / `..` 段（根以上的 `..` 丢弃，相对路径保留无法消解的 `..`），`file://` 前缀原样保留，防止被改写的索引路径拼出越界 URI。
- **未使用接口清理（P2-1）**：删除无调用点的 `IndexService.rebuildStructures` / `displayRootName` / `childPath` / `clearGlobalIssues`；`SearchIndex.rebuildStructures` 与 `SearchIndex.clear` 仅作为测试辅助保留（单测直接调用）。

写入可靠性、调度与回退（实现见 `core/ChunkWrite.ets`、`core/SaveScheduler.ets`、`services/SnapshotWriter.ets`、`services/Persistence.ets`）：

- **分块写满 + 回读校验**：快照文本经 `util.TextEncoder` 编码为 UTF-8 字节，按 1 MiB 分块调用 `fs.writeSync(fd, slice)`；每次检查返回值——短写继续写剩余字节，返回 `0 / 负数 / 非整数 / NaN / 越界` 或抛异常立即判失败并清理临时文件；写完后 `fsync`，再用 `fs.statSync(tempPath).size` 校验必须等于编码后的字节数，最后 `rename` 原子替换。每次写入使用独立临时名 `flashfind-index.json.tmp-<时间戳36>-<序号36>`，避免并发写入互相覆盖。
- **后台写入 + 回退**：`saveAsync` 把编码、分块写入、`fsync`、大小校验与 `rename` 交给 TaskPool 工作线程（`@Concurrent writeSnapshotTask`，只传递字符串参数与返回值）；`JSON.stringify` 仍在调用线程同步执行。TaskPool 提交/执行抛错时自动退回 `saveTextSync` 在当前线程按同一流程写入，不丢数据。
- **合并去抖 + 仅必要时写盘**：`IndexService` 通过 `SaveScheduler` 调度保存——普通修改后去抖 400 ms 落盘，连续修改最长等待 3000 ms 必落盘一次；同一时刻只允许一次保存在途（保存期间的新修改在完成后按剩余延迟继续）；重命名与扫描收尾先 `requestPersist(true)` 标记 dirty 再 `flushSave()`（封装为 `persistNow()`，否则 dirty 为 false 时 `flushSave()` 会直接返回而不写盘），页面销毁前用 `flushSave()` 冲刷尚在去抖等待中的修改。`init()` 只有确实改变了持久化状态（缓存修复、授权激活结果变化、新增异常、恢复重命名）才请求保存，首次启动与无变化重启不会写快照。

重命名回退（复制 + 删除原文件）的崩溃一致性与元数据（实现见 `services/IndexService.ets` 与 `core/RenameJournal.ets`）：

- **重命名日志**：开始复制前把 `{oldPath, newPath, size, mtime, phase: copying, startedAt}` 原子写入 `filesDir/flashfind-rename-journal.json`（分块写 + `fsync` + `rename`）；复制并校验通过、删除原文件之前把 `phase` 改为 `deleting_old`；原文件删除成功后移除条目（清理失败也无妨，下次启动按已完成幂等处理）。条目上限 32 条，超过 7 天仍无法判定（所在目录不可访问）的条目会被放弃，不触碰任何文件。
- **启动恢复**：`decideRenameRecovery` 给出三种动作——`REMOVE_NEW`（`copying` 且原文件仍在 → 删除未提交副本；或 `deleting_old` 且原/新文件并存且副本大小等于原文件 → 回滚删除副本）、`COMPLETE`（原文件已不在且新文件存在 → 重命名已完成，索引迁移到新路径并采用磁盘真实 `size / mtime`）、`NONE`（原文件已不在但副本大小异常、并存且大小不一致等无法判定的情况 → 保留全部文件，交由刷新扫描对齐索引）。有处理结果时登记 `RENAME_RECOVERED` 全局异常并在横幅汇总（完成 / 回滚 / 待重试数量）。删除失败会保留日志下次重试；副本清理失败时界面明确给出需手动删除的路径，不再静默吞掉。
- **流式复制 + 真实元数据**：回退路径按 1 MiB 分块读取原文件并循环补齐短写，每块让出事件循环并通过 `RenameCopyHooks` 回调 `onCopyStart / onCopyProgress`；`isCancelled` 返回 true 时在下一块中止并回滚。复制完成后 `fsync`，再核对副本大小等于原文件、复制期间原文件大小与 mtime 未变；成功时索引使用 `statSync(newPath)` 得到的真实 `size / mtime`（复制产生的新文件修改时间即改名时间），与磁盘一致。
- **大文件进度与取消**：重命名弹窗在进入复制回退时显示进度条、「复制为新文件 N%（已复制 / 总量）」与「取消复制」按钮，取消后保留原文件并在弹窗内提示「已取消重命名，原文件未改动」；成功时 toast 说明「已复制为新文件，修改时间已更新」。

### 4.4 页面与设置抽屉的拆分（P1-1）

为控制单文件体积与状态耦合，原 2038 行的 `pages/Index.ets` 与 1008 行的 `components/SettingsPanel.ets` 拆为「纯逻辑 + 自持状态组件 + 编排控制器 + 薄页面」：

- **`core/Notices.ets`（纯函数）**：`deriveNotices(input: NoticeInput): Notice[]` 从根目录列表、异常列表、保存状态、额外提示与已忽略 id 派生顶部横幅，顺序固定为 `extraNotices → save_fail → auth_<n>（按 rootId 去重）→ persist_<n> → unavail_<n>（RootStatus.UNAVAILABLE 根目录）→ global_<code>（最多 2 条）→ issues_<n>（其余异常聚合计数）`，最后过滤 `dismissedIds`；不修改入参，便于单测对照参考模型与性能压测。
- **`ScanControl.describeScanStatus(cancelRequested, progress)`（纯函数）**：统一扫描状态文案——取消请求优先「正在停止更新索引…」；空进度「正在更新索引…」；`APPLYING && applyTotal > 0` 显示「正在更新索引「根名」… 写入 x / y 项」；其余显示「正在索引「根名」… 已发现 N 项」，条目达规模阈值追加「（条目较多，可随时停止）」。
- **`services/IndexController.ets`**：`IndexHost` 回调集合（`onToast / onDataChanged / onSearch / onOpenSettings / onActiveRoot / onScanState`）把页面 UI 动作与业务编排解耦；`IndexController` 持有 `IndexService` 与扫描令牌、当前根目录、进度、取消标记，负责启动刷新、全量/增量扫描编排（含停止、延迟停止、多根跳过计数）、添加/重新授权/移除索引位置、增删排除规则、清除异常；页面只通过委托方法转发并同步 `@State`。
- **`components/RenameDialog.ets`**：自持弹窗状态（输入值、错误、忙碌、复制进度、取消标记、定时聚焦与全选主文件名），通过 `renameAction(target, newName, hooks)`、`onRenamed`、`onClosed`、`onBusyChange` 与页面交互；页面仅保留 `renameTarget` 与忙碌标记，弹窗打开时的键盘守卫条件不变。
- **`components/settings/*`**：`SettingsPanel.ets` 仅保留遮罩、抽屉容器、统计格与分区编排（约 300 行）；`RootsSection`（索引位置卡片、移除二次确认）、`ExcludeSection`（排除规则增删）、`IssuesSection`（异常与提示、保存失败告警）、`AppearanceSection`（跟随系统/浅色/深色）、`AboutSection`（版本、作者、版权、MIT 协议全文展开）、`SectionHeader` 各自独立，行为与拆分前逐项等价。

### 4.5 原地修改兜底策略（P1-5）

增量扫描只重新列举目录 mtime 变化的目录，外部应用原地保存文件（文件 mtime 变化、父目录 mtime 不变）时不会刷新该文件。兜底分三层（策略判定为纯函数，见 `core/ScanPolicy.ets`）：

- **超期自动完整校验**：`scanRoot` 收到增量请求时，若 `now - root.lastFullScanAt >= AUTO_FULL_INTERVAL_MS（24 小时）`，自动以完整校验执行并在 `ScanReport.autoFull` 标记；时钟回拨、无完整校验记录（由「无记录即全量」规则处理）、非法时间均不触发。
- **活跃目录定向重列**：`FileSystemScanner` 判定某目录「目录 mtime 未变可跳过」之前，先检查其旧缓存签名中是否存在最近 `RECENT_DIR_WINDOW_MS（7 天）` 内修改过的**直接子文件**（未来时间按时钟偏差保守视为近期，子目录不参与）；存在则强制重新列举该目录，按签名差异刷新这些文件的 `mtime / size`，其余目录仍走跳过路径。
- **界面显眼化**：设置抽屉「索引信息」显示「上次完整校验：X 前 / 尚未完整校验」并提供「完整校验全部位置」按钮（等价 `Shift + F5`，扫描中禁用）；索引位置卡片在完整校验过时显示「上次完整校验 X 前」；说明文字同步更新。

### 4.6 界面时钟刷新（P2-5）

原先页面每 30 秒无条件更新 `@State nowMs` 并广播给 `Sidebar / ResultList / DetailPanel / SettingsPanel`，会触发最多 300 行 `ResultRow` 重新计算时间。现拆成两档（策略纯函数见 `core/ClockPolicy.ets`）：

- **日期锚点 `dayAnchorMs`**：`formatListTime(ms, now)` 只依赖 now 的「今天 / 昨天 / 同年」日期归属，因此 `startOfLocalDay(now)` 与真实 `now` 输出完全一致，但一天只变一次。`Index.ets` 的 `@State dayAnchorMs` 只传给 `ResultList → ResultRow`（prop 更名 `dayAnchorMs`），分钟级时钟不再触发结果列表重算；只有跨天零点才刷新一次「今天 / 昨天」标签。`DetailPanel` 原 `nowMs` 未被使用，已移除。
- **相对时间 `nowMs`**：只传给真正显示相对时间的 `Sidebar`（最近更新）与 `SettingsPanel`（位置「更新于 / 上次完整校验」、异常时间）。页面不再固定 30 秒轮询，而是用 `scheduleClock()` 按 `nextClockDelayMs(now, collectClockTimestamps())` 的单次 `setTimeout` 链式排程：边界精确到分钟（「刚刚」→「N 分钟前」、整点、整天、午夜零点），并按 `[250 ms, 60000 ms]` 夹紧（60 秒兜底新出现的时间戳与时钟跳变），同时始终不晚于次日零点；待显示的时间戳集合只包含可见项（侧栏各位置最近扫描时间；设置抽屉打开时才加入完整校验时间与异常时间）。根目录 / 异常 / 设置抽屉状态变化时重新排程；页面销毁时置 `clockStopped` 并清理定时器，之后的保存回调不会重新挂起定时器。

### 4.7 文案集中与无障碍语义（P1-10）

- **共享文案单一来源**：`common/Strings.ets` 集中定义跨组件复用的按钮 / 标题 / 剪贴板提示常量，`Sidebar` / `EmptyState` / `SettingsPanel` / `RootsSection` / `IssuesSection` 与 `pages/Index.ets`（复制路径 / 复制文件名 / 复制文件失败的 toast）统一引用，避免同类按钮在侧栏、空状态与设置抽屉内文案不一致。
- **无障碍语义生成**：`core/A11y.ets` 全部为纯函数（不依赖 ArkUI，可在 Node 单测），为可点击 / 可聚焦元素生成 `accessibilityText` 与 `accessibilityDescription`：
  - 搜索框 `searchInputA11y(matchPath, scopeName)` 读出「搜索框，搜索文件名（与路径），范围：全部位置 / 限定位置：根名」，`searchInputDesc()` 说明即时搜索、多关键词、`Ctrl + K` 回到搜索框与 `F5`；`SearchHeader` 新增 `@Prop scopeName`，由 `Index.ets` 传入当前 `activeRootId` 对应根名。
  - 结果行 `resultRowA11y(record, selected, dayAnchorMs)` 依次读出类型（文件 / 文件夹）、名称、类型标签、所在位置（`friendlyPath`，不暴露 `/storage/Users/currentUser`）、大小（仅文件，文件夹不读出大小）、时间、是否已选中；`resultRowDesc(selected)` 提示回车打开、`F2` 重命名、右键更多操作。
  - 侧栏 `allRootsItemA11y(count, totalCount, active)`、`rootItemA11y(root, active, scanning)`（四类根状态读出「需要重新授权 / 不可访问 / 尚未扫描 / N 个文件」，叠加「正在更新索引」「当前已选中」）、`rootItemDesc(active)`、`addFolderA11y()`。
  - 危险 / 确认类操作 `rootReauthA11y`、`rootRebuildA11y`、`rootRemoveA11y`、`rootRemoveConfirmA11y`、`rootRemoveCancelA11y`，明确读出根名与后果（如「确认移除索引位置「…」，同时删除本地索引缓存」）。
- **组件接线**：`Sidebar`（全部位置、根目录项、添加文件夹、索引设置含异常计数、刷新索引）、`ResultRow`（右键菜单宿主）、`SearchHeader`、`RootsSection`（`SmallButton` 新增 `a11y` 参数，移除确认的取消按钮、添加文件夹）、`EmptyState`（`PrimaryButton` / `GhostButton`）、`IssuesSection`（全部清除）、`SettingsPanel`（`Chip` 新增 `a11y` 参数，禁用时 `accessibilityLevel('no')`）统一补充 `.focusable(true)` / `.accessibilityLevel('yes')` / `.accessibilityText(...)` / `.accessibilityDescription(...)`。

---

## 5. 关键接口与流程

### 5.1 应用服务接口（`IndexService`）

| 方法 | 说明 |
| --- | --- |
| `init(): Promise<InitResult>` | 全程持有 `MUTATE` 租约，已被占用时返回 `busy=true` 不执行。读取快照：解码与逐条校验在 `core/SnapshotSchema` 完成；顶层损坏或应用快照抛异常时隔离坏文件并回退空索引（`cacheCorrupted` + `CACHE_CORRUPTED` 异常）；有条目被剔除时保持可用并登记 `CACHE_REPAIRED`（`repairedEntries`）；旧版本快照迁移成功时按 `migratedFrom` 登记 `CACHE_REPAIRED` 并触发写回新格式；再对 `persistent` 根目录调用 `activatePermission`，失败或仅会话授权的标记 `NEEDS_AUTH` 并写入异常；随后按重命名日志恢复上次被中断的回退式重命名（`recoveredRenames`，有结果时登记 `RENAME_RECOVERED`）；仅当持久化状态确有变化时才 `requestPersist()` 去抖写盘；返回总数、需授权数、恢复数量 |
| `addRoot(uri): Promise<AddRootResult>` | `MUTATE` 租约（被占用返回 `busy=true`）；解析路径、查重；`persistPermission` 成功与否都添加为根目录，失败降级为会话级并登记 `PERSIST_FAILED` |
| `reauthorizeRoot(rootId, uri)` | `MUTATE` 租约（被占用返回 `busy=true`）；重新授权；路径变化时清除旧索引与快照，保留原 `id`，回收旧 URI 授权 |
| `removeRoot(rootId): Promise<MutationResult>` | `MUTATE` 租约（被占用返回 `busy=true`）；移除索引记录、目录快照、异常；`revokePermission`；安排去抖落盘；返回 `ok / busy / message` |
| `requestPersist(immediate?)` | 标记状态已修改并安排保存：默认去抖 400 ms 合并、最长等待 3000 ms；`immediate=true` 跳过去抖；实际写入在 TaskPool 工作线程完成 |
| `persistNow()` | 标记 dirty 并立即写入磁盘、等待完成并返回是否成功；重命名与扫描收尾使用（仅调 `flushSave()` 在 dirty=false 时不会写盘） |
| `flushSave()` | 把尚未落盘的修改写入并等待完成（页面销毁前使用；无待落盘修改时直接返回上次结果）；若已有保存在途先等待，期间新修改一并写入；返回上次保存是否成功 |
| `renameRecord(oldPath, newName, hooks?)` | `MUTATE` 租约覆盖整个重命名过程（含复制回退的 `await` 与落盘；被占用返回 `busy=true`）；校验名称 / 冲突与索引状态 → 系统 `rename`；被拒且为文件时走流式复制回退（`RenameCopyHooks.onCopyStart / onCopyProgress / isCancelled` 提供进度与取消），校验并 `fsync` 后删除原文件，索引使用副本真实 `size / mtime` 并 `persistNow()`；返回 `RenameResult(ok, busy, message, renamed, saved, usedCopyFallback)`，失败/取消时回滚副本并给出可操作提示 |
| `setOnSaveSettled(cb)` | 注册保存结束回调（每次保存回填 `lastSaveOk / lastSaveMessage` 后触发，页面据此刷新「索引未能写入缓存」横幅） |
| `beginScanBatch(): number` | 开启跨多个根目录的批量扫描：取 `SCAN_BATCH` 租约并返回批次令牌（0 表示当前有操作占用，未能开启）；根目录之间不释放 |
| `endScanBatch(token): boolean` | 释放批次租约；token 不是当前生效的批次令牌（重复结束 / 非本批次 / 已结束）返回 false 且不影响当前持有者 |
| `scanRoot(rootId, full, hooks, batchToken?, cancel?)` | `batchToken` 为生效批次令牌时沿用批次租约；否则自行获取 `ROOT_SCAN` 租约，被占用时返回 `fatal=true / busy=true` 报告。`cancel` 为可选取消令牌：进入时已请求取消 → 不扫描直接返回 `cancelled=true`（不占闸门、不改任何状态）；枚举阶段取消 → 丢弃结果，索引 / 目录快照 / 根目录状态 / 异常列表与磁盘快照全部保持原状且不写盘，上报 `CANCELLED` 进度；写入阶段才收到取消 → 当前根目录完整写入并落盘，返回 `cancelled=true, cancelDeferred=true`。无缓存或从未全量时自动升级全量；成功时替换/增量应用记录与快照；`fatal` 时保留旧索引并把根目录置为 `NEEDS_AUTH` / `UNAVAILABLE`；未预期异常兜底登记 `IO_ERROR` |
| `canScanIncremental(rootId)` | 存在目录快照且曾扫描过才可增量 |
| `addExclude(rule)` | `MUTATE` 租约（被占用返回 `busy=true`）；规范化、去重；立即 `pruneWhere` 从内存索引剔除命中记录并清理命中目录快照，立即生效无需重扫 |
| `removeExclude(rule)` | `MUTATE` 租约（被占用返回 `busy=true`）；仅删除规则并落盘；调用方随后对全部可访问根目录做全量扫描，重新收录目录 |
| `search(request)` | 透传 `SearchIndex.search` |
| `getRoots/getExcludes/getIssues/getStats/getRoot/wasLastSaveOk/getLastSaveMessage/isScanning` | 返回副本或只读值（`getIssues()` 逐条经 `cloneIssue` 克隆并按时间倒序，`buildSnapshot()` 拷贝 roots / excludes / issues 与 dirCaches 数组，仅 records 保留只读引用供同步序列化） |
| `clearIssues(): MutationResult` | `MUTATE` 租约（被占用返回 `busy=true`）；清空全部异常记录并落盘 |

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
9. 取消：每个目录入口与每个条目分块前检查 `ScanCancelToken`；取消发生在枚举阶段时 `ScanOutput.cancelled=true`，`upserts / removals / cache / issues` 全部为空——`IndexService` 直接丢弃并上报 `CANCELLED`，**不触碰索引、目录快照、根目录状态、异常列表与磁盘快照**；写入阶段（`beginBulk` 之后）收到取消则不中途丢弃已写入批次，写完当前根目录并 `persistNow()` 后返回 `cancelDeferred=true`，由页面停止后续根目录。页面在根目录循环顶部也检查令牌，已取消则剩余位置不再开始（计入「未开始位置数」）。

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
6. **安全上限与可中止**：最大目录深度 40；单次扫描最多登记 40 条异常；服务层异常上限 80 条；单次扫描最多收录 300,000 条（超出登记 `SCAN_LIMIT` 并停止收录）；搜索结果最多返回 300 行（`total` 仍精确），防止极端通配结果导致渲染与评分开销失控。扫描全程可停止：枚举阶段每个条目分块（32 条）即响应一次取消，写入阶段每批（2,000 条）检查并把停止限定在当前根目录内，停止后旧索引立即可用。
7. **列表渲染**：`LazyForEach` + `IDataSource`，数据整批替换才 `onDataReloaded`；行内选中/悬停由行组件自身 `@State` 处理，避免每次方向键移动重建全部行；`cachedCount(8)`；选中变化用 `Scroller.scrollToIndex(index, true, ScrollAlign.AUTO)` 只在必要时滚动。
8. **内存与更新**：`SearchIndex` 以整数 id + 数组存储记录、墓碑删除，达到 `deadCount >= 2048 && deadCount * 10 >= aliveCount * 3` 才压缩重建映射，摊薄删除成本；`lowerName/lowerPath` 预计算避免查询时重复小写化。
9. **持久化**：快照写入已移到 TaskPool 工作线程并合并去抖（见 §4.3）；JSON 快照便于调试，`JSON.stringify` 仍在调用线程执行，数据量达到数十万级时应演进为列式 / 分片 / 二进制格式以避免全量序列化卡顿。
10. **查询输入防抖**：110ms 防抖，筛选/排序/范围切换立即搜索；导航（↑/↓）不触发搜索，仅移动选中并更新右侧详情。
11. **界面时钟刷新**：不再每 30 秒无条件广播 `nowMs` 重算全部可见结果行；结果行只接收每天变化一次的日期锚点 `dayAnchorMs`（`formatListTime` 的今天 / 昨天 / 同年判定），相对时间（侧栏、设置抽屉）按 `core/ClockPolicy.ets` 计算的真实文案变化边界单次 `setTimeout` 排程（分钟级边界、`[250 ms, 60 s]` 夹紧、不晚于次日零点），见 §4.6。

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
3. **键盘优先**：`SearchHeader` 的 `TextInput.onKeyEvent`（来源 `TEXT_INPUT`）与页面根 `Stack.onKeyEvent`（来源 `GLOBAL`）共用 `handleKey`，裁决逻辑收敛在纯函数 `core/KeyRouting.routeKey`；已处理的按键调用 `stopPropagation()`，未处理按键继续冒泡，不阻断输入法正常输入。重命名对话框打开时只响应 `Esc`（关闭）与 `Enter`（输入框提交），其余按键交给输入框、快捷键不穿透；设置抽屉打开时只响应 `Esc`（关闭），其余快捷键被拦截。搜索框内存在文本选区时 `Ctrl+C / Ctrl+Shift+C` 留给文本复制，无选区时 `Ctrl+C` 仍复制选中文件。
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

- 脚本用 DevEco 自带 TypeScript 将 `entry/src/main/ets/core/*.ets` 与 `common/*.ets` 按相对目录结构转译到 `.core-build/core`、`.core-build/common` 后执行。
- 当前结果：**210/210 通过**；含 60k / 200k 条记录检索、200k×200k 求交、120k Top-K、100k 快照解码、300k 次按键裁决、300k 次闸门获取+释放、300k 轮取消令牌请求+检查、300k 轮错误码判定+映射+文案、50,000 条异常派生横幅、100,000 次扫描状态文案、10×100,001 条目录签名判定、100,000 个文件名隔离清理筛选、2,000 次诊断信息生成、20,000 次两步快照迁移、5,000 条异常克隆、50,000 次相对时间变化计算、2,000×500 个时间戳排程、FileSystemScanner 1,860 条全量与无变化增量（约 130 ms / 0 ms）等性能用例输出。
- 顶部横幅与扫描文案专项（14 例）：空输入与根目录查找、保存失败、重新授权与持久化去重、不可访问根目录、全局异常上限与回退、其余异常聚合、`dismissedIds` 过滤、纯函数无副作用、20,000 组随机输入对照独立参考模型、50,000 条异常派生性能（实测 < 10 ms，阈值 500 ms）、`describeScanStatus` 取消/写入/枚举/规模阈值/千分位/负数边界与 100,000 次调用性能（实测 < 20 ms，阈值 500 ms）。
- 原地修改兜底专项（8 例）：兜底常量与 Limits 一致、`shouldAutoFull` 24 小时间隔边界 / 缺失 / 时钟回拨 / 非法入参、签名解析（名称含分隔符与畸形签名）、`dirNeedsFullListing` 7 天窗口边界与非法入参、子目录近期修改不触发父目录重列、`describeFullScanAge` 全分支、4,000 组随机输入对照独立参考模型、10×100,001 条签名判定与 100,000 次解析性能（实测约 90 ms / 10 ms，阈值 500 ms）。
- 隔离文件清理与路径安全专项（7 例）：隔离前缀识别（空后缀 / 快照本体 / 临时文件 / 非隔离文件均不匹配）、保留最新 keep 份并兼容 keep ≤ 0、NaN mtime 视为最旧与同时间名称升序、非隔离文件永不入选、入参不被修改、3,000 组随机列表对照独立参考模型、100,000 个文件名筛选性能（实测 1 ms，阈值 500 ms）、`collapsePathSegments` 绝对/相对/根以上/反斜杠/`...` 边界、`hasRelativeSegment` 不误伤隐藏文件与含点文件名、快照拒绝含 `.` / `..` 段的记录 / 根目录 / 目录缓存且不影响合法快照。
- 日志路径标识与诊断信息专项（7 例）：`pathTag` 稳定、长度 ≤ 8、不含路径内容；空输入与最小输入输出行结构；索引统计千分位与四种根目录状态计数；保存失败无消息 / 有消息 / 空白压缩与截断；最近异常最多 5 条（最新在前）、根名 / 已移除的位置 / 全局回退文案、空 detail 不追加括号；消息与详情 120 字符边界与单行压缩；纯函数不改入参、2,000 次生成性能（实测约 17 ms，阈值 500 ms）。
- 快照版本迁移与副本安全专项（6 例）：`migrateSnapshot` 版本边界 / 非法入参 / 目标版本无效 / 版本超前、v1→v2→v3 链式迁移（乱序步骤取首个、调用顺序、不改入参）、缺步骤 / 步骤抛错 / 结果无效 / 步骤版本错误 / 重复步骤、旧版本快照解码集成 `migratedFrom` 且非法版本按损坏隔离、20,000 次两步迁移性能（实测约 10 ms，阈值 500 ms）、`cloneIssue` 深拷贝与 5,000 条克隆性能（实测约 1 ms，阈值 500 ms）。
- 界面时钟刷新策略专项（6 例）：`MAX_CLOCK_DELAY_MS = 60000` / `MIN_CLOCK_DELAY_MS = 250` 常量、本地日期起点与次日零点（跨月 / 跨年 / 闰年 / 非法输入）；`relativeChangeAtMs` 各区间边界（未来与「刚刚」→ `ts + 1 分钟`、分钟桶、小时桶、天桶、超 30 天 → 次日本地零点、非法入参返回 0）；日期锚点与真实 `now` 的 `formatListTime` 400 组随机等价、相对时间在边界前 1 ms 不变且边界时刻必变、30 天阈值；`nextClockDelayMs` 取最早变化、`+1 ms` 对齐、上下限夹紧、跨天零点优先、不改入参；3,000 组随机输入对照穷举候选边界的独立参考模型；50,000 次相对变化计算与 2,000×500 个时间戳排程性能（实测各约 5 ms，阈值 500 ms）。
- 服务层扫描器专项（13 例，`services/FileSystemScanner.ets` 经 `core/FsPort` 注入内存 `FakeFs`）：全量扫描的目录缓存 / 签名 / 软链接跳过 / 非法名称过滤 / 进度回调；增量扫描仅子目录变化时父目录跳过且只重列变化目录；新增 / 删除 / 改名 / 整目录删除（`removedPaths` 与 `removedPrefixes`）；仅 touch 目录不产生 upsert；原地修改兜底（7 天内直接子文件触发重列、超窗口不触发）与近期子目录不触发父目录；子目录不可读 / 子项不可 stat 时保留旧缓存与旧签名（不误报删除）并登记权限异常；根目录失效 fatal（权限 / 不再是目录）与子目录失败不 fatal；排除规则（名称 / 绝对路径 / 相对片段）；取消令牌（预取消不访问文件系统、枚举中途取消不输出部分结果）；收录上限 `capped` 与目录深度上限；异常条数上限 40 与汇总条目；1,860 条全量约 130 ms、无变化增量 0 ms（0 次 `listFile`）。

- 无障碍语义与共享文案专项（4 例，`core/A11y.ets` 与 `common/Strings.ets`）：搜索框语义（匹配路径 / 范围组合，含空根名）；结果行语义（文件 / 文件夹、`friendlyPath` 不暴露 `/storage/Users/currentUser`、文件夹不读出大小、选中态与时间锚点）；侧栏索引位置四状态（需重新授权 / 不可访问 / 尚未扫描 / 文件数）叠加「正在更新索引」「当前已选中」、千分位总数与负数 / 非法入参回落、全部危险操作与取消 / 添加按钮文案精确断言；共享常量完整性（≥15 个、非空、无首尾空白、无连续空白、无重复、关键常量精确值）。

### 9.3 真机验证清单（建议）

- 首次添加桌面/文档/下载目录：Picker 可拉起、权限持久化成功、首次全量扫描与进度展示正常。
- 重启应用：`activatePermission` 自动激活、无需重新授权即可增量刷新；若手动撤销授权/重装或迁移设备，验证「需授权」横幅与重新授权流程。
- 添加文件夹内新增/删除/重命名文件后按 F5：结果正确；`Shift+F5` 完整重建可捕获目录 mtime 不变的原地修改。
- 打开文件、文件夹、在文件管理器中定位、复制路径/文件名；观察不同系统版本文件管理器定位回退是否生效。
- 复制文件：选中结果按 `Ctrl + C`（或右键「复制文件」、详情面板「复制文件」），到聊天窗口 / 文件管理器中粘贴，确认识别为文件并能发送 / 粘贴；再把磁盘上的源文件删除（不刷新索引）后复制，应提示文件不存在而非静默成功。
- 重命名：结果右键「重命名…」/ `F2` 打开对话框，默认只选中主文件名并保留扩展名；输入合法新名称回车后，磁盘文件、结果列表与详情路径立即更新，重启应用后索引仍显示新名称；同名、空名称、含 `/` 等非法输入被拦截并显示原因；对只读授权位置给出重新授权提示。
- 重命名弹窗（拆分后）：「关于」版本号与 MIT 全文展开正常；仅授予只读授权的位置改名时弹窗内出现复制进度条与「取消复制」，取消后原文件不变并提示「已取消重命名，原文件未改动」；弹窗打开期间按 `Esc` 关闭且焦点回到搜索框。
- 设置抽屉分区（拆分后）：索引位置卡片（状态徽标、友好路径、`文件 N · 文件夹 M`、耗时、重新授权/重建索引/移除与二次确认）、排除规则标签增删、异常与提示条目、外观三选一、索引信息统计与关于信息均与拆分前一致；窗口最大化后滚动可到达底部「关于」。
- 键盘模态守卫：重命名弹窗打开时按 `F5` 不应启动扫描（快照时间戳不变）、按 `Ctrl+K` 焦点仍留在弹窗输入框（继续输入的新字符进入重命名输入框而非搜索框）、按 `Ctrl+C` 不复制背后选中的文件；设置抽屉打开时按 `F5` / `Ctrl+K` 不穿透，仅 `Esc` 关闭。
- 键盘复制分流：选中结果后直接按 `Ctrl+C` 复制文件并提示「已复制文件…」；在搜索框内用 `Shift + ←/→` 或鼠标拖选查询文字后按 `Ctrl+C` 不再触发文件复制，粘贴到输入框得到的是所选文本。
- 服务层互斥守卫：批量刷新多个索引位置期间（F5），尝试重命名、移除索引位置、增删排除规则、清除异常均应提示正在更新索引/正在执行其他修改操作且索引状态不变；刷新结束后（含多个根目录之间）这些操作恢复正常；界面状态在根目录之间不闪烁为「空闲」。
- 停止扫描：对包含大量文件的索引位置触发首次全量扫描（或 Shift+F5），扫描过程中摘要栏右侧显示「停止」按钮，条目达到规模提示阈值后文案追加「（条目较多，可随时停止）」；点击后按钮变为「正在停止…」、状态变为「正在停止更新索引…」，随后 toast「已停止更新：…」并回到空闲；被中止的位置文件数 / 最近更新保持原值（仍为「尚未扫描」或上次结果），已索引的内容保持可搜索，重启后快照与停止前一致。多个位置批量扫描时在第二个位置停止：提示「已完成 1 个位置，「X」保持更新前的内容」，后续位置未开始。若在写入进度（「写入 x / y 项」）阶段点击停止，当前位置完整写入后停止，后续位置不再开始。
- 最近耗时：在索引设置抽屉中每个已扫描位置的卡片显示「· 耗时 xxx ms / x.x s」，尚未扫描的位置不显示耗时。
- 诊断信息：索引设置 →「索引信息」底部点击「复制诊断信息」，粘贴后应包含版本、生成时间、索引条目与三元组键、索引位置状态计数、最近保存状态与最新最多 5 条异常；`hdc shell hilog | grep FlashFind` 过滤可看到 `[scan]` / `[persist]` / `[rename]` / `[permission]` 场景日志，且其中不出现完整文件路径或文件名（只有 8 位路径哈希标识）。
- 错误码映射与提示：把一个已索引目录改名/删除后刷新（或让根目录指向不存在的路径），应看到横幅与异常列表显示「索引位置「…」不存在或已被移动」、标签为「路径不存在」；重新授权/改回路径后恢复。重命名时输入同目录已存在的名称，应提示「同一目录下已存在名为「xxx」的项目」；将磁盘文件删除后（不刷新索引）执行「复制文件」，应提示「文件已不存在，请按 F5 更新索引后重试」。
- 统一默认上限：索引条目超过 300 项时列表只渲染前 300 行，摘要栏显示「仅显示 300 项 · 缩小范围可看到更多」，搜索结果计数（total）仍为精确值。
- 删除已有根目录或拔除存储介质后启动：验证「不可访问」提示与旧索引仍可搜索。
- 手动破坏 `filesDir/flashfind-index.json`（写入非法 JSON）后启动：验证缓存损坏横幅、`.corrupt-*` 备份文件生成与空索引回退。
- 快照版本迁移：把 `flashfind-index.json` 的 `version` 改为 `0` 或 `2`（高于当前）后启动，应按顶层损坏隔离、回退空索引并提示「索引缓存损坏…」；`version` 保持 `1` 时正常加载、不出现迁移提示，且无变化重启不改写快照。
- 界面时钟刷新：侧栏「共 N 项 · X 分钟前更新」与设置抽屉「更新于 / 上次完整校验 X 前」在分钟边界附近（而非固定整 30 秒节拍）自动跳变；跨天零点后结果行的「今天 HH:MM」自动变为「昨天 HH:MM」；连续观察多个跨分钟边界时结果列表不出现整列重绘闪烁；切换到后台或退出后再返回，时间自动校正、无崩溃或定时器泄漏（保存回调不会在页面销毁后重新挂起定时器）。
- 无障碍与键盘焦点：开启读屏后聚焦搜索框、结果行、侧栏「全部位置」与各索引位置、添加文件夹、索引设置、刷新索引、移除确认按钮与设置抽屉「复制诊断信息 / 完整校验全部位置」，朗读内容与当前状态（范围根名、是否已选中、根状态与文件数、扫描中、异常计数）一致；结果行朗读不出现 `/storage/Users/currentUser` 等存储前缀且文件夹不读出大小；Tab / 方向键在侧栏项与结果行间移动时焦点可见，回车行为与鼠标点击一致。

### 9.4 静态检查与 CI 门槛（P2-6）

- **零依赖静态检查 `scripts/lint-sources.mjs`**（本地与 CI 共用，无第三方依赖）：
  ```bash
  node scripts/lint-sources.mjs --self-test   # 先验证 lint 自身规则（19 组样例）
  node scripts/lint-sources.mjs --list-rules  # 列出规则
  node scripts/lint-sources.mjs               # 扫描 entry/src/main/ets/**/*.ets 与 module.json5
  ```
  规则共 7 条：`no-console`（禁止 `console.*`，统一 `common/Log.ets`）、`no-empty-catch`（禁止空 `catch` / 空 `.catch()` 回调，必须有日志、提示或说明注释）、`no-any`（禁止 `any` 注解 / 断言）、`no-ts-ignore`（禁止 `@ts-ignore` / `@ts-nocheck` / `@ts-expect-error`）、`no-color-literal`（`components/` 与 `pages/` 禁止 `#hex` / `rgb()` / `rgba()` 字面量，统一 `common/Theme.ets`，仅 `Theme.ets` 自身允许定义常量）、`no-network`（禁止 `@kit.NetworkKit` / `@ohos.net.*` / `fetch` 引用，`module.json5` 不得申请 `ohos.permission.INTERNET`）、`hilog-in-log-only`（直接调用 `hilog` 仅允许 `common/Log.ets` 与 `entryability/`）。当前全仓 59 个 `.ets` 文件 0 处违规。
- **CI 门禁**：
  - `.github/workflows/ci.yml`（push `main` / Pull Request）：仅运行 lint 规则自测 + 全仓静态检查（仅需 Node，无需下载 Command Line Tools，数十秒内完成）。
  - `.github/workflows/release.yml`（`v*` tag / 手动触发）：构建签名前依次执行静态检查（自测 + 全仓）与 `scripts/run-core-tests.mjs`（210 个用例，含 60k / 200k 查询、200k×200k 求交、服务层扫描器 1,860 条全量 / 增量等性能阈值断言），任一失败即中止发布。
- 说明：`hvigorw` / CLT 未提供可独立运行的 ArkTS CodeLinter CLI（本机 DevEco 26 的 `tools/` 下无 `codelinter`），因此以仓库内零依赖 lint 承担同等门禁职责，并额外覆盖项目特有的隐私约束（`no-network` / `hilog-in-log-only`）。
- 最大窗口/最小窗口(1024×640)、高 DPI 缩放下三栏与详情面板排版。

---

## 10. 已知限制与可扩展方向

- 增量扫描基于目录 mtime 与直接子项签名，无法发现“目录 mtime 未变但文件内容/文件 mtime 原地变化”的情况，需要 `Shift+F5` 完整重建；可演进为定期后台全量校验或使用系统文件变更通知（若后续版本开放）。
- 规模保护目前为「软提示 + 硬上限」：扫描过程中发现条目达到 50,000 条时提示可随时停止，达到 300,000 条时停止收录并登记 `SCAN_LIMIT`；尚未实现扫描前的条目预估与确认对话框（预估需要对目录做一遍轻量统计，成本接近扫描本身）。
- JSON 快照在数十万级记录下体积与写入耗时偏大，可改为二进制/分片快照，并将写入放到 TaskPool/Worker。
- 暂未支持自定义文件类型规则、索引位置内的多目录选择（2in1 Picker 限制每次 1 个）、结果列表的拖拽/多选操作、文件内容全文检索（需额外权限与独立内容索引，注意隐私与存储成本）。
- 当前仅面向 `2in1`；如需适配手机/平板，可调整 `deviceTypes`、侧栏折叠与详情面板弹出方式，核心逻辑与权限模型可直接复用。
- 重命名依赖授权目录的写入能力：部分系统中文件夹授权允许读写文件内容但拒绝直接 `rename`（返回 `13900012`），此时文件改名回退为同目录流式复制 + 校验 + 删除原文件：重命名弹窗显示复制进度并可取消，新文件的修改时间变为改名时间（索引同步为磁盘真实 mtime）；复制 / 删除中途进程被杀时，下次启动按重命名日志自动回滚未提交副本或完成索引迁移。该回退不保留硬链接与扩展属性；文件夹改名与仅大小写改名在该环境下仍需到文件管理器中操作。
- 文件关联类型由系统默认应用决定；MIME 表覆盖常见文档/图片/音视频/压缩包，未知类型退回 `application/octet-stream`。
- 复制文件依赖系统剪贴板的 URI 授权机制与接收应用对文件粘贴的支持，且一次仅复制当前选中的单个文件/文件夹（多选批量复制尚未支持）；仅接受文本/图片的输入框可能忽略文件 URI，此时可打开文件或改用「复制完整路径」。
- 无障碍语义目前覆盖搜索框、结果行、侧栏与设置抽屉的主要可点击 / 可聚焦控件（语义生成逻辑由 `core/A11y.ets` 单测覆盖），装饰性文本与次级说明未逐一标注；读屏实际朗读效果仍需按 §9.3 清单在真机 / 模拟器上确认。
- 服务层自动化测试边界：`FileSystemScanner` 已通过 `core/FsPort` 注入内存文件系统在 Node 侧完整覆盖；`Persistence`（依赖真实临时文件 / TaskPool）、`IndexService`（编排 Service 与系统权限）、`PermissionService` / `FileActions`（Picker / 剪贴板 / 文件管理器）与 ArkUI 组件仍依赖 §9.3 真机验证清单。完整集成自动化需引入 `ohosTest`（hypium）或把 `hdc uitest` 真机流程脚本化，需在具备稳定模拟器 / 真机的环境中进行。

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
