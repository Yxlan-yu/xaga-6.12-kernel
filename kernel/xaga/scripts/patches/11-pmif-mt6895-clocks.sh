#!/bin/bash
# SPDX-License-Identifier: GPL-2.0
# MT6895 DT describes VLP clocks; missing clocks and deferred IRQs must not
# silently turn into a successful PMIF probe with no functioning PMIC bus.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
python3 - "$WS" <<'PY'
from pathlib import Path
import sys
p = Path(sys.argv[1]) / 'kernel/kernel_device_modules-6.12/drivers/spmi/spmi-mtk-pmif-core.c'
s = p.read_text()
marker = 'XAGA-PORT: pmif-mt6895-clocks'
if marker in s:
    print('已打过补丁: pmif-mt6895-clocks')
    sys.exit(0)
def replace(old, new):
    global s
    assert s.count(old) == 1, f'PMIF anchor missing or ambiguous: {old[:90]!r}'
    s = s.replace(old, new, 1)
a = s.index('\t} else if(arb->caps == 6) {', s.index('static int mtk_spmi_probe('))
b = s.index('\n\t}\n#else', a)
s = s[:a] + '''\t} else if (arb->caps == 6) {
\t\tstruct clk_bulk_data *clks;

\t\t/* XAGA-PORT: pmif-mt6895-clocks -- use the clocks actually in DT.
\t\t * xaga has three vlp_* clocks, not six mandatory muxes.
\t\t * This also propagates -EPROBE_DEFER and unwinds partial enables.
\t\t */
\t\terr = devm_clk_bulk_get_all_enable(&pdev->dev, &clks);
\t\tif (err) {
\t\t\tdev_err_probe(&pdev->dev, err, "Failed to enable PMIF clocks\\n");
\t\t\tgoto err_put_ctrl;
\t\t}''' + s[b:]
# Managed bulk clocks already unwind both probe errors and unbind.
a = s.index('\telse if(arb->caps == 6) {', s.index('err_domain_remove:', s.index('static int mtk_spmi_probe(')))
b = s.index('\n\t}', a) + len('\n\t}')
s = s[:a] + s[b:]
replace('''\tret = of_property_read_u32_array(pdev->dev.of_node, "irq-event-en",
\t\tirq_event_en, ARRAY_SIZE(irq_event_en));''', '''\tret = of_property_read_u32_array(pdev->dev.of_node, "irq-event-en",
\t\tirq_event_en, ARRAY_SIZE(irq_event_en));
\t/* MT6895's 5.10 DT uses underscores. Keep that binding working. */
\tif (ret && arb->caps == 6)
\t\tret = of_property_read_u32_array(pdev->dev.of_node, "irq_event_en",
\t\t\tirq_event_en, ARRAY_SIZE(irq_event_en));''')
# Validate the required MT6895 interrupts before publishing any IRQ domain.
anchor = '\tctrl->cmd = pmif_arb_cmd;'
replace(anchor, '''\tif (of_device_is_compatible(pdev->dev.of_node, "mediatek,mt6895-spmi")) {
\t\terr = platform_get_irq_byname(pdev, "pmif_irq");
\t\tif (err < 0)
\t\t\tgoto err_put_ctrl;
\t\terr = platform_get_irq_byname(pdev, "rcs_irq");
\t\tif (err < 0)
\t\t\tgoto err_put_ctrl;
\t}

''' + anchor)
# Optional IRQs absent from xaga must not be passed to request_irq().
replace('\tpmif_irq_register(pdev, arb, arb->irq_p);', '\tif (arb->irq_p >= 0)\n\t\tpmif_irq_register(pdev, arb, arb->irq_p);')
p.write_text(s)
print('已应用补丁: pmif-mt6895-clocks')
PY
