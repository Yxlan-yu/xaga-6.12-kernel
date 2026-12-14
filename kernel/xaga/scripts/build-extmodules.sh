#!/bin/bash
# ---------------------------------------------------------------------------
# xaga 6.12 外部内核模块树构建（vendor/mediatek/kernel_modules）
#
# 与 scripts/build.sh 的分工：
#   scripts/build.sh          内核(out/) + 厂商设备模块(kernel/kernel_device_modules-6.12)
#   scripts/build-extmodules  EXT_MODULES 里的外部模块树(vendor/mediatek/kernel_modules)
#
# MTK 的 EXT_MODULES 机制（legacy build.config）：
#   1. kernel/kernel_device_modules-6.12/build.config.mtk_kernel_device_modules 里用
#      EXT_MODULES+="..." 列出“要跟着 GKI 内核一起编”的模块目录；
#      里面的路径是 **相对 KERNEL_DIR(kernel) 的**，所以外部模块写成
#      ../vendor/mediatek/kernel_modules/xxx。
#   2. 每个目录自带 Makefile，形如：
#        include $(KERNEL_SRC)/$(DEVICE_MODULES_REL_DIR)/Makefile.include   # 汇总 EXTRA_SYMBOLS
#        modules: $(MAKE) -C $(KERNEL_SRC) M=$(M) KBUILD_EXTRA_SYMBOLS="$(EXTRA_SYMBOLS)" $@
#      即：真正的编译由内核树(kernel)的 kbuild 完成，模块 Makefile 只是转发 +
#      补齐符号表/私有 CFLAGS。
#   3. 关键接线：M= 必须传 **相对 KERNEL_DIR 的路径**，且 O=$WS/out。
#      这样 kbuild 的产物目录 $(O)/$(M) = out/../vendor/... 会正确塌陷回源码目录，
#      .o/.ko/Module.symvers 全部落在模块源码树内（与 MTK 官方行为一致）。
#      若把 M 传成绝对路径，$(O)/$(M) 会变成 out/<绝对路径> 的畸形目录。
#
# 用法：./scripts/build-extmodules.sh [选项]
#   -l, --list          只打印解析出的 EXT_MODULES 清单（含可编性/跳过原因），不编译
#   -n, --dry-run       打印将要执行的命令，不编译
#   -o, --only <字串>   只编匹配的项（对相对路径做子串匹配，可重复；例：--only conninfra）
#   -d, --dir <目录>    追加编一个清单外的目录（相对 ws 或绝对路径；例：--dir vendor/mediatek/kernel_modules/fpsgo_cus）
#   -j, --jobs N        并行度（默认 nproc=32）
#   -s, --stop-on-error 首个失败即停（默认 keep-going，跑完再汇总）
#   -v, --verbose       回显完整 make 命令行
#       --log-dir DIR   每个模块的完整日志目录（默认 <ws>/logs/extmodules）
#   -h, --help          本帮助
#
# 前置条件（脚本只读检查，不会替你跑 build.sh 的写 out/ 目标）：
#   out/.config        已存在（./scripts/build.sh defconfig）
#   out/Module.symvers 已存在（./scripts/build.sh kernel，即 vmlinux 已编好）
#
# 构建顺序很重要：内核 → 厂商设备模块(kernel/kernel_device_modules-6.12) → 外部模块。
# 外部模块大量依赖 kernel/kernel_device_modules-6.12 侧导出的符号（aee/aed、mediatek-drm、
# connectivity build-in adapter 等），DM 没编完，外部模块会在 modpost 阶段报
# Undefined symbol。这正是 MTK 把 kernel/kernel_device_modules-6.12 排在 EXT_MODULES
# 第一项的原因。
# ---------------------------------------------------------------------------
set -uo pipefail

WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$WS/kernel/xaga/scripts/toolchain.sh"
CLANG=${CLANG:-/usr}          # XAGA-PORT: 宿主工具链优先
KERNEL=$WS/kernel/kernel-6.12
DMREL=kernel/kernel_device_modules-6.12
DM=$WS/$DMREL
OUT=${OUT:-$WS/out}
JOBS=${JOBS:-$(nproc)}
MTK_PLATFORM=${MTK_PLATFORM:-mt6895}
LOG_DIR=${LOG_DIR:-$WS/logs/extmodules}
CFG=$DM/build.config.mtk_kernel_device_modules

if [ -t 1 ]; then C_RED=$'\e[31m'; C_GRN=$'\e[32m'; C_YEL=$'\e[33m'; C_OFF=$'\e[0m'
else C_RED=; C_GRN=; C_YEL=; C_OFF=; fi

