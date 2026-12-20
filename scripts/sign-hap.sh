#!/usr/bin/env bash
# 闪搜 FlashFind · 用调试证书 + 调试 Profile 给未签名 HAP 签名，并可选安装到已连接的鸿蒙设备。
#
# 前置材料（均放在 signing/，已被 .gitignore 排除）：
#   signing/flashfind.p12        本机密钥库（scripts/gen-keys.sh 生成）
#   signing/credentials.txt      密钥库/密钥密码与别名（scripts/gen-keys.sh 生成）
#   signing/flashfind.cer        调试证书：AGC「证书管理」上传 flashfind.csr 后下载
#   signing/flashfind.p7b        调试 Profile：AGC「HAP Provision Profile 管理」申请后下载
#                                （包名必须为 com.longge.flashfind，且包含目标设备 UDID）
#
# 用法：
#   scripts/sign-hap.sh                    仅签名 → dist/flashfind-<version>-signed.hap
#   scripts/sign-hap.sh --install          签名并安装到唯一在线的设备，然后启动
#   scripts/sign-hap.sh --install --device 127.0.0.1:5555
#   scripts/sign-hap.sh --skip-build       跳过 hvigor 构建，直接用现有的 unsigned HAP
#   scripts/sign-hap.sh --cert a.cer --profile a.p7b --out /tmp/out.hap
#
# 环境变量覆盖：FF_SIGN_DIR / STORE_FILE / STORE_PWD / KEY_ALIAS / KEY_PWD / CERT / PROFILE / OUT
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

DO_INSTALL=0
SKIP_BUILD=0
DEVICE="${FF_DEVICE:-}"
OUT_OVERRIDE="${OUT:-}"
CERT_OVERRIDE="${CERT:-}"
PROFILE_OVERRIDE="${PROFILE:-}"

usage() {
  sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'
  exit 0
}

while [ $# -gt 0 ]; do
  case "$1" in
    --install) DO_INSTALL=1 ;;
    --skip-build) SKIP_BUILD=1 ;;
    --device) DEVICE="${2:-}"; shift ;;
    --cert) CERT_OVERRIDE="${2:-}"; shift ;;
    --profile) PROFILE_OVERRIDE="${2:-}"; shift ;;
    --out) OUT_OVERRIDE="${2:-}"; shift ;;
    -h|--help) usage ;;
    *) echo "未知参数: $1（--help 查看用法）" >&2; exit 64 ;;
  esac
  shift
done

die() { echo "错误: $*" >&2; exit 1; }
say() { echo "==> $*"; }

# ---------- 1. 读取凭据 ----------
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
CERT="${CERT_OVERRIDE:-$SIGN_DIR/flashfind.cer}"
PROFILE="${PROFILE_OVERRIDE:-$SIGN_DIR/flashfind.p7b}"

# 相对路径按仓库根目录解析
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
  cat >&2 <<EOF
错误: 缺少调试证书或调试 Profile
  证书  : $CERT $( [ -f "$CERT" ] && echo '(已有)' || echo '(缺失)' )
  Profile: $PROFILE $( [ -f "$PROFILE" ] && echo '(已有)' || echo '(缺失)' )

申请步骤（需要已登录的华为开发者账号，一次性约 5 分钟）：
  1. AppGallery Connect → 我的项目 → 创建/选择项目 → 在项目中添加 HarmonyOS 应用，
     包名填 com.longge.flashfind（必须与 AppScope/app.json5 的 bundleName 一致）。
  2. 证书管理 → 新增证书 → 调试证书 → 上传 signing/flashfind.csr → 下载后存为 signing/flashfind.cer。
  3. 设备管理 → 添加设备 → 填入目标设备 UDID（运行 scripts/device-udid.sh 获取）。
  4. HAP Provision Profile 管理 → 添加 → 类型选调试 → 选刚申请的证书与设备 →
     下载后存为 signing/flashfind.p7b。
  5. 重新运行本脚本。
