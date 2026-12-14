#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# MT6895: never touch DSI MMIO before the power domain and clocks are ready.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$WS" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]) / 'kernel/kernel_device_modules-6.12/drivers/gpu/drm/mediatek/mediatek_v2/mtk_dsi.c'
s = p.read_text()
marker = 'XAGA-PORT: dsi-probe-power'
if marker in s:
    print('已打过补丁: dsi-probe-power')
    sys.exit(0)
start = s.index('static int mtk_dsi_probe(')
end = s.index('\nstatic void mtk_dsi_remove(', start)
probe = s[start:end]
def replace(old, new):
    global probe
    assert probe.count(old) == 1, f'DSI anchor missing or ambiguous: {old[:90]!r}'
    probe = probe.replace(old, new, 1)

def replace_nested(old, new):
    # main's full_dsi_init path nests the optional LK handoff one level deeper.
    if '\n' + old not in probe and not probe.startswith(old):
        old = '\n'.join(('\t' + line) if line else line for line in old.split('\n'))
        new = '\n'.join(('\t' + line) if line else line for line in new.split('\n'))
    replace(old, new)

# These debug reads were added by the newer display driver. A powered-off
# MT6895 display bus can hang the CPU on readl(), before dev_info even runs.
a = probe.index('\tdev_info(dev, "DSI_STATE_DGB6-9')
b = probe.index('\tdsi->phy =', a)
probe = probe[:a] + '\t/* XAGA-PORT: dsi-probe-power -- no early register dumps. */\n' + probe[b:]
replace('\tunsigned int alias;\n', '\tunsigned int alias;\n\tbool runtime_held = false, phy_on = false;\n\tbool engine_on = false, digital_on = false;\n\tbool irq_requested = false;\n')
replace('\twritel(0, dsi->regs + DSI_INTSTA);\n\twritel(0, dsi->regs + DSI_INTEN);\n', '')
# Requesting a shared IRQ may immediately run a handler that reads MMIO.
# Move the entire IRQ setup after the LK handoff acquires power and clocks.
a = probe.index('\tnum_irqs = platform_irq_count(pdev);')
b = probe.index('\tpm_runtime_enable(dev);', a)
irq = probe[a:b]
probe = probe[:a] + probe[b:]
irq = irq.replace('if (num_irqs) {', 'if (num_irqs < 0) {\n\t\tret = num_irqs;\n\t\tgoto error;\n\t}\n\n\tif (num_irqs > 0) {', 1)
irq = irq.replace('\t\t\tret = -EPROBE_DEFER;\n\t\t\tgoto error;', '\t\t\tret = irq;\n\t\t\tgoto error;', 1)
irq = irq.replace('\t\t\tret = -EPROBE_DEFER;\n', '', 1)
irq = irq.replace('\t}\n\tinit_waitqueue_head', '\t\tirq_requested = true;\n\t}\n\tinit_waitqueue_head', 1)
irq = irq.replace('\tinit_waitqueue_head(&dsi->irq_wait_queue);\n', '')
irq = '\tinit_waitqueue_head(&dsi->irq_wait_queue);\n' + irq
replace('\tif (disp_helper_get_stage() == DISP_HELPER_STAGE_NORMAL)\n\t\tpm_runtime_get_sync(dev);', '''\tif (disp_helper_get_stage() == DISP_HELPER_STAGE_NORMAL) {
\t\tret = pm_runtime_resume_and_get(dev);
\t\tif (ret < 0)
\t\t\tgoto error;
\t\truntime_held = true;
\t}''')
replace_nested('\t\t\tphy_power_on(dsi->phy);', '''\t\t\tret = phy_power_on(dsi->phy);
\t\t\tif (ret < 0)
\t\t\t\tgoto error;
\t\t\tphy_on = true;''')
for name in ('engine', 'digital'):
    old = f'''\t\t\t\tif (ret < 0)
\t\t\t\t\tDDPPR_ERR("%s Failed to enable {name} clock: %d\\n",
\t\t\t\t\t\t__func__, ret);'''
    new = f'''\t\t\t\tif (ret < 0) {{
\t\t\t\t\tdev_err_probe(dev, ret, "Failed to enable {name} clock\\n");
\t\t\t\t\tgoto error;
\t\t\t\t}}
\t\t\t\t{name}_on = true;'''
    replace_nested(old, new)
replace('\tplatform_set_drvdata(pdev, dsi);', '''\t/* Only access registers after the LK handoff acquired both clocks. */
\tif (engine_on && digital_on) {
\t\twritel(0, dsi->regs + DSI_INTSTA);
\t\twritel(0, dsi->regs + DSI_INTEN);
\t}

''' + irq + '\tplatform_set_drvdata(pdev, dsi);')
replace('''\tif (ret) {
\t\tpm_runtime_disable(dev);
\t\treturn ret;
\t}
\t/* No failing probe path''', '''\tif (ret)
\t\tgoto error;
\t/* No failing probe path''')
replace('error:\n', '''error:
\tif (irq_requested)
\t\tdevm_free_irq(dev, irq, dsi);
\tif (digital_on)
\t\tclk_disable_unprepare(dsi->digital_clk);
\tif (engine_on)
\t\tclk_disable_unprepare(dsi->engine_clk);
\tif (phy_on)
\t\tphy_power_off(dsi->phy);
\tif (runtime_held)
\t\tpm_runtime_put_sync(dev);
\tif (pm_runtime_enabled(dev))
\t\tpm_runtime_disable(dev);
''')
p.write_text(s[:start] + probe + s[end:])
print('已应用补丁: dsi-probe-power')
PY
