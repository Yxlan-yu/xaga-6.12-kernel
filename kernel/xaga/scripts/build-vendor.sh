#!/bin/bash
# 厂商模块构建（对齐 MTK Makefile.include.ddk / bazel 的真实模型）
#
# ★ 为什么不能 `make M=$DM modules`（整棵树一次编）：
#   Makefile.include.ddk 把所有子目录的 Module.symvers 聚合为 KBUILD_EXTRA_SYMBOLS。
#   整棵树一次编时，那些"正在被链接"的模块的符号表同时也被当作外部符号导入 →
#   modpost 对每个导出符号都看到两份 → 86 条 "'xxx' exported twice" 硬错误，必然失败。
#   MTK 原生是**一次只编一个模块目录**（Bazel/ ddK 的粒度），所以不存在这个问题。
#
# 本脚本：按目录逐个构建，每个目录的 KBUILD_EXTRA_SYMBOLS = 其它所有目录的 Module.symvers
#        （排除它自己 + 排除内核自身），两轮：第一轮允许缺失符号，第二轮严格。
set -uo pipefail

WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
# Shared temporary orchestration files must have a single owning build.
exec 201>/tmp/xaga-vendor-full-build.lock
flock -n 201 || { echo "Another full vendor build is already running" >&2; exit 75; }
source "$WS/kernel/xaga/scripts/toolchain.sh"
DM=$WS/kernel/kernel_device_modules-6.12
K=$WS/kernel/kernel-6.12
OUT=${OUT:-$WS/out}
if [ "$(cat "$OUT/.xaga-gki-tools" 2>/dev/null || true)" != "$XAGA_TOOLCHAIN_ID" ]; then
  echo "Build the device core with gki-device-build.sh before vendor modules" >&2
  exit 1
fi
ROUNDS=${ROUNDS:-2}
PAR=${PAR:-12}
JOBS=${JOBS:-4}
LOG=${LOG_DIR:-$WS/logs/vendor}; rm -rf "$LOG"; mkdir -p "$LOG"

CLANG=${CLANG:-/usr}          # XAGA-PORT: 宿主工具链优先
export PATH=$CLANG/bin:$PATH
export ARCH=arm64 LLVM=1 LLVM_IAS=1
export MTK_PLATFORM=${MTK_PLATFORM:-mt6895}
export KCONFIG_EXT_PREFIX=$DM/
export DEVICE_MODULES_REL_DIR=../kernel/kernel_device_modules-6.12
export DEVICE_MODULES_PATH='$(srctree)/../kernel/kernel_device_modules-6.12'

VENDOR_INC=""
if [ -f "$WS/kernel/xaga/scripts/vendor-includes.txt" ]; then
  python3 "$WS/kernel/xaga/scripts/make-vendor-incdir.py" "$OUT" >/dev/null 2>&1 || true
  [ -d "$OUT/vendor-inc" ] && VENDOR_INC="-I$OUT/vendor-inc"
fi
export KCFLAGS="-I$DM/include -I$DM/include/uapi -I$DM -I$DM/drivers/misc/mediatek/include \
 -I$DM/drivers/gpu/drm/mediatek/mediatek_v2 -I$DM/drivers/tee/teei/520/common/include \
 -I$DM/drivers/interconnect/mediatek -I$DM/drivers/misc/mediatek/aee/aed \
 -I$DM/drivers/misc/mediatek/hwccf/include -I$DM/drivers/misc/mediatek/typec/tcpc \
 -I$DM/drivers/misc/mediatek/mtk-interconnect -I$DM/drivers/misc/mediatek/mm_monitor \
 -I$DM/drivers/misc/mediatek/smi -I$DM/drivers/clk/mediatek -I$DM/drivers/memory \
 -I$DM/drivers/soc/mediatek -I$DM/drivers/tee/teei/520/tz_driver/include \
 -I$DM/drivers/tee/teei/520/teei_fp \
 $VENDOR_INC"
export K DM OUT JOBS LOG WS

