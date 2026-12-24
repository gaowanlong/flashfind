# 闪搜 FlashFind v1.1.0 发布说明

面向 **HarmonyOS PC（2in1 / 桌面形态）** 的本地文件快速搜索工具。本版本在 v1.0.0 基础上新增**深色模式**，并修复、增强**双击打开结果文件**。

完整变更条目见仓库根目录 [`CHANGELOG.md`](../CHANGELOG.md) 的 `[1.1.0]` 节。

## 本版亮点

### 1. 深色模式

- 全新语义色板：`resources/base/element/color.json`（浅色）与 `resources/dark/element/color.json`（深色）一一对应，覆盖背景、三栏容器、描边、文本层级、强调色、状态色、遮罩/阴影与文件类型徽标；全部界面组件已移除硬编码颜色。
- **默认跟随系统深浅色**：在系统设置切换外观时，应用无需重启即自动切换。
- **可手动固定**：打开「索引设置 → 外观」，可选择 **跟随系统 / 浅色 / 深色**，切换立即生效并记住选择（下次启动仍生效）。
- 深色下提亮蓝色强调、琥珀/红色提示色，徽标改用低饱和深色底，保证对比度与可读性；启动窗口背景同步适配。

### 2. 双击打开文件

- 修复此前单击与双击手势竞争导致 **2in1 上双击经常不触发** 的问题：改为在点击事件内按「同一行两次点击间隔 ≤ 400ms」判定双击，单击选中保持零延迟，连续三击不会误触发两次。
- **打开成功**：按扩展名匹配默认应用（内置 80+ 常见类型的 MIME 映射：PDF / Office / 文本 / 图片 / 视频 / 音频 / 压缩包 / 常见源码等）。
- **自动重试**：带 MIME 的 `viewData` 拉起失败时，自动去掉 `type` 再试一次（部分文件只能按后缀匹配应用）。
- **不再无反应**：仍没有可打开的应用时，自动在文件管理器中显示所在目录并 toast 说明原因。
- 双击文件夹 = 用文件管理器打开该文件夹；`Enter`、右键「打开」与详情面板「打开」按钮行为一致。

## 下载产物

| 文件 | 适用对象 | 说明 |
| --- | --- | --- |
| `flashfind-1.1.0-signed.app.zip` | **鸿蒙 PC / 2in1 用户（推荐）** | 内含 `flashfind-1.1.0-signed.app`：已用 Developer ID 证书 + Developer ID Profile 签名，不绑定设备 UDID，可本地安装。GitHub Release 不允许上传 `.app` 扩展名附件，故以 zip 原样封装，**下载后解压即得 `.app`**（`.app` 本身是安装包，不要再解压它） |
| `flashfind-1.1.0-unsigned.hap` | 模拟器 / 开发者 | 只能直接装模拟器（模拟器不校验签名）；真机可用 DevEco Studio 26 打开工程自动签名 |
| `SHA256SUMS` | 校验用 | 以上两个附件的 SHA-256 |

本 Release 的附件由 **GitHub Actions 在 Linux 构建机上重新编译并签名**（推送 `v1.1.0` tag 触发，见 [`.github/workflows/release.yml`](https://github.com/gaowanlong/flashfind/blob/main/.github/workflows/release.yml)）。实际 SHA-256 以附件 `SHA256SUMS` 为准，发布页末尾的「本次构建」一节会自动附上；下面为校验命令：

```bash
# 下载三个附件后，在同一目录执行
sha256sum -c SHA256SUMS        # Linux
shasum -a 256 -c SHA256SUMS    # macOS
```

> 签名（ECDSA）与打包时间戳带有随机性，不同次构建的字节不会完全一致，属正常现象；以本 Release 附带的 `SHA256SUMS` 为准即可。

## 鸿蒙 PC 本地安装 `.app` 步骤

1. 系统要求：**HarmonyOS 7.0.0.130 SP9 及以上**（API 26.0.1+），并将「华为应用市场」更新到最新版。
2. 打开安装开关：**设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」**。
3. 下载 `flashfind-1.1.0-signed.app.zip` 并解压，得到 `flashfind-1.1.0-signed.app`，**双击安装**，系统会校验 Developer ID 签名与安装包完整性。
   - 已安装 v1.0.0 的用户可直接覆盖安装，本地索引与授权记录会保留。
4. 打开「闪搜 FlashFind」：
   - 深色模式：默认跟随系统；也可在「索引设置 → 外观」固定为 浅色 / 深色。
   - 双击结果行即可打开文件；若系统没有可打开该类型的应用，会在文件管理器中显示所在目录并提示。

> 说明：用 Developer ID 签名的应用不允许提交上架华为应用市场；本应用以 `.app` 安装包形式通过 GitHub Release 分发。
> `.app` 需要 HarmonyOS 7.0.0.130 SP9+，更早的系统版本无法安装，请改用「未签名 HAP + DevEco Studio 自动签名」路线（见 README §11.3）。

## 模拟器 / 开发者使用未签名 HAP

```bash
hdc install -r flashfind-1.1.0-unsigned.hap
hdc shell aa start -a EntryAbility -b com.longge.flashfind
```

（以上命令可直接装到 2in1 模拟器；真机需要先签名，见仓库 `README.md` §11。）

## 更新内容摘要

- **深色模式**：语义色板 + `resources/dark` 资源限定词；默认跟随系统；「索引设置 → 外观」支持 跟随系统 / 浅色 / 深色 并持久化
- **双击打开**：修复 2in1 双击不触发；80+ 扩展名 MIME 映射；带/不带 `type` 两次尝试；失败回退文件管理器并提示
- 其余功能与 v1.0.0 一致：本地索引与增量更新、即时搜索与查询语法、类型/时间/大小筛选、排序、定位与复制、排除规则、异常提示与桌面端布局

详见 [`CHANGELOG.md`](../CHANGELOG.md)。

## 反馈

遇到安装失败、签名校验不通过、深色配色看不清或双击打开异常，请附上系统版本（设置 > 关于本机）、错误截图与现象描述提 Issue。
