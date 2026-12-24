#!/usr/bin/env bash
# 闪搜 FlashFind · 构建并整理 GitHub Release 资产到 dist/（不会自动 push / 自动发布）。
#
# 用法：
#   scripts/release.sh
#
# 产出（dist/）：
#   flashfind-<version>-unsigned.hap   未签名 HAP（仅模拟器可直装；真机走 DevEco 自动签名或调试签名）
#   flashfind-<version>-signed.hap     仅当 signing/ 下已有完整调试证书 + 调试 Profile 时生成（UDID 白名单设备）
#   flashfind-<version>-signed.app     仅当 signing/ 下已有 Developer ID 证书 + Developer ID Profile 时生成
#                                      （鸿蒙 PC 本地安装包：不绑 UDID、不依赖应用市场，用户开侧载开关后双击安装）
#   SHA256SUMS                         校验和
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

die() { echo "错误: $*" >&2; exit 1; }

VERSION="$(sed -n 's/.*"versionName"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' AppScope/app.json5 2>/dev/null | head -1)"
VERSION="${VERSION:-0.0.0}"

# ---------- 工具链环境（工程为 API 26，需要 DevEco Studio 26.0.1+） ----------
# shellcheck source=scripts/_deveco_env.sh
. "$ROOT/scripts/_deveco_env.sh"
ff_load_deveco_env 26 || die "找不到 HarmonyOS 工具链 26.0.1+（DevEco Studio 或官方 Command Line Tools；用 FF_COMMANDLINE_TOOLS_DIR / FF_DEVECO_HOME 指定）"
API_VER="$(ff_deveco_api_version "$FF_TOOLCHAIN_HOME" 2>/dev/null || true)"
[ "${API_VER:-0}" -ge 26 ] || die "当前工具链（$FF_TOOLCHAIN_HOME）SDK API 为 ${API_VER:-0}，工程需要 API 26（DevEco Studio 26.0.1+ 或 Command Line Tools 26.0.1+）"
[ -n "${HVIGOR:-}" ] && [ -x "$HVIGOR" ] || die "找不到 hvigorw（${HVIGOR:-}）"

echo "==> 构建未签名 HAP（v${VERSION}，release）..."
"$HVIGOR" --mode module -p product=default -p module=entry@default -p buildMode=release assembleHap \
  --analyze=normal --parallel --incremental --no-daemon 2>&1 | tail -3

UNSIGNED="entry/build/default/outputs/default/entry-default-unsigned.hap"
[ -f "$UNSIGNED" ] || die "未找到 $UNSIGNED"

mkdir -p dist
rm -f "dist/flashfind-$VERSION-unsigned.hap" "dist/flashfind-$VERSION-signed.hap" "dist/flashfind-$VERSION-signed.app" dist/SHA256SUMS
cp "$UNSIGNED" "dist/flashfind-$VERSION-unsigned.hap"
echo "  ✓ dist/flashfind-$VERSION-unsigned.hap"

if [ -f signing/flashfind.cer ] && [ -f signing/flashfind.p7b ] && [ -f signing/flashfind.p12 ]; then
  echo "==> 发现调试签名材料，生成签名 HAP..."
  ./scripts/sign-hap.sh --skip-build | tail -4
else
  echo "提示: 缺少 signing/flashfind.cer 或 .p7b，跳过调试签名 HAP（材料步骤见 signing/README.md）。"
fi

if [ -f signing/flashfind-developerid.cer ] && [ -f signing/flashfind-developerid.p7b ] && [ -f signing/flashfind.p12 ]; then
  echo "==> 发现 Developer ID 材料，生成本地安装包 .app..."
  ./scripts/sign-app.sh --skip-build | grep -E "校验|文件|大小|SHA-256" || true
else
  echo "提示: 缺少 signing/flashfind-developerid.cer 或 .p7b，跳过本地安装包 .app。"
  echo "      Developer ID 证书受限开放，申请步骤与邮件模板见 docs/developer-id-application.md。"
fi

(
  cd dist
  shopt -s nullglob
  files=(flashfind-*.hap flashfind-*.app)
  if [ "${#files[@]}" -eq 0 ]; then
    echo "错误: dist/ 下没有可校验的产物" >&2
    exit 1
  fi
  if command -v sha256sum >/dev/null 2>&1; then
    sha256sum "${files[@]}" > SHA256SUMS
  else
    shasum -a 256 "${files[@]}" > SHA256SUMS
  fi
  echo "==> dist/SHA256SUMS"
  cat SHA256SUMS
)

cat <<EOF

dist/ 资产已就绪（v${VERSION}）。发布到 GitHub 二选一：

1) 命令行（需已 gh auth login，且已发布过同 tag 时换新 tag / 删除旧 release）：
   gh release create v$VERSION dist/flashfind-$VERSION-*.* dist/SHA256SUMS \\
     --title "闪搜 FlashFind v$VERSION" --notes-file docs/release-notes-v$VERSION.md

2) GitHub 网页：仓库 → Releases → Draft a new release → Tag 填 v$VERSION →
   上传 dist/ 下的 flashfind-$VERSION-* 与 SHA256SUMS。

提示：发布说明里请写清各产物的适用对象——
  · flashfind-$VERSION-signed.app（如有）：鸿蒙 PC 本地安装包，双击安装；需 HarmonyOS 7.0.0.130 SP9+，
    并先在「设置 > 隐私和安全 > 高级」打开「允许来自非应用市场的应用」；
  · flashfind-$VERSION-unsigned.hap：模拟器可直装；真机用户用 DevEco Studio 26 自动签名；
  · flashfind-$VERSION-signed.hap（如有）：仅 UDID 已加入调试白名单的设备可用。
EOF
