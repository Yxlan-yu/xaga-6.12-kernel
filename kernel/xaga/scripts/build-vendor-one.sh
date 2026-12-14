#!/bin/bash
# 编译单个 vendor 目录（与 build-vendor.sh 相同的环境/标志），flock 串行化。
# 用法: ./scripts/build-vendor-one.sh <相对 kernel/kernel_device_modules-6.12 的目录>
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$WS/kernel/xaga/scripts/toolchain.sh"
DM=$WS/kernel/kernel_device_modules-6.12
K=$WS/kernel/kernel-6.12
OUT=${OUT:-$WS/out}
if [ "$(cat "$OUT/.xaga-gki-tools" 2>/dev/null || true)" != "$XAGA_TOOLCHAIN_ID" ]; then
  echo "Build the device core with gki-device-build.sh before vendor modules" >&2
  exit 1
fi
REL=${1:?用法: build-vendor-one.sh <dir> [CONFIG_FOO=m ...]}
shift
MODULE_DIR=$(realpath -e "$DM/$REL")
case "$MODULE_DIR" in
  "$DM"/*|"$WS"/vendor/*) ;;
  *) echo "Module must be under the device module tree or vendor/" >&2; exit 2;;
esac
JOBS=${JOBS:-8}
read -r -a MODULE_TARGETS <<< "${MODULE_TARGET:-modules}"

export PATH=${CLANG:-/usr}/bin:$PATH
export ARCH=arm64 LLVM=1 LLVM_IAS=1
export MTK_PLATFORM=${MTK_PLATFORM:-mt6895}
export KCONFIG_EXT_PREFIX=$DM/
export DEVICE_MODULES_REL_DIR=../kernel/kernel_device_modules-6.12
export DEVICE_MODULES_PATH='$(srctree)/../kernel/kernel_device_modules-6.12'

VENDOR_INC=""
[ -d "$OUT/vendor-inc" ] && VENDOR_INC="-I$OUT/vendor-inc"
export KCFLAGS="-I$DM/include -I$DM/include/uapi -I$DM -I$DM/drivers/misc/mediatek/include \
 -I$DM/drivers/gpu/drm/mediatek/mediatek_v2 -I$DM/drivers/tee/teei/520/common/include \
 -I$DM/drivers/interconnect/mediatek -I$DM/drivers/misc/mediatek/aee/aed \
 -I$DM/drivers/misc/mediatek/hwccf/include -I$DM/drivers/misc/mediatek/typec/tcpc \
 -I$DM/drivers/misc/mediatek/mtk-interconnect -I$DM/drivers/misc/mediatek/mm_monitor \
 -I$DM/drivers/misc/mediatek/smi -I$DM/drivers/clk/mediatek -I$DM/drivers/memory \
 -I$DM/drivers/soc/mediatek -I$DM/drivers/tee/teei/520/tz_driver/include \
 -I$DM/drivers/tee/teei/520/teei_fp $VENDOR_INC"

# A kernel-only rebuild changes Module.symvers mtime without changing vendor ABI.
# Retain vendor exports; validate the packaged modules against the current CRCs.
# Only one mmprofile implementation is linked into the runtime module pool.
MMP_UNUSED=src
if grep -q '^CONFIG_MTK_MMPROFILE_SUPPORT=y$' "$OUT/.config"; then
  MMP_UNUSED=dummy
fi
# Aggregate and child Module.symvers can contain the same exports. Feed modpost
# one fresh definition per provider/symbol, excluding the directory being built.
SYMS=$(mktemp "$OUT/xaga-vendor-exports.XXXXXX")
trap 'rm -f "$SYMS"' EXIT
python3 "$WS/kernel/xaga/scripts/vendor-symbols.py" "$DM" "$OUT" "$REL" "$MMP_UNUSED" > "$SYMS"

flock /tmp/xaga-vendor-build.lock make -C "$K" O="$OUT" M="$MODULE_DIR" \
  KCFLAGS="$KCFLAGS" KBUILD_EXTRA_SYMBOLS="$SYMS" KBUILD_MODPOST_WARN="${KBUILD_MODPOST_WARN:-}" \
  -j"$JOBS" "$@" "${MODULE_TARGETS[@]}"
