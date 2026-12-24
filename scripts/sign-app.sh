#!/usr/bin/env bash
# 闪搜 FlashFind · 打包并签名 .app 安装包（两种产品）：
#   default（默认）  本地侧载 · Developer ID 证书 + Developer ID Profile，包名 com.longge.flashfind
#   market           应用市场 · 发布证书 + 发布 Profile，包名 com.longge.flashfind.market（AppGallery 上架）
#
# ── default（鸿蒙 PC / 2in1 侧载，Developer ID）────────────────────────────
# 用途：生成可分发给任意鸿蒙 PC 的 .app 安装包——不绑定设备 UDID、不依赖应用市场。
# 系统要求：HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+），用户需在
#   设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」。
# 流程：assembleHap → 签 HAP → app_packing_tool --mode installer 打 .app
#   （manifest.json distributionType=developer_id）→ 签 .app → verify-app。
#
# ── market（AppGallery 上架）──────────────────────────────────────────────
# 流程：hvigor assembleApp（product=market，bundleName 覆盖为 com.longge.flashfind.market）
#   → 签 HAP（发布证书 + 发布 Profile）→ app_packing_tool --mode app 打 .app
#   （entry-default.hap + pack.info + pac.json，上架包格式）→ 签 .app → verify-app。
#
# 前置材料（均放在 signing/，已被 .gitignore 排除）：
#   signing/flashfind.p12                   本机密钥库（scripts/gen-keys.sh 生成）
#   signing/flashfind.csr                   证书请求（上传到开发者中心申请证书）
#   signing/credentials.txt                 密钥库/密钥密码与别名（scripts/gen-keys.sh 生成）
#   signing/flashfind-developerid.cer       侧载：Developer ID 证书（证书 > 新增证书 → Developer ID 证书）
#   signing/flashfind-developerid.p7b       侧载：Developer ID Profile（Profile > 添加 → Developer ID）
#   signing/flashfind-release.cer           上架：发布证书（证书 > 新增证书 → 发布证书）
#   signing/flashfind-market-release.p7b    上架：发布 Profile（Profile > 添加 → 发布，绑定新包名与发布证书）
#   申请步骤与邮件模板见 docs/developer-id-application.md 与 signing/README.md。
#
# 用法：
#   scripts/sign-app.sh                          侧载：构建 + 签名，产物 dist/flashfind-<ver>-signed.app
#   scripts/sign-app.sh --product market         上架：构建 + 签名，产物 dist/flashfind-<ver>-market-signed.app
#   scripts/sign-app.sh --skip-build             跳过 hvigor 构建，复用现有 unsigned HAP
#   scripts/sign-app.sh --cert a.cer --profile a.p7b --out /tmp/out.app
#
# 环境变量覆盖：FF_DEVECO_HOME / FF_SIGN_DIR / STORE_FILE / STORE_PWD / KEY_ALIAS / KEY_PWD /
#               ID_CERT / ID_PROFILE / OUT / PRODUCT
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

SKIP_BUILD=0
OUT_OVERRIDE="${OUT:-}"
CERT_OVERRIDE="${ID_CERT:-}"
PROFILE_OVERRIDE="${ID_PROFILE:-}"
PRODUCT="${PRODUCT:-default}"

die() { echo "错误: $*" >&2; exit 1; }
say() { echo "==> $*"; }

usage() {
  awk 'NR>1 && /^#/ { sub(/^# ?/, ""); print; next } NR>1 { exit }' "$0"
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --skip-build) SKIP_BUILD=1 ;;
    --product) PRODUCT="${2:-}"; shift ;;
    --cert) CERT_OVERRIDE="${2:-}"; shift ;;
    --profile) PROFILE_OVERRIDE="${2:-}"; shift ;;
    --out) OUT_OVERRIDE="${2:-}"; shift ;;
    -h|--help) usage ;;
    *) echo "未知参数: $1（--help 查看用法）" >&2; exit 64 ;;
  esac
  shift
done

case "$PRODUCT" in
  default) PACK_MODE="installer" ;;
  market)  PACK_MODE="app" ;;
  *) die "未知 product: ${PRODUCT}（可选：default = 本地侧载，market = AppGallery 上架）" ;;