LIST_ONLY=0
DRY_RUN=0
VERBOSE=0
STOP_ON_ERROR=0
ONLY_FILTERS=()
EXTRA_DIRS=()

# ---- 与 scripts/build.sh 一致的接线变量 ------------------------------------
export PATH=$CLANG/bin:$PATH
export ARCH=arm64
export LLVM=1 LLVM_IAS=1
export MTK_PLATFORM
export KCONFIG_EXT_PREFIX=$DM/
export DEVICE_MODULES_REL_DIR=../$DMREL
export DEVICE_MODULES_PATH='$(srctree)/../'$DMREL
export DEVCIE_MODULES_INCLUDE='-I$(srctree)/../'$DMREL'/include'
export DEVICE_MODULES_INCLUDE=$DEVCIE_MODULES_INCLUDE

# 与 build.sh 的 DM_MAKE 同一份 KCFLAGS（模块模式下没有 Makefile.ext 的 LINUXINCLUDE 注入）
KCFLAGS_EXT="-I$DM/include -I$DM/include/uapi -I$DM -I$DM/drivers/misc/mediatek/include -I$DM/drivers/gpu/drm/mediatek/mediatek_v2 -I$DM/drivers/tee/teei/520/common/include ${EXTRA_KCFLAGS:-}"

# 传给模块 Makefile 的参数（模块 Makefile 会再转发给内核树）
EXT_ARGS=(O="$OUT" OUT_DIR="$OUT"
          KERNEL_SRC="$KERNEL"
          ARCH=arm64 LLVM=1 LLVM_IAS=1 V=0
          DEVICE_MODULES_REL_DIR="$DEVICE_MODULES_REL_DIR"
          DEVICE_MODULES_PATH="$DEVICE_MODULES_PATH"
          DEVCIE_MODULES_INCLUDE="$DEVCIE_MODULES_INCLUDE"
          KCONFIG_EXT_PREFIX="$KCONFIG_EXT_PREFIX"
          MTK_PLATFORM="$MTK_PLATFORM"
          KCFLAGS="$KCFLAGS_EXT"
          CONFIG_MTK_WIFI_6G_SUPPORT=n CONFIG_MTK_WIFI_DBDC_6G=n)

usage() { sed -n '2,50p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

while [ $# -gt 0 ]; do
  case "$1" in
    -l|--list)          LIST_ONLY=1 ;;
    -n|--dry-run)       DRY_RUN=1 ;;
    -o|--only)          ONLY_FILTERS+=("${2:?--only 需要一个参数}"); shift ;;
    -d|--dir)           EXTRA_DIRS+=("${2:?--dir 需要一个参数}"); shift ;;
    -j|--jobs)          JOBS="${2:?--jobs 需要一个参数}"; shift ;;
    -s|--stop-on-error) STOP_ON_ERROR=1 ;;
    -v|--verbose)       VERBOSE=1 ;;
    --log-dir)          LOG_DIR="${2:?--log-dir 需要一个参数}"; shift ;;
    -h|--help)          usage 0 ;;
    *) echo "未知参数: $1"; usage 1 ;;
  esac
  shift
done

# ---- 前置检查（只读，绝不写 out/）-----------------------------------------
need_prereq() {
  local fail=0
  [ -x "$CLANG/bin/clang" ] || { echo "缺少工具链: $CLANG/bin/clang" >&2; fail=1; }
  [ -f "$OUT/.config" ]     || { echo "缺少 $OUT/.config，请先运行: ./scripts/build.sh defconfig" >&2; fail=1; }
  [ -f "$OUT/Module.symvers" ] || { echo "内核尚未构建（缺 $OUT/Module.symvers），请先运行: ./scripts/build.sh kernel" >&2; fail=1; }
  [ -f "$CFG" ] || { echo "缺少 EXT_MODULES 清单: $CFG" >&2; fail=1; }
  [ -d "$KERNEL" ] || { echo "缺少内核树: $KERNEL" >&2; fail=1; }
  return $fail
}

# ---- 解析 EXT_MODULES ------------------------------------------------------
# build.config 里是 EXT_MODULES+="  <多行>  " ；路径相对 KERNEL_DIR。
parse_ext_modules() {
  awk '
    $0 ~ /^EXT_MODULES\+=?"/ {
      line = $0
      sub(/^EXT_MODULES\+=?"/, "", line)
      open = 1
      if (line ~ /"[[:space:]]*$/) { sub(/"[[:space:]]*$/, "", line); open = 0; print line; next }
      if (line != "") print line
      next
    }
    open {
      line = $0
      if (line ~ /"[[:space:]]*$/) { sub(/"[[:space:]]*$/, "", line); open = 0 }
      print line
    }
  ' "$CFG" | sed 's/[[:space:]]*#.*$//' | awk 'NF { print $1 }'
}

