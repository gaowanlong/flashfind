#!/usr/bin/env bash
# 闪搜 FlashFind · 构建并整理 GitHub Release 资产到 dist/（不会自动 push / 自动发布）。
#
# 用法：
#   scripts/release.sh
#
# 产出（dist/）：
#   flashfind-<version>-unsigned.hap   所有设备可用的未签名包（使用者用 DevEco 自动签名，或按 signing/README.md 申请自己的调试签名）
#   flashfind-<version>-signed.hap     仅当 signing/ 下已有完整调试证书 + 调试 Profile 时生成（白名单设备可直接 hdc install）
#   SHA256SUMS                         校验和
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

VERSION="$(sed -n 's/.*"versionName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
VERSION="${VERSION:-0.0.0}"

# ---------- 工具链环境 ----------
if [ -n "${JAVA_HOME:-}" ] && [ -x "$JAVA_HOME/bin/java" ]; then
  :
elif [ -x "/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home/bin/java" ]; then
  export JAVA_HOME="/Applications/DevEco-Studio.app/Contents/jbr/Contents/Home"
elif command -v java >/dev/null 2>&1; then
  export JAVA_HOME="$(cd "$(dirname "$(command -v java)")/.." && pwd)"
else
  echo "错误: 找不到 Java（安装 DevEco Studio 或设置 JAVA_HOME）" >&2
  exit 1
fi
export DEVECO_SDK_HOME="${DEVECO_SDK_HOME:-/Applications/DevEco-Studio.app/Contents/sdk}"
export PATH="$JAVA_HOME/bin:/Applications/DevEco-Studio.app/Contents/tools/node/bin:/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin:$PATH"

HVIGOR="$(command -v hvigorw 2>/dev/null || true)"
if [ -z "$HVIGOR" ] && [ -x "/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw" ]; then
  HVIGOR="/Applications/DevEco-Studio.app/Contents/tools/hvigor/bin/hvigorw"
fi
[ -n "$HVIGOR" ] || { echo "错误: 找不到 hvigorw（安装 DevEco Studio）" >&2; exit 1; }

echo "==> 构建未签名 HAP（v${VERSION}）..."
"$HVIGOR" --mode module -p product=default -p module=entry@default assembleHap \
  --analyze=normal --parallel --incremental --no-daemon 2>&1 | tail -3

UNSIGNED="entry/build/default/outputs/default/entry-default-unsigned.hap"
[ -f "$UNSIGNED" ] || { echo "错误: 未找到 $UNSIGNED" >&2; exit 1; }

mkdir -p dist
rm -f "dist/flashfind-$VERSION-unsigned.hap" "dist/flashfind-$VERSION-signed.hap" dist/SHA256SUMS
cp "$UNSIGNED" "dist/flashfind-$VERSION-unsigned.hap"
echo "  ✓ dist/flashfind-$VERSION-unsigned.hap"

if [ -f signing/flashfind.cer ] && [ -f signing/flashfind.p7b ] && [ -f signing/flashfind.p12 ]; then
  echo "==> 发现完整签名材料，生成签名包..."
  ./scripts/sign-hap.sh --skip-build | tail -4
else
  echo "提示: 缺少 signing/flashfind.cer 或 .p7b，跳过签名包（只整理未签名 HAP）。"
  echo "      申请步骤见 signing/README.md；申请后重跑本脚本即可附上 signed HAP。"
fi

(
  cd dist
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum flashfind-*.hap > SHA256SUMS
  else
    shasum -a 256 flashfind-*.hap > SHA256SUMS
  fi
  echo "==> dist/SHA256SUMS"
  cat SHA256SUMS
)

cat <<EOF

dist/ 资产已就绪（v${VERSION}）。发布到 GitHub 二选一：

1) 命令行（需已 gh auth login）：
   gh release create v$VERSION dist/flashfind-$VERSION-*.hap dist/SHA256SUMS \\
     --title "闪搜 FlashFind v$VERSION" --notes-file docs/release-notes-v$VERSION.md

2) GitHub 网页：仓库 → Releases → Draft a new release → Tag 填 v$VERSION →
   上传 dist/ 下的 flashfind-$VERSION-unsigned.hap（及签名包、SHA256SUMS）。

提示：发布说明里请写清楚——普通鸿蒙设备用户请下载 unsigned HAP 用 DevEco 自动签名，
或按 README §11 把 UDID 加入调试白名单后使用 signed HAP。
EOF
