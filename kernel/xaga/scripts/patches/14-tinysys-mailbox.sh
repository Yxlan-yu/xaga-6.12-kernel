#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# The real SCMI provider needs the tinysys_mbox DT supplier, not mtk-mbox's IPI API.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$WS" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1]) / 'kernel/kernel_device_modules-6.12'
changes = {}
p = root / 'drivers/mailbox/mtk-mbox-mailbox.c'
s = p.read_text()
marker = 'XAGA-PORT: tinysys-mailbox'
if marker in s:
    print('已打过补丁: tinysys-mailbox')
    sys.exit(0)
old = '''\t\tmbu->mlink[i].irq = platform_get_irq(pdev, i);
\t\tif (!mbu->mlink[i].irq)
\t\t\tdev_notice(dev, "failed to get irq");'''
assert s.count(old) == 1
s = s.replace(old, '''\t\terr = platform_get_irq(pdev, i);
\t\tif (err < 0)
\t\t\treturn err;
\t\tmbu->mlink[i].irq = err;''', 1)
a = s.index('static __init int mtk_tinysys_mbox_driver(void)')
b = s.index('module_init(mtk_tinysys_mbox_driver);', a) + len('module_init(mtk_tinysys_mbox_driver);')
s = s[:a] + '''/* XAGA-PORT: tinysys-mailbox -- include module unregister and OF aliases. */
MODULE_DEVICE_TABLE(of, tinysys_mbox_of_ids);
module_platform_driver(tinysys_mbox_drv);''' + s[b:]
changes[p] = s
p = root / 'drivers/mailbox/Makefile'
s = p.read_text()
assert 'obj-$(CONFIG_MTK_TINYSYS_MBOX)' not in s
changes[p] = s + '\n# XAGA-PORT: tinysys-mailbox -- restore the OSS Bazel target.\nobj-$(CONFIG_MTK_TINYSYS_MBOX) += mtk-mbox-mailbox.o\n'
p = root / 'drivers/misc/mediatek/tinysys_scmi/Kconfig'
s = p.read_text()
anchor = '\tdepends on ARM_SCMI_PROTOCOL'
assert s.count(anchor) == 1, 'Apply patch 13 first'
changes[p] = s.replace(anchor, '\tdepends on ARM_SCMI_PROTOCOL && MAILBOX\n\tselect MTK_TINYSYS_MBOX', 1)
for p, content in changes.items():
    p.write_text(content)
print('已应用补丁: tinysys-mailbox')
PY
