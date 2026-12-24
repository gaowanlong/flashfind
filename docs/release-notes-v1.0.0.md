# 闪搜 FlashFind v1.0.0 发布说明

面向 **HarmonyOS PC（2in1 / 桌面形态）** 的本地文件快速搜索工具：本地索引、输入即搜、筛选排序、打开 / 定位文件、排除目录，类似 Everything。数据全部留在本机应用沙箱，不联网、不上传任何文件名或路径。

完整变更条目见仓库根目录 [`CHANGELOG.md`](../CHANGELOG.md) 的 `[1.0.0]` 节。

## 下载产物

| 文件 | 适用对象 | 说明 |
| --- | --- | --- |
| `flashfind-1.0.0-signed.app.zip` | **鸿蒙 PC / 2in1 用户（推荐）** | 内含 `flashfind-1.0.0-signed.app`：已用 Developer ID 证书 + Developer ID Profile 签名，不绑定设备 UDID，可本地安装。GitHub Release 不允许上传 `.app` 扩展名附件，故以 zip 原样封装，**下载后解压即得 `.app`**（`.app` 本身是安装包，不要再解压它） |
| `flashfind-1.0.0-unsigned.hap` | 模拟器 / 开发者 | 只能直接装模拟器（模拟器不校验签名）；真机可用 DevEco Studio 26 打开工程自动签名 |
| `SHA256SUMS` | 校验用 | 以上两个附件的 SHA-256 |

本 Release 的附件由 **GitHub Actions 在 Linux 构建机上重新编译并签名**（推送 `v1.0.0` tag 触发，见 [`.github/workflows/release.yml`](https://github.com/gaowanlong/flashfind/blob/main/.github/workflows/release.yml)）。实际 SHA-256 以附件 `SHA256SUMS` 为准，发布页末尾的「本次构建」一节会自动附上；下面为校验命令：

```bash
# 下载三个附件后，在同一目录执行
sha256sum -c SHA256SUMS        # Linux
shasum -a 256 -c SHA256SUMS    # macOS
```

> `.app` 的签名（ECDSA）与打包时间戳带有随机性，不同次构建的字节不会完全一致，属正常现象；以本 Release 附带的 `SHA256SUMS` 为准即可。

## 鸿蒙 PC 本地安装 `.app` 步骤

1. 系统要求：**HarmonyOS 7.0.0.130 SP9 及以上**（API 26.0.1+），并将「华为应用市场」更新到最新版。
2. 打开安装开关：**设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」**。
3. 下载 `flashfind-1.0.0-signed.app.zip` 并解压，得到 `flashfind-1.0.0-signed.app`，**双击安装**，系统会校验 Developer ID 签名与安装包完整性。
4. 打开「闪搜 FlashFind」，在左侧栏通过系统文件夹选择器授权要建立索引的目录，等待首次扫描完成即可搜索。

> 说明：用 Developer ID 签名的应用不允许提交上架华为应用市场；本应用以 `.app` 安装包形式通过 GitHub Release 分发。
> `.app` 需要 HarmonyOS 7.0.0.130 SP9+，更早的系统版本无法安装，请改用「未签名 HAP + DevEco Studio 自动签名」路线（见 README §11.3）。

## 模拟器 / 开发者使用未签名 HAP

```bash
hdc install -r flashfind-1.0.0-unsigned.hap
hdc shell aa start -a EntryAbility -b com.longge.flashfind
```

（以上命令可直接装到 2in1 模拟器；真机需要先签名，见仓库 `README.md` §11。）

## 更新内容摘要

- 索引：Picker 授权文件夹 → 全量扫描 → `F5` 增量刷新 / `Shift+F5` 重建；排除规则可增删
- 搜索：110ms 防抖即时搜索，文件名 / 路径两种范围，相关度评分与命中高亮
- 查询语法：引号短语、`-否定`、`name:`、`path:`、`ext:`、`kind:`、`size:`、`date:`、`after:`、`before:`
- 筛选：类型、修改时间、大小、索引位置；排序：相关度、名称、修改时间、大小、类型
- 操作：打开、在文件管理器中定位、复制路径 / 文件名、右键菜单；三栏桌面布局与全键盘导航
- 异常提示：授权失效、目录不可访问、缓存损坏隔离回退、索引写入失败、查询语法纠错
- 签名分发：`scripts/sign-app.sh`（Developer ID 签名 + `.app` 打包 + 双重 `verify-app` 校验）；GitHub Actions 推送 tag 自动构建并发布带签名的 Release 附件

详见 [`CHANGELOG.md`](../CHANGELOG.md)。

## 反馈

遇到安装失败、签名校验不通过或索引异常，请附上系统版本（设置 > 关于本机）、错误截图与现象描述提 Issue。
