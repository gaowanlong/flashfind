#!/usr/bin/env bash
# 闪搜 FlashFind · 列出当前连接的鸿蒙设备及其 UDID（用于加入 AppGallery Connect 调试设备白名单）。
#
# 用法：
#   scripts/device-udid.sh
#
# 说明：
#   - 真机调试签名（debug profile）只允许安装到 device-ids 白名单里的设备，最多 100 台；
#   - 把本脚本输出的 UDID 逐个添加到 AGC「设备管理」，再申请/更新 HAP Provision Profile，
#     下载新的 .p7b 覆盖 signing/flashfind.p7b 后重新运行 scripts/sign-hap.sh。
set -euo pipefail

HDC="${FF_HDC:-}"
if [ -z "$HDC" ]; then
  for c in \
    "${DEVECO_SDK_HOME:-}/default/openharmony/toolchains/hdc" \
    "/Applications/DevEco-Studio.app/Contents/sdk/default/openharmony/toolchains/hdc" \
    "$(command -v hdc 2>/dev/null || true)"; do
    if [ -n "$c" ] && [ -x "$c" ]; then HDC="$c"; break; fi
  done
fi
[ -n "$HDC" ] && [ -x "$HDC" ] || { echo "错误: 找不到 hdc（设置 FF_HDC 或 DEVECO_SDK_HOME）" >&2; exit 1; }

TARGETS="$("$HDC" list targets 2>/dev/null | tr -d '\r' | awk 'NF && $0 !~ /Empty/ {print $1}')"
if [ -z "$TARGETS" ]; then
  cat >&2 <<'EOF'
未发现在线设备。
  - 真机：USB 连接 + 开启开发者模式与 USB 调试
  - 模拟器：在 DevEco Studio 的 Device Manager 启动后重跑
EOF
  exit 1
fi

print_one() {
  local dev="$1"
  local product type udid raw
  product="$("$HDC" -t "$dev" shell param get const.product.name 2>/dev/null | tr -d '\r' | tr -d '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  type="$("$HDC" -t "$dev" shell param get const.product.devicetype 2>/dev/null | tr -d '\r' | tr -d '\n' | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')"
  raw="$("$HDC" -t "$dev" shell bm get --udid 2>/dev/null | tr -d '\r' || true)"
  udid="$(printf '%s\n' "$raw" | grep -oE '[0-9A-Fa-f]{16,64}' | head -1 || true)"
  echo "设备      : $dev"
  echo "型号      : ${product:-未知}"
  echo "设备类型  : ${type:-未知}"
  if [ -n "$udid" ]; then
    echo "UDID      : $udid"
  else
    echo "UDID      : 获取失败（原始输出：$(printf '%s' "$raw" | tr '\n' ' ' | cut -c1-120)）"
  fi
  echo
}

for d in $TARGETS; do
  print_one "$d"
done

cat <<'EOF'
用法：
  1. 复制上面的 UDID → 登录 AppGallery Connect →「用户与访问 / 设备管理」→ 添加设备（类型选对应设备类型）；
  2. 「我的项目」→ 你的应用 →「HAP Provision Profile 管理」→ 新建/编辑调试 Profile，勾选新设备；
  3. 下载新的 .p7b 覆盖 signing/flashfind.p7b，然后重新执行 scripts/sign-hap.sh --install。
EOF
