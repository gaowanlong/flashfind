# 闪搜 FlashFind v1.4.1 发布说明

面向 **HarmonyOS PC（2in1 / 桌面形态）** 的本地文件快速搜索工具。本版本为版权与开源合规更新：**应用内新增「关于」信息，仓库采用 MIT License 开源，补齐作者与版权声明**；搜索、重命名与界面功能与 v1.4.0 一致。

完整变更条目见仓库根目录 [`CHANGELOG.md`](../CHANGELOG.md) 的 `[1.4.1]` 节。

## 本版更新

### 1. 应用内「索引设置 → 关于」

- 打开左侧「索引设置」滚动到底部即可看到「关于」卡片：应用名 **闪搜 FlashFind**、版本徽标 `v1.4.1`、作者 `Allen Gao <gaowanlong@gmail.com>`、版权 `© 2026 Allen Gao`、开源协议 `MIT License`。
- 点击「查看全文」可展开完整的 MIT 协议文本，再次点击收起；作者、版权与协议文本均支持选中复制。
- 版本徽标运行时通过 `bundleManager.getBundleInfoForSelfSync` 读取包信息中的 `versionName`，界面不硬编码版本号；仅在读取失败的环境回退到内置兜底值。

### 2. 开源协议与版权声明

- 仓库根目录新增 [`LICENSE`](../LICENSE)：标准 MIT License，版权声明 `Copyright (c) 2026 Allen Gao <gaowanlong@gmail.com>`。
- `oh-package.json5` 与 `entry/oh-package.json5` 补充 `author: "Allen Gao <gaowanlong@gmail.com>"` 与 `license: "MIT"`。
- 新增 `entry/src/main/ets/common/AppInfo.ets` 集中维护应用名、标语、版本兜底值、作者、版权与协议全文；应用内展示的 MIT 全文与 `LICENSE` 逐字一致。
- `README.md` 顶部信息补充版本、作者与许可，并新增「12. 开源许可与版权」章节说明各落点与维护方式。

## 下载产物

| 文件 | 适用对象 | 说明 |
| --- | --- | --- |
| `flashfind-1.4.1-signed.app.zip` | **鸿蒙 PC / 2in1 用户（推荐）** | 内含 `flashfind-1.4.1-signed.app`：已用 Developer ID 证书 + Developer ID Profile 签名，不绑定设备 UDID，可本地安装。GitHub Release 不允许上传 `.app` 扩展名附件，故以 zip 原样封装，**下载后解压即得 `.app`**（`.app` 本身是安装包，不要再解压它） |
| `flashfind-1.4.1-unsigned.hap` | 模拟器 / 开发者 | 只能直接装模拟器（模拟器不校验签名）；真机可用 DevEco Studio 26 打开工程自动签名 |
| `SHA256SUMS` | 校验用 | 以上两个附件的 SHA-256 |

本 Release 的附件由 **GitHub Actions 在 Linux 构建机上重新编译并签名**（推送 `v1.4.1` tag 触发，见 [`.github/workflows/release.yml`](https://github.com/gaowanlong/flashfind/blob/main/.github/workflows/release.yml)）。实际 SHA-256 以附件 `SHA256SUMS` 为准，发布页末尾的「本次构建」一节会自动附上；下面为校验命令：

```bash
# 下载三个附件后，在同一目录执行
sha256sum -c SHA256SUMS        # Linux
shasum -a 256 -c SHA256SUMS    # macOS
```

> 签名（ECDSA）与打包时间戳带有随机性，不同次构建的字节不会完全一致，属正常现象；以本 Release 附带的 `SHA256SUMS` 为准即可。

## 鸿蒙 PC 本地安装 `.app` 步骤

1. 系统要求：**HarmonyOS 7.0.0.130 SP9 及以上**（API 26.0.1+），并将「华为应用市场」更新到最新版。
2. 打开安装开关：**设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」**。
3. 下载 `flashfind-1.4.1-signed.app.zip` 并解压，得到 `flashfind-1.4.1-signed.app`，**双击安装**，系统会校验 Developer ID 签名与安装包完整性。
   - 已安装旧版本（v1.0.0 ～ v1.4.0）的用户可直接覆盖安装，本地索引、授权记录与界面设置会保留。
4. 打开「闪搜 FlashFind」→ 左侧「索引设置」滚动到底部即可查看「关于」中的版本号、作者、版权与 MIT 协议全文。

> 说明：用 Developer ID 签名的应用不允许提交上架华为应用市场；本应用以 `.app` 安装包形式通过 GitHub Release 分发。
> `.app` 需要 HarmonyOS 7.0.0.130 SP9+，更早的系统版本无法安装，请改用「未签名 HAP + DevEco Studio 自动签名」路线（见 README §11.3）。

## 模拟器 / 开发者使用未签名 HAP

```bash
hdc install -r flashfind-1.4.1-unsigned.hap
hdc shell aa start -a EntryAbility -b com.longge.flashfind
```

（以上命令可直接装到 2in1 模拟器；真机需要先签名，见仓库 `README.md` §11。）

## 更新内容摘要

- **版本**：`AppScope/app.json5` 升至 `versionName: 1.4.1` / `versionCode: 1040100`；`AppInfo.APP_VERSION_FALLBACK` 同步为 `1.4.1`
- **关于界面**：`SettingsPanel.ets` 新增「关于」卡片（应用名 / 版本徽标 / 作者 / 版权 / 协议 / 展开收起全文），字号与配色沿用现有主题令牌
- **许可与元数据**：新增根目录 `LICENSE`（MIT）、`common/AppInfo.ets`；两个 `oh-package.json5` 补充 `author` / `license`
- **文档**：`README.md` 新增 §12「开源许可与版权」，同步顶部版本信息与安装说明中的最新包名；`CHANGELOG.md` 新增 `[1.4.1]` 条目
- **验证**：核心单测 26 项全部通过；DevEco Studio 26.0.1（API 26）与 API 24 工具链 release 构建通过；API 24 2in1 模拟器实测「关于」卡片显示、MIT 协议展开 / 收起，并将兜底版本临时改为 `0.0.0-test` 重装确认界面仍显示包信息中的 `v1.4.0`（版本号来自包信息而非硬编码）

### 已知限制

- 与 v1.4.0 相同：在拒绝直接 `rename` 的系统版本上，文件改名回退为复制 + 删除；文件夹改名与仅大小写改名需在文件管理器中操作
- 索引与搜索只涉及文件名 / 路径，不检索文件内容
