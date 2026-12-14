#!/bin/bash
# build-ksu-lkm.sh — 为 xaga 6.12.58 GKI 内核外置编译匹配的 KernelSU LKM
#
# 与 build-ksu-6.18.sh（inside-kernel, CONFIG_KSU=y）不同，本脚本走 LKM 模式：
#   - 内核代码零改动（不动 GKI 核心，不影响 core CRC 审计）
#   - kernelsu.ko 对着我们自己的 out/gki-device 输出树编译，符号/结构精确匹配
#   - check_symbol 校验内核符号引用全部落在 vmlinux
#
# 用法: build-ksu-lkm.sh [kernelsu_src_dir]
#   未给目录时自动 clone tiann/KernelSU v3.3.2 到 out/kernelsu-src
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
cd "$WS"
source kernel/xaga/scripts/toolchain.sh

KERNEL_SRC=$WS/kernel-6.12
OUT=$WS/out/gki-device
KSU_COMMIT=fdd2012b811825045f757d6dc502707558f140f7   # v3.3.2
KSU_SRC=${1:-$WS/out/kernelsu-src}

# 前置：内核输出树必须已构建（System.map / vmlinux / .config / Module.symvers）
for f in "$OUT/.config" "$OUT/System.map" "$OUT/vmlinux" "$OUT/Module.symvers" \
         "$OUT/include/config/kernel.release"; do
  [ -f "$f" ] || { echo "缺少内核构建产物: $f（先跑 gki-device-build.sh）" >&2; exit 1; }
done

# 1) 取 KernelSU 源码
if [ ! -d "$KSU_SRC/.git" ]; then
  echo "== clone KernelSU @ $KSU_COMMIT =="
  git clone https://github.com/tiann/KernelSU.git "$KSU_SRC"
  git -C "$KSU_SRC" checkout "$KSU_COMMIT"
fi
[ "$(git -C "$KSU_SRC" rev-parse HEAD)" = "$KSU_COMMIT" ] || {
  echo "KernelSU 源码 commit 不匹配" >&2; exit 1; }

KSU_KERNEL=$KSU_SRC/kernel
REL=$(cat "$OUT/include/config/kernel.release")
echo "== kernel release: $REL =="
echo "== KSU: $(git -C "$KSU_SRC" describe --tags --always) =="

# 2) 依赖检查（Kconfig: KSU depends on KPROBES && EXT4_FS；符号解析要 KALLSYMS_ALL）
for sym in CONFIG_KPROBES=y CONFIG_EXT4_FS=y CONFIG_KALLSYMS_ALL=y CONFIG_MODULES=y; do
  grep -q "^$sym$" "$OUT/.config" || { echo "内核配置缺 $sym" >&2; exit 1; }
done

# 3) 6.12 树外编译 output dir patch（ddk 文档：6.10 提交破坏了 $(src)/%.c 规则）
#    临时给内核源码打补丁，退出时恢复，绝不污染 GKI 核心源码。
MBF="$KERNEL_SRC/scripts/Makefile.build"
PATCHMARK='# XAGA-KSU-OUTDIR-PATCH'
if ! grep -q "$PATCHMARK" "$MBF"; then
  cp "$MBF" "$MBF.xaga-ksu-bak"
  trap 'mv -f "$MBF.xaga-ksu-bak" "$MBF"' EXIT
  cat >>"$MBF" <<'EOF'

# XAGA-KSU-OUTDIR-PATCH: 6.12 树外模块用 src/ 指定源码时的 .c/.S 规则（ddk 文档）
# .c：来自内核 Makefile.build 内置规则的 src 变体
$(obj)/%.o: $(src)/%.c $(recordmcount_source) FORCE
	$(call if_changed_rule,cc_o_c)
	$(call cmd,force_checksrc)
# .S：KernelSU preinit/blob.S 用 .incbin 嵌入 runner.elf，树外时源码在 $(src)
$(obj)/%.o: $(src)/%.S FORCE
	$(call if_changed_rule,as_o_S)
EOF
fi

