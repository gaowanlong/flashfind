# 鸿蒙 PC 本地安装（.app / Developer ID）申请与签名指南

> 对应需求：把闪搜 FlashFind 以 **`.app` 本地安装包** 形式发到 GitHub，让其他鸿蒙 PC 用户
> 不经过应用市场上架、也不绑定设备 UDID 就能安装调试。
>
> 结论先说：**这条路可行（HarmonyOS 7 已开放本地安装/侧载），但必须先拿到「Developer ID 证书 +
> Developer ID Profile」**。Developer ID 证书目前是**受限开放**，需要向华为开发者中心公邮发申请邮件
> 开通，控制台才会出现「Developer ID证书」选项；开通后证书与 Profile 的申请、`.app` 打包和签名
> 本仓库脚本已全部就绪。

## 1. 前置状态（已完成）

| 项目 | 值 / 状态 |
| --- | --- |
| 华为开发者账号 | 个人开发者，已实名认证 |
| 应用名称 | **FlashFind 闪搜**（可在开发者中心 → ID、证书和Profile → APP ID 查看） |
| 应用包名 | `com.longge.flashfind` |
| 应用类型 / 分类 | HarmonyOS 应用 / 应用 |
| 支持设备 | **PC/2in1**（创建时已取消「手机」，满足 Developer ID Profile 的「支持设备需包含 PC」要求） |
| 所属项目 | `FlashFind` |
| 本机密钥库 / CSR | `signing/flashfind.p12`、`signing/flashfind.csr`（`scripts/gen-keys.sh` 生成） |
| 工程配置 | `entry/src/main/module.json5` 的 `deviceTypes: ["2in1"]`；`build-profile.json5` 的 `targetSdkVersion` / `compatibleSdkVersion` 为 `"26.0.1"`（API 26） |
| 控制台现状（2026-12-22） | 证书「新增证书」下拉仅有「调试证书 / 发布证书」，**尚无「Developer ID证书」** → 需先发申请邮件开通权限 |

## 2. 第一步：发邮件申请 Developer ID 权限（需要账号注册邮箱）

用**开发者账号的注册邮箱**发送到 `agconnect@huawei.com`（正文可直接复制，尖括号内容换成实际值）：

- **主题**：`【Developer ID证书申请】——FlashFind 闪搜`
- **正文**：

```text
开发者ID：<开发者ID，开发者中心 → 用户与访问 → 开发者账号 → 开发者ID>
应用包名：com.longge.flashfind
APP ID：<应用 APP ID，开发者中心 → ID、证书和Profile → APP ID 列表中查看>
业务场景与用途：开源项目 FlashFind 闪搜，面向鸿蒙 PC（2in1）的本地文件快速搜索工具；通过 GitHub 公开分发 .app 本地安装包，供其他鸿蒙 PC 设备下载、安装与调试体验。该应用不提交上架华为应用市场。
公司名称：个人开发者
承诺声明：“我承诺该应用未曾上架过华为应用市场”。
```

说明：

- 个人开发者「公司名称」一栏填「个人开发者（姓名）」或「无」均可，关键是开发者ID、包名、APP ID 与承诺声明准确。
- 同时确认账号角色已具备「访问发布类证书」「访问发布类Profile」权限（控制台出现「发布证书」选项通常说明已具备；若没有，可在开发者中心权限管理中开通或让客服一并处理）。
- 本机已填好开发者ID / APP ID / 用途的本邮件草稿在 `signing/developer-id-email.txt`（该文件被 `.gitignore` 排除，不入库），可直接复制发送。
- 华为审核/开通需要时间（以官方回复为准）。**开通后**再执行下一步；此时控制台「新增证书」的证书类型下拉会出现「Developer ID证书」，Profile 类型会出现「Developer ID」。

## 3. 第二步：申请 Developer ID 证书（约 1 分钟）

1. 打开开发者中心 →「开发者管理」→ 左侧「ID、证书和Profile → 证书」→ 点「新增证书」。
2. 证书名称：自定义（如 `flashfind-developerid`）；**证书类型选「Developer ID证书」**；
   「选取证书请求文件（CSR）」上传仓库里的 `signing/flashfind.csr`。
3. 提交后证书即为「生效」，在该行点「下载」，把文件保存为：

   ```text
   signing/flashfind-developerid.cer
   ```

   注意：下载的 `.cer` 应含**完整证书链**（多段 `-----BEGIN CERTIFICATE-----`）；若只存了叶子证书，后面 `.app` 签名会报
   `ERROR 11013004 Profile cert must a cert chain`。

## 4. 第三步：申请 Developer ID Profile（约 1 分钟）

1. 开发者中心 →「ID、证书和Profile → Profile」→ 右上角「添加」。
2. 应用名称选「**FlashFind 闪搜**」（会自动带出包名 `com.longge.flashfind`）；
   Profile 名称自定义（如 `flashfind-developerid-profile`）；
   **类型选「Developer ID」**；「选择证书」里选中第 3 步的 Developer ID 证书。
3. 点「添加」提交后即为「生效」，点「下载」，保存为：

   ```text
   signing/flashfind-developerid.p7b
   ```

   （若应用支持设备不含 PC，页面会弹框提示该 Profile 虽申请成功但不可用——本应用已设置为 PC/2in1，正常不会出现。）

