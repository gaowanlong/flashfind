# 闪搜 FlashFind v1.4.2 发布说明

面向 **HarmonyOS PC（2in1 / 桌面形态）** 的本地文件快速搜索工具。本版本是一次大规模质量与可靠性更新：依据 2027-01-01 代码评估报告，完成全部可自动化的改进项（P0-1 ~ P0-4、P1-1 ~ P1-10、P2-1、P2-3 ~ P2-6；P2-2 经核实无需改动），覆盖数据安全、性能与响应性、可维护性、可测试性、可观测性、隐私加固、文案集中与无障碍。

完整变更条目见仓库根目录 [`CHANGELOG.md`](../CHANGELOG.md) 的 `[1.4.2]` 节（17 组条目，含每项测试与验证结果）。

## 本版更新

### 1. 数据安全与可靠性（P0）

- **快照加载逐条校验与损坏隔离（P0-1）**：`core/SnapshotSchema.ets` 对快照做两级校验——顶层非法整份判损坏并隔离为 `*.corrupt-<时间戳>`，单条坏记录 / 重复路径 / 非法根目录逐条剔除并计数，不再让一条坏记录导致每次启动初始化失败；快照拒绝含 `.` / `..` 路径段的记录、根目录与目录缓存。
- **持久化写入完整性（P0-2）**：新增 `core/ChunkWrite.ets`（1 MiB 分块写、短写循环补齐、返回值越界 / 中断判定）、`services/SnapshotWriter.ets`（TaskPool 工作线程编码与写盘）与 `core/SaveScheduler.ets`（合并去抖 400 ms、最长等待 3 s、在途互斥）；临时文件 → `fsync` → 大小校验 → `rename` 原子替换，写入失败返回状态而不抛错；启动时不再无条件重写快照。
- **重命名回退路径加固（P0-3）**：系统拒绝直接 `rename` 时的「复制 + 校验 + 删除原文件」回退路径补齐真实 mtime / size、临时文件命名、重命名日志（`core/RenameJournal.ets`）与启动恢复判定（崩溃后回滚未提交副本或完成索引迁移），复制进度可取消，清理失败明确提示手动删除路径。
- **扫描上限与可取消（P0-4 / P1-6）**：新增 `core/ScanBudget.ets`（`MAX_SCAN_RECORDS = 300000` 上限，超出登记 `SCAN_LIMIT` 异常并停止收录）与 `core/ScanControl.ets`（取消令牌、按阶段裁决取消、批量停止汇总文案、50,000 条规模提示），扫描过程中可随时停止。

### 2. 性能与响应性（P0-4 / P2-5）

- **搜索与索引应用移出 UI 线程**：多词倒排求交（`core/PostingOps.ets`）、有界 Top-K 堆（`core/TopK.ets`，O(n log K) 取代全量排序）、协作式检索 `searchCooperative`（每 20,000 候选让出事件循环并检查取消）与扫描结果分批应用（每批 2,000 条 + `APPLYING` 进度）；墓碑达到阈值时在空闲时分批重建索引（`compactCooperative`），不再阻塞扫描 / 检索 / 重命名路径。
- **界面时钟按边界刷新**：不再每 30 秒广播 `nowMs` 重算全部可见结果行；新增 `core/ClockPolicy.ets`，结果行只接收每天变化一次的日期锚点 `dayAnchorMs`，相对时间（侧栏、设置抽屉）按真实文案变化边界单次 `setTimeout` 排程（分钟 / 整点 / 整日 / 次日零点边界，`[250 ms, 60 s]` 夹紧）。

### 3. 正确性与体验（P1-3 / P1-4 / P1-5）

- **服务层互斥守卫**：新增 `core/OperationGate.ets` 单写者租约（批量扫描 / 单根扫描 / 修改类操作互斥、令牌严格递增不复用、过期令牌无效），并发约束不再只靠 UI 层；扫描期间重命名、移除位置、增删排除规则等操作会提示「正在更新索引 / 正在执行其他修改操作」。
- **键盘事件路由与模态守卫**：新增 `core/KeyRouting.ets` 纯函数统一裁决（重命名弹窗打开时仅 `Esc` 关闭、设置抽屉仅 `Esc` 关闭、搜索框存在文本选区时 `Ctrl+C` 复制文本、无选区时复制选中文件），修复弹窗打开时快捷键穿透问题。
- **原地修改兜底**：新增 `core/ScanPolicy.ets`——距上次完整校验 ≥ 24 小时自动升级为完整校验；目录 mtime 未变但存在 7 天内修改过的直接子文件时强制重列该目录；设置抽屉显示「上次完整校验 X 前」并提供「完整校验全部位置」（`Shift + F5`）。

### 4. 可维护性（P1-1 / P1-2 / P2-3 / P2-4）