esac

# ---------- 1. 工具链（DevEco Studio 26 / API 26） ----------
# shellcheck source=scripts/_deveco_env.sh
. "$ROOT/scripts/_deveco_env.sh"

ff_load_deveco_env 26 || die "找不到可用的 HarmonyOS 工具链（需要 DevEco Studio 26.0.1+ 或官方 Command Line Tools 26.0.1+，内置 hvigorw / SDK API 26 / toolchains）"
API_VER="$(ff_deveco_api_version "$FF_TOOLCHAIN_HOME" 2>/dev/null || true)"
API_VER="${API_VER:-0}"
if [ "$API_VER" -lt 26 ]; then
  cat >&2 <<EOF
错误: 当前工具链（${FF_TOOLCHAIN_HOME}）的 SDK API 版本为 ${API_VER}，不满足本地安装要求。
  本地安装 .app 需要 DevEco Studio 26.0.1+ 或官方 Command Line Tools 26.0.1+（SDK API 26，
  toolchains 内含支持 installer 模式的 app_packing_tool.jar），且工程 build-profile.json5 的
  targetSdkVersion/compatibleSdkVersion 已设为 "26.0.1"。
  请安装 DevEco Studio 26.0.1+，或解压官方 Command Line Tools 后用 FF_COMMANDLINE_TOOLS_DIR=/path/to/command-line-tools 指定；
  macOS 应用包可用 FF_DEVECO_HOME=/path/to/DevEco-Studio.app 指定。
EOF
  exit 1
fi

JAVA="$JAVA_HOME/bin/java"
[ -x "$JAVA" ] || die "找不到 Java：${JAVA}（Command Line Tools 26.x 需要 JDK 21，请设置 JAVA_HOME）"
[ -f "$SIGN_JAR" ] || die "找不到 hap-sign-tool.jar：$SIGN_JAR"
[ -f "$PACK_JAR" ] || die "找不到 app_packing_tool.jar：$PACK_JAR"
[ -n "${HVIGOR:-}" ] && [ -x "$HVIGOR" ] || die "找不到 hvigorw：${HVIGOR:-}"
TOOLCHAIN_NAME="DevEco Studio"
[ "${FF_TOOLCHAIN_KIND:-}" = "clt" ] && TOOLCHAIN_NAME="Command Line Tools"

# ---------- 2. 签名凭据与材料 ----------
SIGN_DIR="${FF_SIGN_DIR:-$ROOT/signing}"
CRED="$SIGN_DIR/credentials.txt"
STORE_FILE="${STORE_FILE:-}"
STORE_PWD="${STORE_PWD:-}"
KEY_ALIAS="${KEY_ALIAS:-}"
KEY_PWD="${KEY_PWD:-}"

if [ -f "$CRED" ]; then
  while IFS='=' read -r k v || [ -n "${k:-}" ]; do
    case "$k" in
      ''|\#*) continue ;;
    esac
    case "$k" in
      STORE_FILE) [ -z "$STORE_FILE" ] && STORE_FILE="$v" ;;
      STORE_PWD) [ -z "$STORE_PWD" ] && STORE_PWD="$v" ;;
      KEY_ALIAS) [ -z "$KEY_ALIAS" ] && KEY_ALIAS="$v" ;;
      KEY_PWD) [ -z "$KEY_PWD" ] && KEY_PWD="$v" ;;
    esac
  done < "$CRED"
fi

STORE_FILE="${STORE_FILE:-$SIGN_DIR/flashfind.p12}"
KEY_ALIAS="${KEY_ALIAS:-flashfind}"
if [ "$PACK_MODE" = "app" ]; then
  CERT="${CERT_OVERRIDE:-$SIGN_DIR/flashfind-release.cer}"
  PROFILE="${PROFILE_OVERRIDE:-$SIGN_DIR/flashfind-market-release.p7b}"
else
  CERT="${CERT_OVERRIDE:-$SIGN_DIR/flashfind-developerid.cer}"
  PROFILE="${PROFILE_OVERRIDE:-$SIGN_DIR/flashfind-developerid.p7b}"
fi

