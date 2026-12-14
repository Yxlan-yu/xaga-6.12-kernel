#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Restore real-hardware UFS supplies and driver-core probe ownership.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$WS" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
p = root / 'kernel/kernel_device_modules-6.12/drivers/ufs/ufs-mediatek.c'
s = p.read_text()
marker = 'XAGA-PORT: ufs-hardware-suppliers'
if marker not in s:
    a = s.index('\t/* supplier is not probed */', s.index('static int ufs_mtk_probe('))
    b = s.index('\n\terr = of_property_read_u32', a)
    s = s[:a] + '''\t/* XAGA-PORT: ufs-hardware-suppliers -- let driver core retry. */
\tif (link->status == DL_STATE_DORMANT) {
\t\terr = -EPROBE_DEFER;
\t\tgoto out;
\t}
''' + s[b:]
    a = s.index('static bool getenv_dbg_bypass = true;')
    assert 'module_exit(ufs_mtk_dbg_exit);' in s[a:]
    b = s.index('module_exit(ufs_mtk_dbg_exit);', a) + len('module_exit(ufs_mtk_dbg_exit);')
    s = s[:a] + 'module_platform_driver(ufs_mtk_pltform);' + s[b:]
    p.write_text(s)
    print('已应用补丁: ufs-hardware-suppliers (driver)')
else:
    print('已打过补丁: ufs-hardware-suppliers (driver)')

p = root / 'dtbo/mediatek/xiaomi_mt6895_common.dts'
s = p.read_text()
if marker not in s:
    # Newer main already restored all three rails behind XAGA_EMU_DT.
    # Preserve that hardware/emulator split instead of replacing its block.
    if 'XAGA-PORT (QEMU bring-up): 去掉 UFS 的电源域依赖。' not in s:
        anchor = '\t\t\tpower-domains = <&scpsys MT6895_POWER_DOMAIN_UFS0_SHUTDOWN>;'
        assert s.count(anchor) == 1
        assert '#ifndef XAGA_EMU_DT' in s
        assert 'vccq-supply = <&mt6363_vufs12>;' in s
        s = s.replace(anchor, '\t\t\t/* XAGA-PORT: ufs-hardware-suppliers -- preserve main DT supplies. */\n' + anchor, 1)
        p.write_text(s)
        print('已应用补丁: ufs-hardware-suppliers (DT, preserved main supplies)')
        sys.exit(0)
    a = s.index('\t\t\t/*\n\t\t\t * XAGA-PORT (QEMU bring-up): 去掉 UFS 的电源域依赖。')
    b = s.index('\n\t\t\tresets =', a)
    s = s[:a] + '''\t\t\t/* XAGA-PORT: ufs-hardware-suppliers -- same rails as 5.10. */
\t\t\tpower-domains = <&scpsys MT6895_POWER_DOMAIN_UFS0_SHUTDOWN>;
\t\t\tvcc-supply = <&mt6363_vemc>;
\t\t\t/* vufs12 stays always-on, as in the stock device tree. */
\t\t\tvccq2-supply = <&mt6363_vufs18>;
''' + s[b:]
    p.write_text(s)
    print('已应用补丁: ufs-hardware-suppliers (DT)')
else:
    print('已打过补丁: ufs-hardware-suppliers (DT)')
PY