## 5. 第四步：一条命令打出签名 `.app`

在仓库根目录执行：

```bash
./scripts/sign-app.sh                # 构建（DevEco Studio 26 / API 26）+ 签 HAP + 打包 .app + 签 .app + 校验
./scripts/sign-app.sh --skip-build   # 复用现有 entry-default-unsigned.hap
./scripts/sign-app.sh --help
```

产物：`dist/flashfind-<version>-signed.app`（当前为 `flashfind-1.0.0-signed.app`），同时打印 SHA-256。

脚本内部做的事（与官方「编译 APP(s)」目标一致，但当前 DevEco 26.0.1 的 hvigor 6.26.22 尚未接受
`build-profile.json5` 的 `packOptions.installerMode` 字段，故由脚本直接调用同一套 SDK 工具完成）：

1. 用 DevEco Studio 26.0.1 的 `hvigorw assembleHap`（`buildMode=release`）编出 API 26 的未签名 HAP；
2. `hap-sign-tool.jar sign-app` 用 Developer ID 证书 + Profile 给 HAP 签名；
3. `app_packing_tool.jar --mode installer --contents <stage> --out-path <unsigned.app>` 打成 `.app`；
   自动生成的 `manifest.json` 长这样（`distributionType` 固定为 `developer_id`）：

   ```json
   {
     "version": 1,
     "distributionType": "developer_id",
     "apps": [{
       "bundleName": "com.longge.flashfind",
       "versionCode": 1000000,
       "versionName": "1.0.0",
       "minAPIVersion": 260001026,
       "path": "Contents/com.longge.flashfind",
       "coreApp": true
     }]
   }
   ```

4. `hap-sign-tool.jar sign-app` 再对整个 `.app` 签名；
5. `hap-sign-tool.jar verify-app` 分别校验 HAP 与 `.app` 的签名。

材料齐备时 `scripts/release.sh` 也会自动附上 `signed.app` 并写入 `SHA256SUMS`。

## 6. 第五步：分发与安装（写给使用者）

- **系统要求**：HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+），并将华为应用市场更新到最新版。
- **开启开关**：设置 → 隐私和安全 → 高级 → 打开「**允许来自非应用市场的应用**」。
- **安装**：把 `flashfind-1.0.0-signed.app` 传到鸿蒙 PC，双击安装。
- **限制**：Developer ID 签名的包**不允许提交上架华为应用市场**；证书每账号最多 5 个，Profile 每应用最多 100 个。
- 公开分发的只有 `dist/` 下的 `.app` / `.hap` 与 `SHA256SUMS`；`signing/` 下的 `.p12`、`credentials.txt`、`.cer`、`.p7b` 一律不外传、不入库（已被 `.gitignore` 排除）。

## 7. 常见问题

| 现象 | 原因 / 处理 |
| --- | --- |
| 「新增证书」证书类型只有「调试证书 / 发布证书」 | Developer ID 权限未开通：按 §2 发邮件；开通后刷新或重新登录控制台。 |
| 新增证书没有 Developer ID Profile 类型可选 | 同上；且要求应用「支持设备」包含 PC/2in1（本应用已满足）。 |
| `hvigor` 报 `build-profile.json5` 中 `installerMode` 校验失败 | DevEco 26.0.1 自带 hvigor 6.26.22 的 schema 无此字段；本仓库不写该字段，用 `scripts/sign-app.sh` 调 `app_packing_tool --mode installer` 等价完成。 |
| `api version parameter is illegal! Expected format: <major>[.<minor>][.<patch>]` | API 26 起 `targetSdkVersion` / `compatibleSdkVersion` 需写 `"26.0.1"`，**不能**写旧格式 `"26.0.1(26)"`；旧 SDK 写法只适用于 API ≤ 24 的版本号。 |
| `ERROR 11013004 Profile cert must a cert chain` | `-appCertFile` 需要证书链；请使用开发者中心下载的原始 `.cer`（保留多段证书）。 |
| `verify-app` 报 `signedFile is invalid` / 签名失败 | 确认 `signing/flashfind.p12`、`signing/flashfind-developerid.cer`、`signing/flashfind-developerid.p7b` 来自同一套密钥/应用；Profile 的应用包名必须是 `com.longge.flashfind`。 |
| 鸿蒙 PC 双击安装失败 | 逐项确认：系统版本 ≥ HarmonyOS 7.0.0.130 SP9；已开「允许来自非应用市场的应用」；文件是完整未损坏的 `*-signed.app`（未签名的 `flashfind-unsigned.app` 不能装）。 |
| `installer` 打包报 `deviceTypes must contain 2in1` | HAP 的 `module.json5` 的 `deviceTypes` 必须是 `["2in1"]`。 |
| `build-profile.json5` API 26 找不到 SDK | 需要 DevEco Studio 26.0.1+（SDK API 26，`~/Applications/DevEco-Studio.app` 或 `/Applications/DevEco-Studio.app`）；本仓库脚本会自动优先选 API ≥ 26 的安装，也可用 `FF_DEVECO_HOME` 指定。 |