EOF
  exit 2
fi

# ---------- 2. 工具链定位 ----------
JAR="${FF_HAP_SIGN_TOOL:-}"
if [ -z "$JAR" ]; then
  for c in \
    "${DEVECO_SDK_HOME:-}/default/openharmony/toolchains/lib/hap-sign-tool.jar" \
    "${DEVECO_SDK_HOME:-}/openharmony/toolchains/lib/hap-sign-tool.jar" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar"; do
    if [ -n "$c" ] && [ -f "$c" ]; then JAR="$c"; break; fi
  done
fi
[ -n "$JAR" ] && [ -f "$JAR" ] || die "找不到 hap-sign-tool.jar（设置 DEVECO_SDK_HOME 或 FF_HAP_SIGN_TOOL）"

if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
  JAVA="$JAVA_HOME/bin/java"
elif [ -x "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" ]; then
  JAVA="/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java"
  JAVA_HOME="/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home"
elif command -v java >/dev/null 2>&1; then
  JAVA="$(command -v java)"
else
  die "找不到 Java（安装 DevEco Studio 或设置 JAVA_HOME）"
fi

if [ -z "${JAVA_HOME:-}" ]; then
  JAVA_HOME="$(cd "$(dirname "$JAVA")/.." && pwd)"
fi
export JAVA_HOME
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
export PATH="$JAVA_HOME/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH"

HDC="${FF_HDC:-}"
if [ -z "$HDC" ]; then
  for c in \
    "$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc" \
    "$(command -v hdc 2>/dev/null || true)"; do
    if [ -n "$c" ] && [ -x "$c" ]; then HDC="$c"; break; fi
  done
fi

# ---------- 3. 工程元信息 ----------
VERSION="$(sed -n 's/.*"versionName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
VERSION="${VERSION:-0.0.0}"
BUNDLE="$(sed -n 's/.*"bundleName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
BUNDLE="${BUNDLE:-com.longge.flashfind}"
COMPAT="$(sed -n 's/.*"compatibleSdkVersion"[^0-9]*([0-9.]*)[^0-9]*\([0-9][0-9]*\).*/\1/p' build-profile.json5 2>/dev/null | head -1)"
case "$COMPAT" in ''|*[!0-9]*) COMPAT=24 ;; esac

UNSIGNED="$ROOT/entry/build/default/outputs/default/entry-default-unsigned.hap"

# ---------- 4. 构建（可选） ----------
if [ "$SKIP_BUILD" != 1 ]; then
  HVIGOR=""
  if command -v hvigorw >/dev/null 2>&1; then
    HVIGOR="hvigorw"
  elif [ -x "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw" ]; then
    HVIGOR="/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw"
  fi
  [ -n "$HVIGOR" ] || die "找不到 hvigorw（安装 DevEco Studio 或把 hvigor/bin 加入 PATH）"
  say "构建未签名 HAP（hvigorw assembleHap）..."
  if ! "$HVIGOR" --mode module -p product=default -p module=entry@default assembleHap \
      --analyze=normal --parallel --incremental --no-daemon 2>&1 | tail -3; then
    die "hvigor 构建失败"
  fi
fi
[ -f "$UNSIGNED" ] || die "找不到未签名产物 ${UNSIGNED}（先去掉 --skip-build 构建一次）"

# ---------- 5. 签名 ----------
mkdir -p "$ROOT/dist"
OUT="${OUT_OVERRIDE:-$ROOT/dist/flashfind-$VERSION-signed.hap}"
say "签名 → $OUT"
if ! "$JAVA" -jar "$JAR" sign-app -mode localSign \
    -keyAlias "$KEY_ALIAS" -keyPwd "$KEY_PWD" \
    -appCertFile "$CERT" -profileFile "$PROFILE" -profileSigned 1 \
    -inFile "$UNSIGNED" -signAlg SHA256withECDSA \
    -keystoreFile "$STORE_FILE" -keystorePwd "$STORE_PWD" \
    -outFile "$OUT" -compatibleVersion "$COMPAT" 2>&1 | grep -E "ERROR|WARN|success|sign-app|fail" | tail -6; then
  die "hap-sign-tool 签名失败"