case "$STORE_FILE" in /*) ;; *) STORE_FILE="$ROOT/$STORE_FILE" ;; esac
case "$CERT" in /*) ;; *) CERT="$ROOT/$CERT" ;; esac
case "$PROFILE" in /*) ;; *) PROFILE="$ROOT/$PROFILE" ;; esac

if [ ! -f "$STORE_FILE" ]; then
  cat >&2 <<EOF
错误: 找不到密钥库 $STORE_FILE
请先在仓库根目录运行: scripts/gen-keys.sh
EOF
  exit 1
fi
[ -n "$STORE_PWD" ] && [ -n "$KEY_PWD" ] || die "缺少密钥库/密钥密码（检查 $CRED 或设置 STORE_PWD / KEY_PWD）"

if [ ! -f "$CERT" ] || [ ! -f "$PROFILE" ]; then
  if [ "$PACK_MODE" = "app" ]; then
    cat >&2 <<EOF
错误: 缺少发布证书或发布 Profile（AppGallery 上架包）
  证书  : $CERT $( [ -f "$CERT" ] && echo '(已有)' || echo '(缺失)' )
  Profile: $PROFILE $( [ -f "$PROFILE" ] && echo '(已有)' || echo '(缺失)' )

申请步骤（开发者中心 → 应用管理 → FlashFind 闪搜 / com.longge.flashfind.market）：
  1. 证书 → 新增证书：类型选「发布证书」，上传 signing/flashfind.csr，下载保存为 signing/flashfind-release.cer。
  2. Profile → 添加：应用选「FlashFind 闪搜 -- 6917625326949975499」（包名 com.longge.flashfind.market），
     类型选「发布」，选择第 1 步的发布证书，下载保存为 signing/flashfind-market-release.p7b。
  3. 重新运行 scripts/sign-app.sh --product market。
详见 signing/README.md。
EOF
    exit 2
  fi
  cat >&2 <<EOF
错误: 缺少 Developer ID 证书或 Developer ID Profile
  证书  : $CERT $( [ -f "$CERT" ] && echo '(已有)' || echo '(缺失)' )
  Profile: $PROFILE $( [ -f "$PROFILE" ] && echo '(已有)' || echo '(缺失)' )

申请步骤（一次性；权限为受限开放，需先发邮件开通）：
  0. 用开发者账号注册邮箱发邮件到 agconnect@huawei.com，
     标题：【Developer ID证书申请】——FlashFind 闪搜
     正文模板见 docs/developer-id-application.md；本机已填好的草稿见 signing/developer-id-email.txt（如存在）。
     开通后，「新增证书」的「证书类型」下拉才会出现「Developer ID证书」。
  1. 开发者中心 → ID、证书和Profile → 证书 → 新增证书：
     证书类型选「Developer ID证书」，上传 signing/flashfind.csr，提交后下载，
     保存为 signing/flashfind-developerid.cer（请保留完整证书链，不要只留叶子证书）。
  2. 开发者中心 → ID、证书和Profile → Profile → 添加：
     应用名称选「FlashFind 闪搜」（com.longge.flashfind，支持设备含 PC/2in1），
     Profile 名称自定义，类型选「Developer ID」，选择第 1 步的证书，提交后下载，
     保存为 signing/flashfind-developerid.p7b。
  3. 重新运行 scripts/sign-app.sh。

详细图文步骤与常见问题见 signing/README.md。
EOF
  exit 2
fi

# 证书链检查：.app 签名要求证书文件为证书链（叶子 + 中间 CA）；只给叶子证书会报
# 「ERROR 11013004 Profile cert must a cert chain」，提前提示。
CERT_COUNT="$(grep -c -- '-----BEGIN CERTIFICATE-----' "$CERT" 2>/dev/null || true)"
if [ "${CERT_COUNT:-0}" -lt 2 ]; then
  echo "提示: $CERT 中只有 ${CERT_COUNT:-0} 张证书；若后面报 'Profile cert must a cert chain'，请改用开发者中心下载的完整 .cer（含证书链）。" >&2
fi

# ---------- 3. 工程元信息 ----------
VERSION="$(sed -n 's/.*"versionName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
VERSION="${VERSION:-0.0.0}"
BUNDLE="$(sed -n 's/.*"bundleName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
BUNDLE="${BUNDLE:-com.longge.flashfind}"

# product 级 bundleName 覆盖（build-profile.json5 products[].bundleName，如 market → com.longge.flashfind.market）
if [ "$PRODUCT" != "default" ]; then
  PB="$(awk -v t="$PRODUCT" '
    $0 ~ "\"name\"[[:space:]]*:[[:space:]]*\"" t "\"" { inp=1; next }
    inp && /"bundleName"/ {
      s=$0; sub(/^.*"bundleName"[[:space:]]*:[[:space:]]*"/, "", s); sub(/".*$/, "", s); print s; exit
    }' build-profile.json5 2>/dev/null || true)"
  [ -n "$PB" ] || die "build-profile.json5 中找不到 product「${PRODUCT}」的 bundleName 覆盖，无法确定包名"
  BUNDLE="$PB"
fi

# compatibleVersion（hap-sign-tool 的参数）是 API 级别：
#   API 26 起 build-profile 写作 "26.0.1" → 取首段 26；旧格式 "6.1.1(24)" → 取括号内 24。
COMPAT="$(sed -n 's/.*"compatibleSdkVersion"[^0-9]*[0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*[[:space:]]*([[:space:]]*\([0-9][0-9]*\).*/\1/p' build-profile.json5 2>/dev/null | head -1)"
if [ -z "$COMPAT" ]; then
  COMPAT="$(sed -n 's/.*"compatibleSdkVersion"[^0-9]*\([0-9][0-9]*\)\.[0-9].*/\1/p' build-profile.json5 2>/dev/null | head -1)"