# 把一个 EXT_MODULES 条目解析成 "状态|绝对路径|相对KERNEL的M|说明"
resolve_entry() {
  local entry=$1 abs mrel
  case "$entry" in
    /*) abs=$(realpath -m "$entry") ;;
    *)  abs=$(realpath -m "$KERNEL/$entry") ;;
  esac
  if [ "${entry%/}" = "$DMREL" ] || [ "$abs" = "$DM" ]; then
    echo "SKIP|$DM|$entry|厂商设备模块，由 ./scripts/build.sh vendor 负责"
    return
  fi
  if [ ! -d "$abs" ]; then
    echo "SKIP|$abs|$entry|目录不存在（本仓无此项，已过滤）"
    return
  fi
  mrel=$(realpath -m --relative-to="$KERNEL" "$abs")
  echo "TODO|$abs|$mrel|"
}

# 匹配 --only
matches_only() {
  local mrel=$1 f
  [ ${#ONLY_FILTERS[@]} -eq 0 ] && return 0
  for f in "${ONLY_FILTERS[@]}"; do
    case "$mrel" in *"$f"*) return 0 ;; esac
    [ "$(basename "$mrel")" = "$f" ] && return 0
  done
  return 1
}

# Makefile 里是否定义了某个真正的目标规则（支持 "modules modules_install clean:" 这种合并写法）
has_rule() {
  sed -nE '/^[^[:space:]#%][^:]*:/{s/:.*//p}' "$1" 2>/dev/null | tr -s ' \t' '\n' | grep -qx "$2"
}

# 决定用哪个目标：模块 Makefile 自带 modules / all 规则，否则直接调内核树
module_target() {
  local dir=$1
  if [ -f "$dir/Makefile" ]; then
    if has_rule "$dir/Makefile" modules; then echo modules; return; fi
    if has_rule "$dir/Makefile" all;     then echo all;     return; fi
  fi
  echo "kbuild"
}

# DM 侧已产出的 Module.symvers（kbuild 直调时手工汇总成 KBUILD_EXTRA_SYMBOLS）
dm_extra_symbols() {
  find "$DM" -name '*Module.symvers' ! -name 'sum.Module.symvers.*' 2>/dev/null | sort | paste -sd' ' -
}

snapshot_kos() { find "$1" -name '*.ko' 2>/dev/null | sort; }

# 从日志里提取首个“真正有意义”的错误，优先级：
#   1) 编译器诊断 file:line:col: error: ...
#   2) modpost 的 ERROR: ...
#   3) make 的 *** 失败行
first_error() {
  local log=$1 e
  e=$(grep -m1 -E '^[^[:space:]].*:[0-9]+(:[0-9]+)?: (fatal )?error:' "$log")
  [ -z "$e" ] && e=$(grep -m1 -E '^ERROR: modpost:' "$log")
  [ -z "$e" ] && e=$(grep -m1 -E 'make\[[0-9]+\]: \*\*\*' "$log")
  [ -z "$e" ] && e=$(grep -m1 -E 'No rule to make target|No such file or directory' "$log")
  printf '%s' "$e" | cut -c1-300
}

# 原因分类（缺内部头 / 缺符号 / 需要内部仓库 / 与 6.12 API 不兼容 / 构建规则缺失）
classify_error() {
  local log=$1 fe=$2
  # modpost 未定义符号，或 KBUILD_EXTRA_SYMBOLS 里的 glob 没被展开
  if grep -q 'undefined!' "$log" || \
     grep -qE '\*Module\.symvers: (No such file|没有那个文件)' "$log"; then
    echo "缺符号"; return
  fi
  # 头文件找不到：厂商内部头未随 OSS 发布
  if grep -qE "fatal error: '.*' file not found" "$log" || \
     grep -qE 'fatal error: .*: (No such file|没有那个文件)' "$log"; then
    echo "缺内部头"; return
  fi
  # 目标目录空/规则缺失（多为内部仓库才有的 Makefile 未随 OSS 发布）
  if grep -qE "No rule to make target|No targets specified|没有规则可制作目标|没有指明目标" "$log"; then
    echo "需要内部仓库/构建规则"; return
  fi
  if grep -qE ': error: (too few arguments|too many arguments|implicit declaration of function|unknown type name|no member named|incompatible (pointer )?type|passing argument)' "$log" || \
     grep -qE ': error: .*(has no member|undeclared here)' "$log"; then
    echo "与 6.12 API 不兼容"; return
  fi
  if grep -qE 'error: .*\[-W[a-z-]*error\]' "$log" || grep -qE 'treated as error' "$log"; then
    echo "-Werror 误报"; return
  fi
  echo "待判定"
}