- **页面与设置抽屉拆分**：新增 `services/IndexController.ets`（`IndexHost` 回调 + 扫描 / 根目录 / 排除 / 异常流程编排）、`components/RenameDialog.ets`（自持状态重命名弹窗）、`components/settings/*` 分区子组件与 `core/Notices.ets`（顶部横幅派生纯函数），`pages/Index.ets` 与 `SettingsPanel.ets` 大幅瘦身。
- **错误码与阈值收拢**：新增 `core/FileErrors.ets`（权限码集合、错误码映射、扫描 / 重命名 / 文件操作文案、异常标签与级别）与 `core/Limits.ets`（检索上限、异常上限、扫描深度 / 条目上限、批大小、日志保留期等统一阈值）。
- **快照版本迁移链**：`core/SnapshotSchema.ets` 新增 `migrateSnapshot(raw, targetVersion, steps?)` 逐版本迁移旧快照，迁移后自动写回并登记修复提示，未来格式升级不再整份重建。
- **内部对象副本安全**：新增 `Models.cloneIssue`，`IndexService.getIssues()` 逐条深拷贝倒序返回，`buildSnapshot()` 复制数组，避免内部可变对象外泄。

### 5. 可测试性与质量门槛（P1-7 / P2-6）

- **服务层扫描器单测**：新增 `core/FsPort.ets` 端口抽象与 `services/SystemFs.ets` 生产适配器，`FileSystemScanner` 不再直接依赖系统 Kit；Node 单测经内存 `FakeFs` 注入覆盖 13 组扫描器用例（全量 / 增量 / 新增删除改名 / 整目录删除 / 权限失败保留旧缓存 / 根目录 fatal / 排除规则 / 取消 / 收录与深度上限 / 异常上限 / 性能）。
- **静态检查与 CI 门槛**：新增零依赖 `scripts/lint-sources.mjs`（7 条规则：`no-console`、`no-empty-catch`、`no-any`、`no-ts-ignore`、`no-color-literal`、`no-network`、`hilog-in-log-only`，带 19 组规则自测），全仓 59 个 `.ets` 文件 0 处违规；新增 `.github/workflows/ci.yml`，并在 `release.yml` 构建签名前执行静态检查与全部单测。

### 6. 可观测性与隐私（P1-8 / P1-9 / P2-1）

- **统一日志与诊断信息**：新增 `common/Log.ets`（固定 domain / tag 的 `hilog` 包装，只记场景、错误码、rootId 与路径哈希前 8 位，不记完整路径与文件名）并在重命名 / 扫描 / 持久化 / 权限 / 文件操作失败分支埋点；新增 `core/Diagnostics.ets` 与设置抽屉「复制诊断信息」按钮，一键复制版本、统计、位置状态与最近异常。
- **隐私残留与路径安全**：新增 `core/SnapshotRetention.ets`，启动时清理历史损坏隔离文件（仅保留最新 1 份），减少含文件名的敏感元数据留存；`PermissionService.toOpenableUri` 拼接前折叠 `.` / `..` 路径段；清理未使用的 `IndexService.rebuildStructures / displayRootName / childPath / clearGlobalIssues` 接口。

### 7. 文案集中与无障碍（P1-10）

- **共享文案**：新增 `common/Strings.ets`（15 个共享常量），跨组件按钮 / 标题 / 剪贴板提示统一引用。
- **读屏语义**：新增 `core/A11y.ets`（12 个纯函数），为搜索框、结果行、侧栏「全部位置」与各索引位置、添加文件夹、设置抽屉「复制诊断信息 / 完整校验全部位置」及重新授权 / 重建索引 / 移除（含确认与取消）按钮补齐 `accessibilityText` / `accessibilityDescription` / `focusable` / `accessibilityLevel`；结果行朗读使用友好路径（不暴露 `/storage/Users/currentUser`），文件夹不读出大小。

## 下载产物

| 文件 | 适用对象 | 说明 |
| --- | --- | --- |
| `flashfind-1.4.2-signed.app.zip` | **鸿蒙 PC / 2in1 用户（推荐）** | 内含 `flashfind-1.4.2-signed.app`：已用 Developer ID 证书 + Developer ID Profile 签名，不绑定设备 UDID，可本地安装。GitHub Release 不允许上传 `.app` 扩展名附件，故以 zip 原样封装，**下载后解压即得 `.app`**（`.app` 本身是安装包，不要再解压它） |
| `flashfind-1.4.2-unsigned.hap` | 模拟器 / 开发者 | 只能直接装模拟器（模拟器不校验签名）；真机可用 DevEco Studio 26 打开工程自动签名 |
| `SHA256SUMS` | 校验用 | 以上两个附件的 SHA-256 |