fi
case "$COMPAT" in ''|*[!0-9]*) COMPAT=26 ;; esac

UNSIGNED="$ROOT/entry/build/$PRODUCT/outputs/default/entry-default-unsigned.hap"

# ---------- 4. 构建未签名 HAP（可选） ----------
if [ "$SKIP_BUILD" != 1 ]; then
  # 日志不能放在 entry/build 下：hvigor 构建开始时会重建该目录，导致日志文件被删除
  BUILD_LOG="$ROOT/hvigor-build.log"
  if [ "$PACK_MODE" = "app" ]; then
    # 上架包用 assembleApp（project 模式）：产出未签名 HAP，以及 pack.info / pac.json（app 模式打 .app 需要）
    say "构建未签名 HAP 与上架包元数据（$TOOLCHAIN_NAME · SDK API $API_VER · release · product=${PRODUCT}）..."
    HVIGOR_ARGS=(--mode project -p "product=$PRODUCT" -p buildMode=release assembleApp --no-daemon)
  else
    say "构建未签名 HAP（$TOOLCHAIN_NAME · SDK API $API_VER · release）..."
    HVIGOR_ARGS=(assembleHap --mode module -p product=default -p module=entry@default -p buildMode=release --no-daemon)
  fi
  if ! "$HVIGOR" "${HVIGOR_ARGS[@]}" >"$BUILD_LOG" 2>&1; then
    echo "--- hvigor 构建日志（末尾 40 行，完整日志 ${BUILD_LOG}）---" >&2
    [ -f "$BUILD_LOG" ] && tail -40 "$BUILD_LOG" >&2 || true
    die "hvigor 构建失败（确认工具链为 26.0.1+ / SDK API 26，且 build-profile.json5 的 SDK 版本为 \"26.0.1\"）"
  fi
  [ -f "$BUILD_LOG" ] && tail -3 "$BUILD_LOG" || true
fi
[ -f "$UNSIGNED" ] || die "找不到未签名产物 ${UNSIGNED}（先去掉 --skip-build 构建一次）"

# ---------- 5. 签名 HAP → 打包 .app → 签名 .app ----------
DIST="$ROOT/dist"
mkdir -p "$DIST"
if [ "$PACK_MODE" = "app" ]; then
  OUT="${OUT_OVERRIDE:-$DIST/flashfind-$VERSION-market-signed.app}"
else
  OUT="${OUT_OVERRIDE:-$DIST/flashfind-$VERSION-signed.app}"