# ---- 1) 按 .config 精确挑选「本配置下真会产生 .ko 的目录」 -------------------
python3 - "$DM" "$OUT/.config" > /tmp/vdirs.txt <<'PY'
import os, re, sys
dm, cfg = sys.argv[1], sys.argv[2]
on = set()
for line in open(cfg, encoding='utf-8', errors='replace'):
    m = re.match(r'CONFIG_(\w+)=m$', line.strip())
    if m:
        on.add(m.group(1))
res = []
for root, dirs, files in os.walk(dm):
    mk = None
    for cand in ('Makefile', 'Kbuild'):
        if cand in files:
            mk = os.path.join(root, cand); break
    if not mk:
        continue
    try:
        txt = open(mk, encoding='utf-8', errors='replace').read()
    except OSError:
        continue
    # A DDK target can be a composite module with all C files below it.
    # Select .o producers, not container Makefiles that only list subdirs.
    logical = txt.replace(chr(92) + chr(10), ' ')
    hit = any('.o' in m.group(1) for m in
              re.finditer(r'^\s*obj-m\s*[:+]?=([^\n#]*)', logical, re.M))
    if not hit:
        for m2 in re.finditer(r'^\s*obj-\$[({]CONFIG_(\w+)[)}]\s*[:+]?=([^\n#]*)', logical, re.M):
            if m2.group(1) in on and '.o' in m2.group(2):
                hit = True
                break
    if hit:
        res.append(root)
print('\n'.join(sorted(res)))
PY
# 补上「源码在 src/ 等子目录、没有直接 .c」的目录（按目录扫描会遗漏）
if [ -f "$WS/kernel/xaga/scripts/vendor-extra-dirs.txt" ]; then
  while IFS= read -r rel; do
    case "$rel" in ''|\#*) continue ;; esac
    [ -d "$DM/$rel" ] && echo "$DM/$rel" >> /tmp/vdirs.txt
  done < "$WS/kernel/xaga/scripts/vendor-extra-dirs.txt"
  sort -u /tmp/vdirs.txt -o /tmp/vdirs.txt
fi
# 去掉被其它目录包含的父目录：父目录构建会连带子目录，导致同一批模块产出两份符号表
# （表现为 modpost "'xxx' exported twice"）。只保留最深层目录。
python3 - /tmp/vdirs.txt "$OUT/.config" > /tmp/vdirs2.txt <<'PY2'
import sys, re
ds = [l.strip() for l in open(sys.argv[1]) if l.strip()]
cfg = open(sys.argv[2]).read()
excluded = ['/gpu_bm/mtk_gpu_qos_bringup', '/mdp/mdp_drv_dummy']
if 'CONFIG_MTK_SENSOR_ARCHITECTURE="2.0"\n' in cfg:
    # Child Makefiles use the broad SENSOR_SUPPORT switch even when the
    # architecture-1.0 parent would never select those hardware drivers.
    excluded += ['/sensor/1.0']
tee = re.search(r'^CONFIG_MICROTRUST_TEE_VERSION="([^"]+)"$', cfg, re.M)
if not tee and any(d.endswith('/drivers/tee/teei/520') for d in ds):
    excluded += ['/teei/510']
if tee:
    excluded += ['/teei/' + v for v in ('510', '520') if v != tee.group(1)]
for soc in ('6886', '6897', '6899', '6983', '6985', '6989'):
    if not re.search(r'^CONFIG_MTK_SWPM_MT' + soc + r'=[ym]$', cfg, re.M):
        excluded += ['/swpm/modules/debug/v' + soc]
if not re.search(r'^CONFIG_MTK_AUTO_MBRAINK=[ym]$', cfg, re.M):
    excluded += ['/auto_mbraink']
if 'CONFIG_MTK_TINYSYS_SCP_CM4_SUPPORT=y\n' not in cfg:
    excluded += ['/scp/cm4']
if 'CONFIG_MTK_TINYSYS_SSPM_V3=y\n' in cfg:
    excluded += ['/sspm/v1', '/sspm/v2']
