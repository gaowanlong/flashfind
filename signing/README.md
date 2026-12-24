# signing/ — 本机签名材料（不提交到 Git）

这个目录只提交本说明文件；其余内容全部被根目录 `.gitignore` 排除。

| 文件 | 来源 | 是否入库 |
| --- | --- | --- |
| `flashfind.p12` | `scripts/gen-keys.sh` 生成的 ECC P-256 密钥库 | 否（私钥） |
| `flashfind.csr` | `scripts/gen-keys.sh` 生成的证书请求 | 否 |
| `credentials.txt` | `scripts/gen-keys.sh` 写入的密钥库/密钥密码与别名 | 否（密码） |
| `flashfind.cer` | AGC「证书管理」上传 `.csr` 后下载的**调试证书**（含证书链，3 张） | 否 |
| `flashfind.p7b` | AGC「HAP Provision Profile 管理」申请的**调试 Profile** | 否（含设备 UDID 列表） |
| `flashfind-developerid.cer` | 开发者中心「证书 → 新增证书」类型选 **Developer ID证书** → 上传 `flashfind.csr` → 下载（含证书链） | 否 |
| `flashfind-developerid.p7b` | 开发者中心「Profile → 添加」类型选 **Developer ID** → 选上面的证书 → 下载 | 否 |
| `developer-id-email.txt` | 本机按模板填好的 Developer ID 权限申请邮件草稿（发到 `agconnect@huawei.com`） | 否（含个人信息） |

为什么这些文件不能提交：`.p12` 与密码一旦公开，任何人都能以你的开发者身份给
`com.longge.flashfind` 签名；`.p7b` 则暴露设备 UDID 白名单。

## 申请调试证书与 Profile（一次性，约 5 分钟）

前置：已登录华为开发者账号；在 AppGallery Connect「我的项目」里已创建应用，包名
**必须是 `com.longge.flashfind`**（与 `AppScope/app.json5` 的 `bundleName` 一致）。

1. 在仓库根目录运行 `scripts/gen-keys.sh`
   → 生成 `signing/flashfind.p12`、`signing/flashfind.csr`、`signing/credentials.txt`
2. AGC →「证书管理」→ 新增证书 → 类型选**调试证书** → 上传 `signing/flashfind.csr` → 下载证书
   → 覆盖保存为 `signing/flashfind.cer`
3. 连接设备，运行 `scripts/device-udid.sh`，复制输出的 UDID
   → AGC →「用户与访问 / 设备管理」→ 添加设备（类型选择对应设备类型，如 PC/2in1）
4. AGC → 你的项目 →「HAP Provision Profile 管理」→ 添加
   → 类型选**调试** → 选择第 2 步的证书 → 勾选第 3 步的设备 → 提交后下载
   → 覆盖保存为 `signing/flashfind.p7b`
5. 运行 `scripts/sign-hap.sh --install`

> 每增加一台测试设备：只需在 AGC 把该设备 UDID 加入调试设备，重新生成/下载 `.p7b`
> 覆盖 `signing/flashfind.p7b`，再执行 `scripts/sign-hap.sh --install`。一个调试 Profile
> 最多可绑定 100 台设备。

## 本地安装 .app（Developer ID，给任意鸿蒙 PC 用）

不绑定 UDID、不依赖应用市场的 `.app` 分发路线。完整步骤与 FAQ 见 `docs/developer-id-application.md`，这里是最短路径：

1. **开通权限**：用开发者账号注册邮箱向 `agconnect@huawei.com` 发邮件（标题
   `【Developer ID证书申请】——FlashFind 闪搜`，正文模板见 `docs/developer-id-application.md`，
   本机填好的草稿在 `signing/developer-id-email.txt`）。开通后「新增证书」的证书类型才会出现
   **Developer ID证书**。
2. **申请证书**：开发者中心「ID、证书和Profile → 证书 → 新增证书」→ 类型 **Developer ID证书** →
   上传 `signing/flashfind.csr` → 下载保存为 `signing/flashfind-developerid.cer`（保留完整证书链）。
3. **申请 Profile**：开发者中心「ID、证书和Profile → Profile → 添加」→ 应用选
   **FlashFind 闪搜**（支持设备含 PC/2in1）→ 类型 **Developer ID** → 选第 2 步的证书 → 下载保存为
   `signing/flashfind-developerid.p7b`。
4. 运行 `scripts/sign-app.sh` → 产物 `dist/flashfind-<版本>-signed.app`（当前为 `flashfind-1.1.0-signed.app`；脚本会自动构建 API 26 HAP、
   依次签 HAP、打 `.app`、签 `.app`、校验）。

前提：已安装 DevEco Studio 26.0.1+（SDK API 26，`app_packing_tool.jar` 支持 `--mode installer`）；
`build-profile.json5` 的 `targetSdkVersion` / `compatibleSdkVersion` 为 `"26.0.1"`（不是 `"26.0.1(26)"`）；
`entry/src/main/module.json5` 的 `deviceTypes` 为 `["2in1"]`。

## 安全约定

- `signing/` 下的密钥库、`credentials.txt`、证书请求、邮件草稿权限请保持 `600`，不要贴进 issue、聊天记录或日志。
- 公开分发给别人的只能是**签名后的 `.app` / HAP**（`dist/flashfind-<version>-signed.app`、`dist/flashfind-<version>-signed.hap`）
  或**未签名 HAP**；永远不要分发 `.p12`、`credentials.txt`、`.cer`、`.p7b`。
- 若怀疑私钥泄露：在 AGC 废除该调试证书，重新执行 `scripts/gen-keys.sh --force` 并重新申请证书与 Profile。
