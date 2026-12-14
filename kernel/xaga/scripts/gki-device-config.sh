#!/bin/bash
# Configure the vendor build without copying vendor core-kernel overrides.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$WS/kernel/xaga/scripts/toolchain.sh"
REFERENCE=${REFERENCE:-$WS/out/gki-reference}
OUT=${OUT:-$WS/out/gki-device}
[ -f "$REFERENCE/.config" ] || { echo "Build/configure the GKI reference first" >&2; exit 1; }
mkdir -p "$OUT"
python3 "$WS/kernel/xaga/scripts/gki-vendor-config.py" --output "$OUT/vendor-only.config"
cp "$REFERENCE/.config" "$OUT/.config"
bash "$WS/kernel-6.12/scripts/kconfig/merge_config.sh" -m -O "$OUT" \
  "$OUT/.config" "$OUT/vendor-only.config"
KCONFIG_EXT_PREFIX="$WS/kernel/kernel_device_modules-6.12/" \
  make -C "$WS/kernel-6.12" O="$OUT" ARCH=arm64 "LLVM=$LLVM" "RUSTC=$RUSTC" olddefconfig
python3 - "$REFERENCE/.config" "$OUT/.config" <<'PY'
import json
from pathlib import Path
import re
import sys

def config(path):
    result = {}
    for line in path.read_text().splitlines():
        match = re.match(r'(?:# )?CONFIG_(\w+)(?:=(.*)| is not set)$', line)
        if match:
            result[match[1]] = match[2] if match[2] is not None else 'n'
    return result

reference, device = map(Path, sys.argv[1:])
a, b = config(reference), config(device)
changes = {name: dict(reference=value, device=b.get(name, 'n'))
           for name, value in a.items() if b.get(name, 'n') != value}
(device.parent / 'core-config-differences.json').write_text(json.dumps(changes, indent=2) + '\n')
critical = ['RUST', 'DEBUG_INFO_BTF', 'CFI_CLANG', 'MODVERSIONS', 'GENDWARFKSYMS',
            'EXTENDED_MODVERSIONS', 'SCHED_CLASS_EXT', 'SMP', 'PREEMPT']
for name in critical:
    if a.get(name, 'n') != b.get(name, 'n'):
        sys.exit(f'Vendor configuration changed ABI-sensitive CONFIG_{name}')
required_vendor = ['DEVICE_MODULES_ARCH_MEDIATEK', 'COMMON_CLK_MT6895',
                   'DEVICE_MODULES_MTK_SCPSYS', 'DEVICE_MODULES_SCSI_UFS_MEDIATEK',
                   'DEVICE_MODULES_PHY_MTK_UFS', 'DEVICE_MODULES_MTK_IOMMU',
                   'DEVICE_MODULES_MTK_SMI', 'MTK_DVFSRC', 'MTK_DVFSRC_HELPER',
                   'INTERCONNECT_MTK_MMQOS_MT6895', 'DEVICE_MODULES_USB_MTU3_XAGA',
                   'DEVICE_MODULES_PHY_MTK_XSPHY_XAGA',
                   'DEVICE_MODULES_DRM_MEDIATEK']
for name in required_vendor:
    if b.get(name, 'n') == 'n':
        sys.exit(f'Required xaga driver silently disabled: CONFIG_{name}')
print(f'Core configuration differences to review: {len(changes)}; ABI validation still required')
PY
