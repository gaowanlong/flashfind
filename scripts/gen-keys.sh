#!/usr/bin/env bash
# 闪搜 FlashFind · 生成项目专属的签名密钥库（ECC P-256）与证书请求文件（CSR）。
#
# 用法：
#   scripts/gen-keys.sh            首次生成；若 signing/flashfind.p12 已存在则拒绝
#   scripts/gen-keys.sh --force    覆盖重新生成（旧证书/Profile 将全部失效，需重新申请）
#
# 产物（均被 .gitignore 排除，切勿提交或外传）：
#   signing/flashfind.p12        密钥库（PKCS12），上传 AGC 用的私钥
#   signing/flashfind.csr        证书请求文件，上传到 AGC「证书管理」申请调试证书
#   signing/credentials.txt      签名脚本读取的密码与别名
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

FORCE=0
[ "${1:-}" = "--force" ] && FORCE=1

SIGN_DIR="${FF_SIGN_DIR:-$ROOT/signing}"
mkdir -p "$SIGN_DIR"

P12="$SIGN_DIR/flashfind.p12"
CSR="$SIGN_DIR/flashfind.csr"
CRED="$SIGN_DIR/credentials.txt"
ALIAS="${KEY_ALIAS:-flashfind}"

if [ -f "$P12" ] && [ "$FORCE" != 1 ]; then
  echo "已存在 ${P12}。"
  echo "  - 继续申请证书请直接去 AGC 上传 $CSR"
  echo "  - 确需重新生成（旧材料全部作废）请加 --force"
  exit 1
fi

JAR="${FF_HAP_SIGN_TOOL:-}"
if [ -z "$JAR" ]; then
  for c in \
    "${DEVECO_SDK_HOME:-}/default/openharmony/toolchains/lib/hap-sign-tool.jar" \
    "${DEVECO_SDK_HOME:-}/openharmony/toolchains/lib/hap-sign-tool.jar" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/lib/hap-sign-tool.jar"; do
    if [ -n "$c" ] && [ -f "$c" ]; then JAR="$c"; break; fi
  done
fi
[ -n "$JAR" ] && [ -f "$JAR" ] || { echo "错误: 找不到 hap-sign-tool.jar（设置 DEVECO_SDK_HOME 或 FF_HAP_SIGN_TOOL）" >&2; exit 1; }

if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
  JAVA="$JAVA_HOME/bin/java"
elif [ -x "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" ]; then
  JAVA="/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java"
elif command -v java >/dev/null 2>&1; then
  JAVA="$(command -v java)"
else
  echo "错误: 找不到 Java（安装 DevEco Studio 或设置 JAVA_HOME）" >&2
  exit 1
fi

rand_hex() {
  if command -v openssl >/dev/null 2>&1; then
    openssl rand -hex 10
  else
    od -An -N10 -tx1 /dev/urandom | tr -d ' \n'
  fi
}

# 允许通过环境变量指定密码；否则随机生成
STORE_PWD="${FF_STORE_PWD:-$(rand_hex)}"
KEY_PWD="${FF_KEY_PWD:-$(rand_hex)}"
SUBJECT="${FF_CERT_SUBJECT:-C=CN,O=LongGe,OU=FlashFind,CN=FlashFind}"

echo "==> 生成密钥对（ECC NIST-P-256，alias=${ALIAS}）→ $P12"
rm -f "$P12" "$CSR"
"$JAVA" -jar "$JAR" generate-keypair \
  -keyAlias "$ALIAS" -keyPwd "$KEY_PWD" \
  -keyAlg ECC -keySize NIST-P-256 \
  -keystoreFile "$P12" -keystorePwd "$STORE_PWD" 2>&1 | grep -E "ERROR|success|fail" || true

echo "==> 生成证书请求 → $CSR"
"$JAVA" -jar "$JAR" generate-csr \
  -keyAlias "$ALIAS" -keyPwd "$KEY_PWD" -subject "$SUBJECT" \
  -signAlg SHA256withECDSA \
  -keystoreFile "$P12" -keystorePwd "$STORE_PWD" \
  -outFile "$CSR" 2>&1 | grep -E "ERROR|success|fail" || true

[ -f "$P12" ] && [ -f "$CSR" ] || { echo "错误: 密钥库或 CSR 生成失败" >&2; exit 1; }

cat > "$CRED" <<EOF
# FlashFind 本机签名凭据（切勿提交到 Git / 切勿外传）
# 由 scripts/gen-keys.sh 生成于 $(date +%F)
STORE_FILE=signing/flashfind.p12
STORE_PWD=$STORE_PWD
KEY_ALIAS=$ALIAS
KEY_PWD=$KEY_PWD

# AGC 申请调试证书后：上传 signing/flashfind.csr，把下载的 .cer 改名 signing/flashfind.cer
# AGC 申请调试 Profile 后：把下载的 .p7b 改名 signing/flashfind.p7b
# 然后运行：scripts/sign-hap.sh --install
EOF

chmod 600 "$CRED" "$P12"
chmod 644 "$CSR"

echo "完成："
ls -la "$P12" "$CSR" "$CRED" | awk '{print "  " $5 "\t" $9}'
echo
echo "下一步：把 signing/flashfind.csr 上传到 AppGallery Connect「证书管理」申请调试证书，"
echo "并把目标设备的 UDID（scripts/device-udid.sh）加入调试设备，再申请调试 Profile（包名 com.longge.flashfind）。"