undefined_symbols() {
  grep -oE '"?[A-Za-z_][A-Za-z0-9_]*"? \[[^]]*\] undefined!' "$1" 2>/dev/null \
    | sed -E 's/^"?([A-Za-z_][A-Za-z0-9_]*)"?.*/\1/' | sort -u
}

main() {
  need_prereq || { echo "前置条件不满足，退出（未做任何编译）。" >&2; exit 2; }

  local entries=() line status abs mrel note n_todo=0
  while IFS= read -r line; do
    line=$(printf '%s' "$line" | tr -d '\r')
    [ -z "$line" ] && continue
    entries+=("$line")
  done < <(parse_ext_modules)

  # 清单外的目录（--dir，例如不在 EXT_MODULES 里、但想单独验证的模块）
  local d
  for d in "${EXTRA_DIRS[@]:-}"; do
    [ -z "$d" ] && continue
    case "$d" in
      /*) entries+=("$d") ;;
      *)  if [ -d "$WS/$d" ]; then entries+=("$WS/$d"); else entries+=("$d"); fi ;;
    esac
  done

  if [ ${#entries[@]} -eq 0 ]; then
    echo "未能从 $CFG 解析出 EXT_MODULES" >&2; exit 3
  fi

  echo "== 配置源: $CFG"
  echo "== 内核树: $KERNEL"
  echo "== 输出:   产物落在各模块源码目录内（MTK 官方行为）；out/ 只读"
  echo "== 清单（${#entries[@]} 项）"
  local plan=() p
  for p in "${entries[@]}"; do
    IFS='|' read -r status abs mrel note <<<"$(resolve_entry "$p")"
    if [ "$status" = TODO ] && ! matches_only "$mrel"; then
      status=SKIP; note="未命中 --only 过滤器"
    fi
    [ "$status" = TODO ] && n_todo=$((n_todo+1))
    if [ "$status" = TODO ]; then
      printf '  %-5s %-58s target=%-7s %s\n' "$status" "$p" "$(module_target "$abs")" "$note"
    else
      printf '  %-5s %-58s %s\n' "$status" "$p" "$note"
    fi
    plan+=("$status|$abs|$mrel|$note|$p")
  done

  [ "$LIST_ONLY" = 1 ] && { echo "== 共 $n_todo 项待编"; exit 0; }
  [ "$n_todo" -eq 0 ] && { echo "没有要编的项（检查 --only 过滤器）"; exit 4; }

  mkdir -p "$LOG_DIR"
  local results=() t0 t1 dur rc target log before after newkos
  local n_ok=0 n_fail=0 n_empty=0 n_skip=0
  local symvers_note

  for p in "${plan[@]}"; do
    IFS='|' read -r status abs mrel note orig <<<"$p"
    if [ "$status" != TODO ]; then n_skip=$((n_skip+1)); continue; fi

    # cfg80211 is an explicitly built external provider on this GKI profile.
    # The consumer must see the same enabled header API as that provider.
    wlan_flags=$KCFLAGS_EXT
    case "$abs" in
      */connectivity/wlan/core/gen4m)
        if [ ! -f "$OUT/external-cfg80211/Module.symvers" ]; then
          echo "Build cfg80211 with build-cfg80211.sh before the xaga WLAN module" >&2
          exit 1
        fi
        wlan_flags+=" -DCONFIG_CFG80211_MODULE=1"
        ;;
    esac
    target=$(module_target "$abs")
    sym_tmp=$(mktemp "$OUT/xaga-ext-exports.XXXXXX")
    unused_mmp=src
    grep -q '^CONFIG_MTK_MMPROFILE_SUPPORT=y$' "$OUT/.config" && unused_mmp=dummy
    python3 "$WS/kernel/xaga/scripts/vendor-symbols.py" "$DM" "$OUT" "$abs" "$unused_mmp" > "$sym_tmp"
    log="$LOG_DIR/$(printf '%s' "$mrel" | sed 's|^\.\./||; s|/|_|g').log"
    before=$(snapshot_kos "$abs")

    echo
    echo "== [$mrel] target=$target"
    if [ "$target" = kbuild ]; then
      symvers_note=$(dm_extra_symbols)
      cmd=(make -C "$KERNEL" M="$abs" "${EXT_ARGS[@]}" -j"$JOBS" modules)
      [ -n "$symvers_note" ] && cmd+=(KBUILD_EXTRA_SYMBOLS="$symvers_note")
    else
      cmd=(make -C "$abs" M="$abs" "${EXT_ARGS[@]}" -j"$JOBS" "$target")
    fi
    cmd+=("MODULE_PWD=$abs" "DEVICE_MODULES_FOLDER=$DM" "EXTRA_SYMBOLS=$sym_tmp"
          "KBUILD_EXTRA_SYMBOLS=$sym_tmp" "KCFLAGS=$wlan_flags" KBUILD_MODPOST_WARN=)
    if [ "$VERBOSE" = 1 ] || [ "$DRY_RUN" = 1 ]; then
      printf '   $ %s\n' "${cmd[*]}"
    fi
    [ "$DRY_RUN" = 1 ] && { results+=("DRYRUN|$mrel|-|$log|"); continue; }

    t0=$(date +%s)
    flock /tmp/xaga-vendor-build.lock "${cmd[@]}" >"$log" 2>&1
    rc=$?
    rm -f "$sym_tmp"
    t1=$(date +%s); dur=$((t1-t0))

    after=$(snapshot_kos "$abs")
    newkos=$(comm -13 <(printf '%s\n' "$before") <(printf '%s\n' "$after") | grep -v '^$' | tr '\n' ' ')

    if [ $rc -ne 0 ]; then
      n_fail=$((n_fail+1))
      local fe undef cat
      fe=$(first_error "$log")
      undef=$(undefined_symbols "$log" | tr '\n' ' ')
      cat=$(classify_error "$log" "$fe")
      printf '   %sFAIL%s  %ss  原因分类: %s\n' "$C_RED" "$C_OFF" "$dur" "$cat"
      printf '   首个错误: %s\n' "$fe"
      [ -n "$undef" ] && printf '   未定义符号: %s\n' "$undef"
      printf '   日志: %s\n' "$log"
      results+=("FAIL|$mrel|${dur}s|$cat|$log|$fe")
    elif [ -z "$newkos" ] && [ -z "$after" ]; then
      n_empty=$((n_empty+1))
      printf '   %sSKIP%s  %ss  退出码 0 但未产出 .ko（Kbuild 里 obj-m 全被注释=空壳模块）\n' "$C_YEL" "$C_OFF" "$dur"
      results+=("EMPTY|$mrel|${dur}s|-|$log|")
    elif [ -z "$newkos" ]; then
      n_ok=$((n_ok+1))
      printf '   %sOK%s    %ss  产物已存在（增量，未重编）: %s\n' "$C_GRN" "$C_OFF" "$dur" "$(printf '%s ' $after)"
      results+=("OK|$mrel|${dur}s|-|$log|$after")
    else
      n_ok=$((n_ok+1))
      printf '   %sOK%s    %ss  %s\n' "$C_GRN" "$C_OFF" "$dur" "$newkos"
      results+=("OK|$mrel|${dur}s|-|$log|$newkos")
    fi

    if [ $rc -ne 0 ] && [ "$STOP_ON_ERROR" = 1 ]; then
      echo; echo "--stop-on-error：中止"; break
    fi
  done

  # ---- 汇总 ----------------------------------------------------------------
  echo
  echo "================================================================"
  echo "== 汇总（OK=$n_ok  FAIL=$n_fail  空壳=$n_empty  跳过=$n_skip）"
  echo "================================================================"
  local r st m d cat log x
  printf '  %-7s %-56s %-6s %-14s %s\n' 状态 模块 耗时 原因分类 "产物 / 日志"
  for r in "${results[@]}"; do
    IFS='|' read -r st m d cat log x <<<"$r"
    printf '  %-7s %-56s %-6s %-14s %s\n' "$st" "$m" "$d" "$cat" \
      "$(if [ "$st" = OK ]; then echo "$x"; else echo "$log"; fi)"
  done

  echo
  echo "== 产物 .ko（本次新生成 / 已存在）"
  local any=0
  for r in "${results[@]}"; do
    IFS='|' read -r st m d cat log x <<<"$r"
    [ "$st" = OK ] || continue
    for k in $x; do printf '  %s\n' "$k"; any=1; done
  done
  [ "$any" = 0 ] && echo "  （无）"

  echo
  echo "== 日志目录: $LOG_DIR"
  [ "$n_fail" -ne 0 ] && exit 1
  exit 0
}

main