if 'CONFIG_MTK_PLAT_POWER_6893=y\n' not in cfg:
    excluded += ['/mcupm/v1']
if 'CONFIG_MTK_MMPROFILE_SUPPORT=y\n' in cfg:
    excluded += ['/mmp/dummy']
else:
    excluded += ['/mmp/src']
if 'CONFIG_MTK_VOW_DSP_VERSION="ver02"\n' in cfg:
    excluded += ['/vow/ver01']
ds = [d for d in ds if not any(d.endswith(e) or e + '/' in d for e in excluded)]
ds.sort()
keep = []
for i, d in enumerate(ds):
    # 保留父目录、丢弃其子目录（父目录的 Makefile 会 obj-y 包含子目录，两者都编会重复产出符号表）
    # DDK providers can live below a parent that does not traverse them.
    # vendor-symbols.py removes all self exports and deduplicates aggregates,
    # so parent/child targets are safe when serialized by the build lock.
    keep.append(d)
print('\n'.join(keep))
PY2
mapfile -t DIRS < /tmp/vdirs2.txt
echo "== 本配置下会产生 .ko 的目录: ${#DIRS[@]} 个"

# ---- 2) 单目录构建单元 ------------------------------------------------------
export DIRS_STR="$(printf '%s ' "${DIRS[@]}")"
cat > /tmp/_vb_one.sh <<'ONE'
#!/bin/bash
set -uo pipefail
d=$1; warn=$2
DIRS="$DIRS_STR"
rel=${d#$DM/}
logf="$LOG/$(echo "$rel" | tr '/' '_').log"
syms=$(mktemp "$OUT/xaga-vendor-exports.XXXXXX")
trap 'rm -f "$syms"' EXIT
unused_mmp=src
if grep -q '^CONFIG_MTK_MMPROFILE_SUPPORT=y$' "$OUT/.config"; then unused_mmp=dummy; fi
python3 "$WS/kernel/xaga/scripts/vendor-symbols.py" "$DM" "$OUT" "$rel" "$unused_mmp" > "$syms" || exit 1
flock /tmp/xaga-vendor-build.lock make -C "$K" O="$OUT" M="$d" KCFLAGS="$KCFLAGS" \
     KBUILD_EXTRA_SYMBOLS="$syms" KBUILD_MODPOST_WARN="$warn" \
     -j"$JOBS" modules > "$logf" 2>&1
rc=$?
if [ $rc -ne 0 ]; then
  echo "FAIL $rel" >> "$LOG/.failures"
  exit 1
fi
echo "OK $rel" >> "$LOG/.ok"
ONE
chmod +x /tmp/_vb_one.sh

# ---- 3) 多轮 -----------------------------------------------------------------
for r in $(seq 1 "$ROUNDS"); do
  # kbuild tests whether this variable is nonempty: even "0" means warning mode.
  # The final round must have an empty value and resolve every dependency.
  warn=1
  if [ "$r" -eq "$ROUNDS" ]; then warn=; fi
  : > "$LOG/.failures"; : > "$LOG/.ok"
  echo "== 第 $r/$ROUNDS 轮（KBUILD_MODPOST_WARN=$warn）"
  printf '%s\n' "${DIRS[@]}" | xargs -P "$PAR" -I{} /tmp/_vb_one.sh {} "$warn"
  echo "   成功 $(wc -l < "$LOG/.ok" 2>/dev/null || echo 0) / 失败 $(wc -l < "$LOG/.failures" 2>/dev/null || echo 0)"
done

echo "== .ko 总数: $(find "$DM" -name '*.ko' | wc -l)"
echo "== 编译失败目录（$LOG）："
sort -u "$LOG/.failures" 2>/dev/null | head -40
echo "== 仍有未解析符号的模块："
grep -l 'undefined!' "$LOG"/*.log 2>/dev/null | sed "s|$LOG/||;s|\.log$||" | head -20

if [ -s "$LOG/.failures" ] || grep -q 'undefined!' "$LOG"/*.log 2>/dev/null; then
  echo "Vendor build failed strict dependency validation" >&2
  exit 1
fi
