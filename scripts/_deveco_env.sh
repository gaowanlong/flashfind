#!/usr/bin/env bash
# 闪搜 FlashFind · 共用：定位 DevEco Studio 安装目录并导出工具链环境。
# 被 scripts/*.sh 通过 `source` 引入，不单独执行。
#
# 背景：
#   - 工程已升级到 API 26（build-profile.json5 中 "26.0.1"），必须用 DevEco Studio 26.0.1+
#     的 hvigor/SDK 才能编译；
#   - 本机可能同时装有旧版（/Applications/DevEco-Studio.app，API 24）和新版
#     （~/Applications/DevEco-Studio.app，API 26），因此按 SDK apiVersion 自动挑选。
#   - 可用 FF_DEVECO_HOME 强制指定 DevEco Studio 安装目录（.app 包路径）。

# 读取某个 DevEco Studio 安装的 SDK apiVersion（如 26）；失败返回非 0。
ff_deveco_api_version() {
  local home="$1" f
  f="$home/Contents/sdk/default/sdk-pkg.json"
  [ -f "$f" ] || return 1
  sed -n 's/.*"apiVersion"[[:space:]]*:[[:space:]]*"\([0-9][0-9]*\)".*/\1/p' "$f" | head -1
}

# ff_find_deveco <min_api>：打印满足 apiVersion >= min_api 的 DevEco 目录；
# 若没有满足下限的安装，则退回 apiVersion 最高的可用安装（供旧流程尽力而为）；都没有则返回 1。
ff_find_deveco() {
  local min="${1:-26}" cand api best="" best_api=0
  for cand in "${FF_DEVECO_HOME:-}" "$HOME/Applications/DevEco-Studio.app" "/Applications/DevEco-Studio.app"; do
    [ -n "$cand" ] || continue
    [ -d "$cand/Contents" ] || continue
    [ -x "$cand/Contents/tools/hvigor/bin/hvigorw" ] || continue
    api="$(ff_deveco_api_version "$cand" 2>/dev/null || true)"
    [ -n "$api" ] || api=0
    if [ "$api" -ge "$min" ]; then
      printf '%s\n' "$cand"
      return 0
    fi
    if [ "$api" -gt "$best_api" ]; then
      best="$cand"
      best_api="$api"
    fi
  done
  if [ -n "$best" ]; then
    printf '%s\n' "$best"
    return 0
  fi
  return 1
}

# ff_load_deveco_env <min_api>：导出 JAVA_HOME / DEVECO_SDK_HOME / PATH，
# 并设置 SIGN_JAR（hap-sign-tool.jar）、PACK_JAR（app_packing_tool.jar）、HDC。
ff_load_deveco_env() {
  local min="${1:-26}" home
  home="$(ff_find_deveco "$min")" || return 1
  FF_DEVECO_HOME="$home"
  export FF_DEVECO_HOME
  export JAVA_HOME="$home/Contents/jbr/Contents/Home"
  export DEVECO_SDK_HOME="$home/Contents/sdk"
  export PATH="$JAVA_HOME/bin:$home/Contents/tools/node/bin:$home/Contents/tools/hvigor/bin:$DEVECO_SDK_HOME/default/openharmony/toolchains:$PATH"
  local tool_lib="$DEVECO_SDK_HOME/default/openharmony/toolchains/lib"
  SIGN_JAR="${FF_HAP_SIGN_TOOL:-$tool_lib/hap-sign-tool.jar}"
  PACK_JAR="${FF_APP_PACKING_TOOL:-$tool_lib/app_packing_tool.jar}"
  HDC="${FF_HDC:-$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc}"
  return 0
}