# 4) 外置编译 kernelsu.ko
# KernelSU LKM 靠 kallsyms 在运行时解析内核私有符号（path_umount / init_mm /
# __arm64_sys_close 等），这些符号内核没 EXPORT_SYMBOL → modpost 严格模式会误报
# undefined。必须 KBUILD_MODPOST_WARN=1 让它们降级为 warning；后续 check_symbol
# 会逐个核实这些符号确实存在于 vmlinux（真正的闭包校验）。
export PATH=$CLANG/bin:$PATH ARCH=arm64 LLVM=1 LLVM_IAS=1 KBUILD_MODPOST_WARN=1
export KCFLAGS="-I$KERNEL_SRC/include -I$OUT/include"
ODIR=$KSU_SRC/out-xaga-6.12
mkdir -p "$ODIR"
echo "== 编译 kernelsu.ko（CONFIG_KSU=m，modpost=warn） =="
make -C "$KERNEL_SRC" O="$OUT" M="$ODIR" src="$KSU_KERNEL" \
  CONFIG_KSU=m -j"${JOBS:-$(nproc)}" modules
[ -f "$ODIR/kernelsu.ko" ] || { echo "kernelsu.ko 未生成" >&2; exit 1; }

# 4.5) 清空 kernelsu.ko 的 __versions 段
# KernelSU LKM 靠 kallsyms 运行时解析私有符号，不使用 modversion CRC；
# 其 check_symbol 工具硬性要求 __versions 段 size=0。我们用完整 GKI 输出树编译，
# 内核开了 CONFIG_BASIC_MODVERSIONS（GKI ABI 合规必需），modpost 会填入 CRC 表。
# 这里用 llvm-objcopy 以空内容替换该段（不动内核 .config，GKI 合规不受影响），
# 与官方 ddk 精简 kdir 产生的空 __versions 效果一致。
echo "== 清空 __versions 段（KSU LKM 要求） =="
: >"$ODIR/_empty_versions"
"${CLANG}/bin/llvm-objcopy" --update-section __versions="$ODIR/_empty_versions" \
  "$ODIR/kernelsu.ko" || true
# 兜底：直接改 ELF section header 的 sh_size=0（section 保留，check_symbol 能找到）
python3 - "$ODIR/kernelsu.ko" <<'PY'
import struct, sys
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
e_shoff = struct.unpack_from('<Q', d, 0x28)[0]
e_shentsize = struct.unpack_from('<H', d, 0x3A)[0]
e_shnum = struct.unpack_from('<H', d, 0x3C)[0]
e_shstrndx = struct.unpack_from('<H', d, 0x3E)[0]
shstr = struct.unpack_from('<Q', d, e_shoff + e_shstrndx * e_shentsize + 0x18)[0]
for i in range(e_shnum):
    sh = e_shoff + i * e_shentsize
    noff = struct.unpack_from('<I', d, sh)[0]
    name = bytes(d[shstr + noff:]).split(b'\0')[0]
    if name == b'__versions':
        size = struct.unpack_from('<Q', d, sh + 0x20)[0]
        if size:
            struct.pack_into('<Q', d, sh + 0x20, 0)
            open(p, 'wb').write(d)
        print(f'  __versions sh_size: {size} -> 0')
        break
else:
    print('  WARNING: __versions section not found')
PY
"${CLANG}/bin/llvm-readelf" -S "$ODIR/kernelsu.ko" 2>/dev/null | grep __versions || true

# 5) 校验内核符号引用（check_symbol 检查 ko 里每个内核符号都在 vmlinux）
echo "== check_symbol 校验符号闭包 =="
"${CLANG}/bin/clang" "$KSU_KERNEL/tools/check_symbol.c" -o "$ODIR/check_symbol"
VMLINUX=""
for v in "$OUT/vmlinux" "$KERNEL_SRC/vmlinux"; do
  [ -f "$v" ] && { VMLINUX=$v; break; }
done
[ -n "$VMLINUX" ] || { echo "找不到 vmlinux" >&2; exit 1; }
"$ODIR/check_symbol" "$ODIR/kernelsu.ko" "$VMLINUX"

# 6) 校验 vermagic 与内核 release 一致
VM=$(/usr/lib/llvm-22/bin/llvm-readelf -p .modinfo "$ODIR/kernelsu.ko" | grep -o "vermagic=.*" | head -1)
echo "== vermagic: $VM =="
echo "$VM" | grep -q "$REL" || { echo "vermagic 与 kernel release 不符" >&2; exit 1; }

# 7) 交付
DEST=${KSU_OUT:-$WS/out/kernelsu.ko}
cp "$ODIR/kernelsu.ko" "$DEST"
/usr/lib/llvm-22/bin/llvm-strip --strip-debug "$DEST"
echo "✓ $DEST ($(stat -c%s "$DEST") bytes)"