本 Release 的附件由 **GitHub Actions 在 Linux 构建机上重新编译并签名**（推送 `v1.4.2` tag 触发，见 [`.github/workflows/release.yml`](https://github.com/gaowanlong/flashfind/blob/main/.github/workflows/release.yml)）。实际 SHA-256 以附件 `SHA256SUMS` 为准，发布页末尾的「本次构建」一节会自动附上；下面为校验命令：

```bash
# 下载三个附件后，在同一目录执行
sha256sum -c SHA256SUMS        # Linux
shasum -a 256 -c SHA256SUMS    # macOS
```

> 签名（ECDSA）与打包时间戳带有随机性，不同次构建的字节不会完全一致，属正常现象；以本 Release 附带的 `SHA256SUMS` 为准即可。

## 鸿蒙 PC 本地安装 `.app` 步骤

1. 系统要求：**HarmonyOS 7.0.0.130 SP9 及以上**（API 26.0.1+），并将「华为应用市场」更新到最新版。
2. 打开安装开关：**设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」**。
3. 下载 `flashfind-1.4.2-signed.app.zip` 并解压，得到 `flashfind-1.4.2-signed.app`，**双击安装**，系统会校验 Developer ID 签名与安装包完整性。
   - 已安装旧版本（v1.0.0 ～ v1.4.1）的用户可直接覆盖安装，本地索引、授权记录与界面设置会保留；升级后首次启动会按 v1.4.2 的快照校验与隔离规则重新校验一次索引缓存。
4. 打开「闪搜 FlashFind」→ 左侧「索引设置」滚动到底部可查看「关于」中的版本号 `v1.4.2`、作者、版权与 MIT 协议全文。

> 说明：用 Developer ID 签名的应用不允许提交上架华为应用市场；本应用以 `.app` 安装包形式通过 GitHub Release 分发。
> `.app` 需要 HarmonyOS 7.0.0.130 SP9+，更早的系统版本无法安装，请改用「未签名 HAP + DevEco Studio 自动签名」路线（见 README §11.3）。

## 模拟器 / 开发者使用未签名 HAP

```bash
hdc install -r flashfind-1.4.2-unsigned.hap
hdc shell aa start -a EntryAbility -b com.longge.flashfind
```

（以上命令可直接装到 2in1 模拟器；真机需要先签名，见仓库 `README.md` §11。）

## 更新内容摘要

- **版本**：`AppScope/app.json5` 升至 `versionName: 1.4.2` / `versionCode: 1040200`；`AppInfo.APP_VERSION_FALLBACK` 同步为 `1.4.2`
- **新增模块**：`core/` 下 `SnapshotSchema`（由持久化层抽出并增强）、`ChunkWrite`、`SaveScheduler`、`RenameJournal`、`TopK`、`PostingOps`、`ScanBudget`、`KeyRouting`、`OperationGate`、`ScanControl`、`Limits`、`FileErrors`、`Notices`、`ScanPolicy`、`SnapshotRetention`、`Diagnostics`、`ClockPolicy`、`A11y`、`FsPort`；`services/` 下 `IndexController`、`SystemFs`、`SnapshotWriter`；`common/` 下 `Log`、`Strings`；`components/` 下 `RenameDialog`、`settings/*`；`scripts/lint-sources.mjs`；`.github/workflows/ci.yml`
- **文档**：`README.md` 同步项目结构、模块职责、关键接口与流程、性能 / 权限 / 桌面交互注意点、测试列表与静态检查章节，版本信息更新为 `1.4.2`；`CHANGELOG.md` 新增 `[1.4.2]` 完整条目
- **验证**：核心逻辑与服务层单测 **210/210 通过**（v1.4.1 为 26 项）；静态检查规则自测 19/19、全仓 59 个 `.ets` 文件 0 处违规；API 26 release 构建通过
- **模拟器验证范围**：条目中标注「模拟器端到端」的各轮（P0-1 ~ P0-4、P1-1 ~ P1-4、P1-6 等）已在 HarmonyOS 6.1.1 / API 24 的 2in1 模拟器上实测通过；后续轮次（P1-5、P1-8、P1-9 + P2-1、P2-3 + P2-4、P2-5、P1-7 + P2-6、P1-10）以单元测试、静态检查与 API 26 release 构建验证，新增的时钟边界刷新、扫描器真实文件系统扫描与无障碍朗读需按 `README.md` §9.3 在设备上复核

### 已知限制

- 在拒绝直接 `rename` 的系统版本上，文件改名回退为复制 + 删除（已加固：临时名、日志与启动恢复、可取消）；文件夹改名与仅大小写改名需在文件管理器中操作
- 索引与搜索只涉及文件名 / 路径，不检索文件内容
- 增量扫描依赖目录 mtime 与直接子项签名；7 天内修改过的直接子文件会自动重列，更早的原地修改可通过 `Shift + F5` 完整校验捕获（另有 24 小时自动完整校验兜底）
- 无障碍语义覆盖搜索框、结果行、侧栏与设置抽屉的主要可点击 / 可聚焦控件，装饰性文本与次级说明未逐一标注；读屏实际朗读效果需按 `README.md` §9.3 在设备上确认