fi
case "$OUT" in /*) ;; *) OUT="$ROOT/$OUT" ;; esac
mkdir -p "$(dirname "$OUT")"

if [ "$PACK_MODE" = "app" ]; then
  WORK="$ROOT/entry/build/app-market"
  rm -rf "$WORK"
  mkdir -p "$WORK/pack"
  # app 模式下 .app 内的 HAP 名需与 pack.info 的包名一致（entry-default.hap）
  SIGNED_HAP="$WORK/pack/entry-default.hap"
else
  WORK="$ROOT/entry/build/app-installer"
  rm -rf "$WORK"
  mkdir -p "$WORK/stage/$BUNDLE"
  SIGNED_HAP="$WORK/stage/$BUNDLE/entry-default-signed.hap"
fi
UNSIGNED_APP="$WORK/flashfind-unsigned.app"

CERT_LABEL="Developer ID 证书"
[ "$PACK_MODE" = "app" ] && CERT_LABEL="发布证书"
say "1/4 用${CERT_LABEL}签名 HAP..."
if ! "$JAVA" -jar "$SIGN_JAR" sign-app -mode localSign \
    -keyAlias "$KEY_ALIAS" -keyPwd "$KEY_PWD" \
    -appCertFile "$CERT" -profileFile "$PROFILE" -profileSigned 1 \
    -inFile "$UNSIGNED" -signAlg SHA256withECDSA \
    -keystoreFile "$STORE_FILE" -keystorePwd "$STORE_PWD" \
    -outFile "$SIGNED_HAP" -compatibleVersion "$COMPAT" >"$WORK/sign-hap.log" 2>&1 \
    || ! grep -q "sign-app success" "$WORK/sign-hap.log"; then
  echo "--- HAP 签名日志（末尾）---" >&2
  grep -E "ERROR|Error|fail|WARN" "$WORK/sign-hap.log" | tail -8 >&2 || tail -8 "$WORK/sign-hap.log" >&2
  die "HAP 签名失败"
fi
[ -f "$SIGNED_HAP" ] || die "HAP 签名命令已结束但未生成 $SIGNED_HAP"

if [ "$PACK_MODE" = "app" ]; then
  PACK_INFO="$ROOT/build/outputs/$PRODUCT/pack.info"
  PAC_JSON="$ROOT/build/outputs/$PRODUCT/pac.json"
  [ -f "$PACK_INFO" ] || die "找不到上架包元数据 ${PACK_INFO}（先去掉 --skip-build 构建一次：assembleApp 会生成 pack.info / pac.json）"
  if ! grep -q "\"bundleName\"[[:space:]]*:[[:space:]]*\"$BUNDLE\"" "$PACK_INFO"; then
    die "pack.info 的 bundleName 与预期 $BUNDLE 不一致（检查 build-profile.json5 的 product「${PRODUCT}」）"
  fi
  say "2/4 打包 .app（app 模式：entry-default.hap + pack.info + pac.json，AppGallery 上架包格式）..."
  PACK_ARGS=(--mode app --hap-path "$SIGNED_HAP" --pack-info-path "$PACK_INFO" --out-path "$UNSIGNED_APP" --force true)
  [ -f "$PAC_JSON" ] && PACK_ARGS+=(--pac-json-path "$PAC_JSON")
  if ! "$JAVA" -jar "$PACK_JAR" "${PACK_ARGS[@]}" >"$WORK/pack.log" 2>&1; then
    echo "--- 打包日志（末尾）---" >&2
    grep -vE "^WARNING" "$WORK/pack.log" | tail -10 >&2 || tail -10 "$WORK/pack.log" >&2
    die "app_packing_tool 打包 .app（app 模式）失败"
  fi
else
  say "2/4 打包 .app（installer 模式，manifest.json 自动生成）..."
  if ! "$JAVA" -jar "$PACK_JAR" --mode installer \
      --contents "$WORK/stage" --out-path "$UNSIGNED_APP" --force true >"$WORK/pack.log" 2>&1; then
    echo "--- 打包日志（末尾）---" >&2
    grep -vE "^WARNING" "$WORK/pack.log" | tail -10 >&2 || tail -10 "$WORK/pack.log" >&2
    die "app_packing_tool 打包 .app 失败"
  fi
fi
[ -f "$UNSIGNED_APP" ] || die "打包命令已结束但未生成 $UNSIGNED_APP"

say "3/4 签名 .app..."
rm -f "$OUT"
if ! "$JAVA" -jar "$SIGN_JAR" sign-app -mode localSign \
    -keyAlias "$KEY_ALIAS" -keyPwd "$KEY_PWD" \
    -appCertFile "$CERT" -profileFile "$PROFILE" -profileSigned 1 \
    -inFile "$UNSIGNED_APP" -signAlg SHA256withECDSA \
    -keystoreFile "$STORE_FILE" -keystorePwd "$STORE_PWD" \
    -outFile "$OUT" >"$WORK/sign-app.log" 2>&1 \
    || ! grep -q "sign-app success" "$WORK/sign-app.log"; then
  echo "--- .app 签名日志（末尾）---" >&2
  grep -E "ERROR|Error|fail|WARN" "$WORK/sign-app.log" | tail -8 >&2 || tail -8 "$WORK/sign-app.log" >&2
  die ".app 签名失败"
fi
[ -f "$OUT" ] || die ".app 签名命令已结束但未生成 $OUT"

say "4/4 校验签名..."
if ! "$JAVA" -jar "$SIGN_JAR" verify-app -inFile "$SIGNED_HAP" \
    -outCertChain "$WORK/v-hap-cert.cer" -outProfile "$WORK/v-hap-profile.p7b" >"$WORK/verify-hap.log" 2>&1 \
    || ! grep -q "verify-app success" "$WORK/verify-hap.log"; then
  grep -E "ERROR|fail" "$WORK/verify-hap.log" | tail -6 >&2 || true
  die "HAP 签名校验失败"
fi
if ! "$JAVA" -jar "$SIGN_JAR" verify-app -inFile "$OUT" \
    -outCertChain "$WORK/v-app-cert.cer" -outProfile "$WORK/v-app-profile.p7b" >"$WORK/verify-app.log" 2>&1 \
    || ! grep -q "verify-app success" "$WORK/verify-app.log"; then
  grep -E "ERROR|fail" "$WORK/verify-app.log" | tail -6 >&2 || true
  die ".app 签名校验失败"
fi
say "HAP 与 .app 签名校验均通过"

if command -v sha256sum >/dev/null 2>&1; then
  SHA="$(sha256sum "$OUT" | awk '{print $1}')"
else
  SHA="$(shasum -a 256 "$OUT" | awk '{print $1}')"
fi
SIZE="$(ls -lh "$OUT" | awk '{print $5}')"

if [ "$PACK_MODE" = "app" ]; then
cat <<EOF

AppGallery 上架包已生成:
  文件    : $OUT
  大小    : $SIZE
  SHA-256 : $SHA
  包名    : ${BUNDLE}（product=${PRODUCT}）

上架使用:
  - 签名：发布证书 signing/flashfind-release.cer + 发布 Profile signing/flashfind-market-release.p7b
  - 上传：华为开发者中心 → 应用管理 → 应用上架 → 软件包管理 → 上传 .app（系统会校验发布签名）
  - 该 .app 供 AppGallery 审核 / 分发给应用市场用户；侧载分发请使用默认 product 的 Developer ID 签名包
注意: 请勿分发 signing/ 下的 .p12、credentials.txt、.cer、.p7b（分别含私钥/密码/证书链/Profile）。
EOF
else
cat <<EOF

本地安装包已生成:
  文件    : $OUT
  大小    : $SIZE
  SHA-256 : $SHA

分发与安装（给鸿蒙 PC 用户）:
  1. 系统需 HarmonyOS 7.0.0.130 SP9 及以上（API 26.0.1+），并将华为应用市场更新到最新版；
  2. 设置 > 隐私和安全 > 高级 > 打开「允许来自非应用市场的应用」；
  3. 把 .app 传到鸿蒙 PC 后双击安装（系统会校验 Developer ID 签名与完整性）。

注意: 使用 Developer ID 证书/Profile 签名的包不允许提交上架华为应用市场；
      请勿分发 signing/ 下的 .p12、credentials.txt、.cer、.p7b（分别含私钥/密码/证书链/Profile）。
EOF
fi
