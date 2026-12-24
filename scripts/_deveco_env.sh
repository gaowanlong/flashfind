#!/usr/bin/env bash
# 闪搜 FlashFind · 共用：定位 HarmonyOS 工具链并导出构建 / 签名所需环境。
# 被 scripts/*.sh 通过 `source` 引入（不单独执行）。
#
# 支持两种工具链布局：
#   1) DevEco Studio（macOS / Windows 应用包，目录形如 DevEco-Studio.app）：
#        <home>/Contents/tools/hvigor/bin/hvigorw、<home>/Contents/sdk、<home>/Contents/jbr
#   2) 官方 Command Line Tools（Linux / macOS 压缩包，无 IDE 的 CI 与环境）：
#        <home>/bin/hvigorw、<home>/hvigor/bin/hvigorw、<home>/sdk、<home>/tool/{node,jre}
#      <home> 为解压后的 command-line-tools 目录（也允许传它的上级目录）。
#
# 查找顺序（取 SDK apiVersion >= <min> 的第一个；都不满足时退回 apiVersion 最高者）：
#   FF_COMMANDLINE_TOOLS_DIR → ~/command-line-tools → FF_DEVECO_HOME →
#   ~/Applications/DevEco-Studio.app → /Applications/DevEco-Studio.app
#
# 导出：FF_TOOLCHAIN_HOME、FF_TOOLCHAIN_KIND（deveco|clt）、FF_TOOLCHAIN_API、
#       FF_DEVECO_HOME（兼容旧脚本，等于 FF_TOOLCHAIN_HOME）、HVIGOR、
#       JAVA_HOME、DEVECO_SDK_HOME、SIGN_JAR、PACK_JAR、HDC 与 PATH。

# 读取某个工具链安装的 SDK apiVersion（如 26）；失败返回非 0。
ff_deveco_api_version() {
  local home="${1%/}" f v
  for f in "$home/sdk/default/sdk-pkg.json" "$home/Contents/sdk/default/sdk-pkg.json"; do
    [ -f "$f" ] || continue
    v="$(sed -n 's/.*"apiVersion"[[:space:]]*:[[:space:]]*"\([0-9][0-9]*\)".*/\1/p' "$f" | head -1)"
    if [ -n "$v" ]; then
      printf '%s\n' "$v"
      return 0
    fi
  done
  return 1
}

# 把候选路径归一化成工具链根目录并打印；不是有效工具链则返回 1。
ff_normalize_toolchain_home() {
  local cand="${1%/}"
  [ -n "$cand" ] || return 1
  # 允许传解压包的上级目录（其下才是 command-line-tools/）
  if [ ! -d "$cand/sdk" ] && [ -d "$cand/command-line-tools/sdk" ]; then
    cand="$cand/command-line-tools"
  fi
  if [ -d "$cand/Contents/sdk" ] && [ -d "$cand/Contents/tools/hvigor" ]; then
    printf '%s\n' "$cand"
    return 0
  fi
  if [ -d "$cand/sdk" ] && { [ -x "$cand/hvigor/bin/hvigorw" ] || [ -x "$cand/bin/hvigorw" ]; }; then
    printf '%s\n' "$cand"
    return 0
  fi
  return 1
}

# ff_find_deveco <min_api>：打印满足 apiVersion >= min_api 的工具链根目录；
# 若没有满足下限的安装，则退回 apiVersion 最高的可用安装（供旧流程尽力而为）；都没有则返回 1。
ff_find_deveco() {
  local min="${1:-26}" cand home api best="" best_api=0
  local candidates=(
    "${FF_COMMANDLINE_TOOLS_DIR:-}"
    "$HOME/command-line-tools"
    "${FF_DEVECO_HOME:-}"
    "$HOME/Applications/DevEco-Studio.app"
    "/Applications/DevEco-Studio.app"
  )
  for cand in "${candidates[@]}"; do
    [ -n "$cand" ] || continue
    home="$(ff_normalize_toolchain_home "$cand")" || continue
    api="$(ff_deveco_api_version "$home" 2>/dev/null || true)"
    [ -n "$api" ] || api=0
    if [ "$api" -ge "$min" ]; then
      printf '%s\n' "$home"
      return 0
    fi
    if [ "$api" -gt "$best_api" ]; then
      best="$home"
      best_api="$api"
    fi
  done
  if [ -n "$best" ]; then
    printf '%s\n' "$best"
    return 0
  fi
  return 1
}

# ff_load_deveco_env <min_api>：导出工具链环境，设置 HVIGOR / JAVA_HOME / DEVECO_SDK_HOME /
# PATH 以及 SIGN_JAR（hap-sign-tool.jar）、PACK_JAR（app_packing_tool.jar）、HDC。
ff_load_deveco_env() {
  local min="${1:-26}" home api kind node_bin tool_lib
  home="$(ff_find_deveco "$min")" || return 1
  api="$(ff_deveco_api_version "$home" 2>/dev/null || true)"

  FF_TOOLCHAIN_HOME="$home"
  FF_DEVECO_HOME="$home"
  FF_TOOLCHAIN_API="${api:-0}"
  export FF_TOOLCHAIN_HOME FF_DEVECO_HOME FF_TOOLCHAIN_API

  if [ -d "$home/Contents/sdk" ]; then
    kind=deveco
    JAVA_HOME="$home/Contents/jbr/Contents/Home"
    DEVECO_SDK_HOME="$home/Contents/sdk"
    node_bin="$home/Contents/tools/node/bin"
    HVIGOR="$home/Contents/tools/hvigor/bin/hvigorw"
    PATH="$JAVA_HOME/bin:$node_bin:$home/Contents/tools/hvigor/bin:$DEVECO_SDK_HOME/default/openharmony/toolchains:$PATH"
  else
    kind=clt
    # Command Line Tools 26.x 官方要求 JDK 21：优先沿用外部 JAVA_HOME（CI 的 setup-java / 本机 JDK），
    # 否则退回压缩包自带 JRE（command-line-tools/tool/jre）。
    if [ -z "${JAVA_HOME:-}" ] || [ ! -x "$JAVA_HOME/bin/java" ]; then
      [ -x "$home/tool/jre/bin/java" ] || return 1
      JAVA_HOME="$home/tool/jre"
    fi
    DEVECO_SDK_HOME="$home/sdk"
    HVIGOR="$home/hvigor/bin/hvigorw"
    [ -x "$HVIGOR" ] || HVIGOR="$home/bin/hvigorw"
    PATH="$JAVA_HOME/bin:$home/tool/node/bin:$home/bin:$home/hvigor/bin:$DEVECO_SDK_HOME/default/openharmony/toolchains:$PATH"
  fi

  export JAVA_HOME DEVECO_SDK_HOME PATH HVIGOR
  export FF_TOOLCHAIN_KIND="$kind"

  tool_lib="$DEVECO_SDK_HOME/default/openharmony/toolchains/lib"
  SIGN_JAR="${FF_HAP_SIGN_TOOL:-$tool_lib/hap-sign-tool.jar}"
  PACK_JAR="${FF_APP_PACKING_TOOL:-$tool_lib/app_packing_tool.jar}"
  HDC="${FF_HDC:-$DEVECO_SDK_HOME/default/openharmony/toolchains/hdc}"
  export SIGN_JAR PACK_JAR HDC
  return 0
}
