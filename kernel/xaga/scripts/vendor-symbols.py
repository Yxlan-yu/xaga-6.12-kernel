#!/usr/bin/env python3
"""Merge aggregate/child vendor export files without importing self exports."""
from pathlib import Path
import sys
import os

dm, out = map(Path, sys.argv[1:3])
rel, unused_mmp = sys.argv[3:5]
current = str((dm / rel).resolve()) + '/'
paths = (list(dm.parent.rglob('Module.symvers'))
         + list((dm.parents[1] / 'vendor').rglob('Module.symvers'))
         + list(out.rglob('Module.symvers')))
paths = [p for p in paths if p != out / 'Module.symvers']
config_text = (out / '.config').read_text()
excluded_variants = []
if 'CONFIG_MTK_COMBO_CHIP_CONSYS_6895=y\n' in config_text:
    excluded_variants += ['/connectivity/common/wmt_drv',
                          '/connectivity/wlan/adaptor/build/connac1x/',
                          '/connectivity/wlan/adaptor/build/connac3x/']
if 'CONFIG_MTK_TINYSYS_SSPM_V3=y\n' in config_text:
    excluded_variants += ['/sspm/v1/', '/sspm/v2/']
# MT6895 external ISP71 consumers must not resolve exports to the alternative
# legacy/ISP8 command-queue modules present in aggregate build metadata.
if os.environ.get('MTK_PLATFORM') == 'mt6895' and '/mtkcam/imgsys/' in current:
    excluded_variants += ['/mtkcam/imgsys/imgsys/cmdq/legacy/',
                          '/mtkcam/imgsys/imgsys/cmdq/isp8/',
                          '/mtkcam/imgsys/imgsys/cmdq/isp8s/',
                          '/mtkcam/mtk-hcp/legacy/',
                          '/mtkcam/mtk-hcp/isp7sp/',
                          '/mtkcam/mtk-hcp/isp7s/',
                          '/mtkcam/mtk-hcp/isp8/',
                          '/mtkcam/mtk-hcp/isp8s/']
exports = {}
ambiguous = set()
for path in sorted(set(paths), key=lambda p: p.stat().st_mtime_ns, reverse=True):
    for line in path.read_text().splitlines():
        fields = line.split()
        if len(fields) < 4:
            continue
        crc, name, provider = fields[:3]
        provider = provider.removesuffix('.ko')
        if provider == 'vmlinux':
            continue
        if provider.startswith('/'):
            provider = str(Path(provider).resolve())
        if (provider.startswith(current) or any(v in provider for v in excluded_variants) or '/scp/cm4/' in provider or
                '/mcupm/v1/' in provider or
                '/gpu_bm/mtk_gpu_qos_bringup' in provider or
                '/mdp/mdp_drv_dummy' in provider or
                '/mmp/' + unused_mmp + '/' in provider):
            continue
        if name in ambiguous:
            continue
        previous = exports.get(name)
        if previous:
            if previous[0] != provider:
                # The device and external camera trees contain alternative
                # implementations of the same API. A device-tree consumer
                # must link to its device-tree provider, not both copies.
                # Same-tree platform conflicts remain errors/omissions.
                old_dm = previous[0].startswith(str(dm.resolve()) + '/')
                new_dm = provider.startswith(str(dm.resolve()) + '/')
                if old_dm != new_dm:
                    prefer_dm = current.startswith(str(dm.resolve()) + '/')
                    if new_dm == prefer_dm:
                        exports[name] = (provider, line)
                    continue
                # Unrelated mutually exclusive modules may coexist in the build tree.
                # Omit their exports; a real consumer must supply a scoped provider.
                ambiguous.add(name)
                del exports[name]
            continue  # newest file wins for a rebuilt provider
        exports[name] = (provider, line)
for name in sorted(exports):
    print(exports[name][1])

if ambiguous:
    print(f"Omitted {len(ambiguous)} ambiguous exports from mutually exclusive providers", file=sys.stderr)
