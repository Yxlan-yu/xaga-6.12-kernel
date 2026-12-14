#!/bin/bash
# Build the MT6895 Mali r54p1 stack from the OPPO Android 16 / Linux 6.12 release.
# Run after the matching kernel and vendor module build.
set -euo pipefail

WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$WS/kernel/xaga/scripts/toolchain.sh"
cd "$WS"
export CLANG=${CLANG:-/usr}
export OUT=${OUT:-$WS/out}
JOBS=${JOBS:-$(nproc)}
[ -x "$CLANG/bin/clang" ] || { echo "Missing $CLANG/bin/clang" >&2; exit 1; }
[ -f "$OUT/Module.symvers" ] || { echo "Build the kernel first" >&2; exit 1; }

A16W=$WS/vendor/mediatek/kernel_modules/gpu/mali-r54
MALI=$A16W/drivers/gpu/arm/midgard
DM=$WS/kernel/kernel_device_modules-6.12
export PATH="$CLANG/bin:$PATH:/usr/sbin"
export LD_LIBRARY_PATH="${CLANG_LIBPATH:-$CLANG/lib}:${LD_LIBRARY_PATH:-}"
export ARCH=arm64 LLVM=1 LLVM_IAS=1 MTK_PLATFORM=mt6895
export KCONFIG_EXT_PREFIX="$DM/"
export DEVICE_MODULES_REL_DIR=../kernel/kernel_device_modules-6.12
export DEVICE_MODULES_PATH='$(srctree)/../kernel/kernel_device_modules-6.12'
KM=(flock /tmp/xaga-vendor-build.lock make -C "$WS/kernel/kernel-6.12" O="$OUT" -j"$JOBS")

for rel in drivers/gpu/mediatek/gpufreq/v2 drivers/gpu/mediatek/ged drivers/misc/mediatek/mdpm drivers/misc/mediatek/qos; do
  CLANG="$CLANG" JOBS="$JOBS" bash "$WS/kernel/xaga/scripts/build-vendor-one.sh" "$rel"
done

# Both support modules must use the same public ABI headers as kbase.
SUPPORT=$OUT/gpu-support
mkdir -p "$SUPPORT"
cp "$A16W/drivers/base/arm/memory_group_manager/"{memory_group_manager.c,mtk_platform_utils.h} "$SUPPORT/"
cp "$A16W/drivers/base/arm/protected_memory_allocator/protected_memory_allocator.c" "$SUPPORT/"
cp "$WS/kernel/xaga/scripts/gpu/a16w-6.12.Kbuild" "$SUPPORT/Kbuild"
# Only one mmprofile implementation is linked into the runtime module pool.
MMP_UNUSED=src
if grep -q '^CONFIG_MTK_MMPROFILE_SUPPORT=y$' "$OUT/.config"; then
  MMP_UNUSED=dummy
fi
SYMS=$(mktemp "$OUT/xaga-gpu-exports.XXXXXX")
trap 'rm -f "$SYMS"' EXIT
python3 "$WS/kernel/xaga/scripts/vendor-symbols.py" "$DM" "$OUT" "$SUPPORT" "$MMP_UNUSED" > "$SYMS"
"${KM[@]}" M="$SUPPORT" modules KBUILD_EXTRA_SYMBOLS="$SYMS" \
  KCFLAGS="-I$A16W/include -I$MALI/include -I$DM/include -DCONFIG_MALI_MTK_GPU_PROTECTED_MEMORY_SUPPORT=1"

# Use the release's MT6895 fragments. External CONFIG assignments also need
# preprocessor definitions because they are absent from the kernel autoconf.h.
CONFIGS=()
DEFS=(-D__ANDROID_COMMON_KERNEL__)
while IFS= read -r option; do
  [[ $option =~ ^CONFIG_[A-Z0-9_]+=[ynm]$ ]] || continue
  CONFIGS+=("$option")
  case "$option" in
    *=y|*=m) DEFS+=("-D${option%=*}=1");;
  esac
done < <(cat "$A16W/config/fragment/base.fragment" "$A16W/config/fragment/mt6895.fragment")
CONFIGS+=(CONFIG_MALI_MIDGARD=m CONFIG_MALI_PLATFORM_NAME=mt6895 CONFIG_MALI_KUTF=n CONFIG_LARGE_PAGE_SUPPORT=y)
DEFS+=(-DCONFIG_MALI_MIDGARD=1 -DCONFIG_LARGE_PAGE_SUPPORT=1 "-DCONFIG_MALI_PLATFORM_NAME='\"mt6895\"'")
python3 "$WS/kernel/xaga/scripts/vendor-symbols.py" "$DM" "$OUT" "$MALI" "$MMP_UNUSED" > "$SYMS"
"${KM[@]}" M="$MALI" modules "${CONFIGS[@]}" \
  EXTRA_CFLAGS="${DEFS[*]}" KBUILD_EXTRA_SYMBOLS="$SYMS"

mkdir -p "$OUT/vb-modules"
for ko in \
  "$DM/drivers/gpu/mediatek/gpufreq/v2/mtk_gpufreq_wrapper.ko" \
  "$DM/drivers/gpu/mediatek/gpufreq/v2/mtk_gpufreq_mt6895.ko" \
  "$DM/drivers/gpu/mediatek/ged/ged.ko" \
  "$DM/drivers/misc/mediatek/mdpm/mtk_mdpm.ko" \
  "$DM/drivers/misc/mediatek/qos/mtk_qos.ko" \
  "$MALI/mali_kbase.ko" "$SUPPORT/mali_mgm.ko" "$SUPPORT/mali_prot_alloc.ko"; do
  "$CLANG/bin/llvm-strip" --strip-debug "$ko" -o "$OUT/vb-modules/$(basename "$ko")"
done
printf 'GPU modules collected in %s/vb-modules\n' "$OUT"