fi
[ -f "$OUT" ] || die "签名命令已执行但未生成 $OUT"

# ---------- 6. 校验 ----------
TMP="$(mktemp -d)"
if "$JAVA" -jar "$JAR" verify-app -inFile "$OUT" \
    -outCertChain "$TMP/cert.cer" -outProfile "$TMP/profile.p7b" >"$TMP/verify.log" 2>&1; then
  say "签名校验通过"
else
  echo "签名校验失败，日志如下：" >&2
  tail -20 "$TMP/verify.log" >&2
  rm -rf "$TMP"
  exit 1
fi
rm -rf "$TMP"

echo "产物: $OUT ($(wc -c < "$OUT" | tr -d ' ') 字节)"
echo "target: $BUNDLE  version: $VERSION  compatibleVersion: $COMPAT"

# ---------- 7. 安装（可选） ----------
if [ "$DO_INSTALL" = 1 ]; then
  [ -n "$HDC" ] && [ -x "$HDC" ] || die "找不到 hdc（设置 FF_HDC 或 DEVECO_SDK_HOME）"
  if [ -z "$DEVICE" ]; then
    TARGETS="$("$HDC" list targets 2>/dev/null | tr -d '\r' | awk 'NF && $0 !~ /Empty/ {print $1}')"
    COUNT="$(printf '%s\n' "$TARGETS" | awk 'NF' | wc -l | tr -d ' ')"
    if [ "$COUNT" = "0" ]; then
      cat >&2 <<EOF
错误: 没有在线的鸿蒙设备
  - 真机：用 USB 连接并开启「开发者模式 + USB 调试」，确认 hdc list targets 能看到设备
  - 模拟器：模拟器调试无需签名，直接 hdc install -r $UNSIGNED 即可
EOF
      exit 3
    elif [ "$COUNT" = "1" ]; then
      DEVICE="$TARGETS"
    else
      echo "发现多台设备，请用 --device 指定：" >&2
      printf '  %s\n' $TARGETS >&2
      exit 3
    fi
  fi

  say "安装到 $DEVICE ..."
  # hdc install 失败时退出码仍可能为 0，必须解析输出文本判断
  INSTALL_OUT="$("$HDC" -t "$DEVICE" install -r "$OUT" 2>&1 || true)"
  printf '%s\n' "$INSTALL_OUT" | tail -4
  if printf '%s\n' "$INSTALL_OUT" | grep -qiE 'error:|failed to install'; then
    cat >&2 <<EOF
安装失败。常见原因：
  1. 设备 UDID 不在调试 Profile 的 device-ids 中（「签名证书profile文件中缺少当前设备的udid配置」）
     → 运行 scripts/device-udid.sh 获取 UDID，在 AGC 把设备加入 Profile 后重新下载 flashfind.p7b
  2. Profile 的包名不是 $BUNDLE
  3. 证书、Profile、密钥库不是同一套申请流程产生的
  4. 设备系统版本低于 compatibleVersion ($COMPAT)
  5. 设备上已装有同包名但签名不同的版本（install sign info inconsistent）→ 先 hdc uninstall $BUNDLE 再装
EOF
    exit 4
  fi
  say "启动应用 ..."
  START_OUT="$("$HDC" -t "$DEVICE" shell aa start -a EntryAbility -b "$BUNDLE" 2>&1 || true)"
  printf '%s\n' "$START_OUT" | tail -2
  if printf '%s\n' "$START_OUT" | grep -qiE 'error:'; then
    echo "提示: 应用已安装，但启动返回错误，请检查设备日志（hdc hilog）" >&2
  fi
fi
