#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# Restore the actual SCMI provider for hardware. Its private headers and
# registration entry points are present in this checkout of ACK 6.12.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$WS" <<'PY'
from pathlib import Path
import sys
root = Path(sys.argv[1])
d = root / 'kernel/kernel_device_modules-6.12/drivers/misc/mediatek/tinysys_scmi'
changes = {}
marker = 'XAGA-PORT: tinysys-scmi-provider'
p = d / 'Makefile'
s = p.read_text()
if marker in s:
    print('已打过补丁: tinysys-scmi-provider')
    sys.exit(0)
assert 'obj-m += xaga-scmi-stub.o' in s
assert '#include <common.h>' in (d/'tinysys.c').read_text()
assert (root/'kernel/drivers/firmware/arm_scmi/common.h').is_file()
# Unique, qualified include names avoid the flattened vendor common.h/notify.h.
p = d / 'tinysys.c'
s = p.read_text().replace('#include <common.h>', '#include <drivers/firmware/arm_scmi/common.h>', 1)
s = s.replace('#include <notify.h>', '#include <drivers/firmware/arm_scmi/notify.h>', 1)
changes[p] = s
p = d / 'tinysys-scmi-drv.c'
s = p.read_text()
def replace(old, new):
    global s
    assert s.count(old) == 1, f'SCMI anchor missing or ambiguous: {old[:80]!r}'
    s = s.replace(old, new, 1)
for call in ('common_set(ph, feature_id, p1, p2, p3, p4, p5)',
             'common_get(ph, feature_id, p1, rvalue)',
             'slbc_ctrl(ph, cmd, slbc_resv1, slbc_resv2, slbc_resv3, slbc_resv4, rvalue)'):
    old = '\tret = tinysys_ops->' + call + ';'
    replace(old, '\tif (!ph || !tinysys_ops)\n\t\treturn -EPROBE_DEFER;\n\n' + old)
replace('\tstruct scmi_device *sdev = t_info->sdev;', '''\tstruct scmi_device *sdev;

\tif (!t_info || !t_info->sdev)
\t\treturn -EPROBE_DEFER;
\tsdev = t_info->sdev;''')
replace('''\t\tpr_err("tinysys-scmi register fail!, ret = %d\\n", ret);
\t\tret = -EPROBE_DEFER;
\t\tgoto CLEAN;''', '''\t\tpr_err("tinysys-scmi register fail!, ret = %d\\n", ret);
\t\treturn ret;''')
replace('''\t\tpr_err("tinysys-scmi protocol get fail!, ret = %ld\\n", PTR_ERR(tinysys_ops));
\t\tret = -EPROBE_DEFER;''', '''\t\tpr_err("tinysys-scmi protocol get fail!, ret = %ld\\n", PTR_ERR(tinysys_ops));
\t\tret = PTR_ERR(tinysys_ops);
\t\ttinysys_ops = NULL;''')
replace('''\t\tpr_err("tinysys-scmi t_info alloc fail\\n");
\t\treturn -ENOMEM;''', '''\t\tpr_err("tinysys-scmi t_info alloc fail\\n");
\t\tret = -ENOMEM;
\t\tgoto CLEAN;''')
replace('CLEAN:\n', 'CLEAN:\n\ttinysys_ops = NULL;\n')
anchor = 'static const struct scmi_device_id scmi_id_table[] = {'
replace(anchor, '''static void scmi_tinysys_remove(struct scmi_device *sdev)
{
#ifdef TINYSYS_SCMI_DEBUG
\tdevice_remove_file(&sdev->dev, &dev_attr_tinysys_scmi_debug);
#endif
\tt_info = NULL;
\ttinysys_ops = NULL;
\tscmi_tinysys_unregister();
}

''' + anchor)
replace('\t.probe = scmi_tinysys_probe,', '\t.probe = scmi_tinysys_probe,\n\t.remove = scmi_tinysys_remove,')
changes[p] = s
p = d / 'Kconfig'
s = p.read_text()
anchor = '\ttristate "Specify TINYSYS SCMI Interface Support"'
assert s.count(anchor) == 1
changes[p] = s.replace(anchor, anchor + '\n\tdepends on ARM_SCMI_PROTOCOL', 1)
# Write the marker last, after all anchored source changes succeeded.
changes[d/'Makefile'] = '''# SPDX-License-Identifier: GPL-2.0
# XAGA-PORT: tinysys-scmi-provider -- real firmware transport, no QEMU stub.
obj-$(CONFIG_MTK_TINYSYS_SCMI) += tinysys-scmi.o
tinysys-scmi-y := tinysys-scmi-drv.o tinysys.o
ccflags-y += -I$(srctree)
'''
for p, content in changes.items():
    p.write_text(content)
print('已应用补丁: tinysys-scmi-provider')
PY
