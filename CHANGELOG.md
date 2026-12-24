# 更新日志（Changelog）

本项目遵循 [语义化版本](https://semver.org/lang/zh-CN/)。每个版本的条目即 GitHub Release 说明的来源
（发布说明文件见 `docs/release-notes-v<版本>.md`）。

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

[1.0.0]: https://github.com/gaowanlong/flashfind/releases/tag/v1.0.0
