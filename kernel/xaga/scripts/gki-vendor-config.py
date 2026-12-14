#!/usr/bin/env python3
"""Extract vendor-only options; never silently merge a vendor core defconfig."""
import argparse
import json
from pathlib import Path
import re


def symbols(root):
    result = set()
    for path in root.rglob('Kconfig*'):
        if path.is_file():
            result.update(re.findall(r'^\s*(?:menu)?config\s+(\w+)',
                                     path.read_text(errors='replace'), re.M))
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    ws = Path(__file__).resolve().parents[3]
    dm = ws / 'kernel/kernel_device_modules-6.12'
    core = symbols(ws / 'kernel-6.12')
    all_vendor = symbols(dm)
    vendor = all_vendor - core
    aliases = {name: 'DEVICE_MODULES_' + name for name in core
               if 'DEVICE_MODULES_' + name in vendor}
    values, ignored, unknown, aliased = {}, [], [], []
    fragments = [dm / 'arch/arm64/configs/mgk_64_k612_defconfig']
    fragments += [dm / 'kernel/configs' / name for name in
                  ['mt6895_overlay.config', 'xaga.config', 'sign.config',
                   'xaga_bringup.config']]
    # Explicit private options take precedence over old core-name aliases.
    # Core "not set" lines deliberately disable the in-tree driver only.
    explicit = set()
    for path in fragments:
        explicit.update(re.findall(r'(?:^|\n)(?:# )?CONFIG_(\w+)(?:=| is not set)',
                                   path.read_text()))
    for path in fragments:
        for line in path.read_text().splitlines():
            match = re.match(r'(?:# )?CONFIG_(\w+)(?:=| is not set)', line)
            if not match:
                continue
            name = match[1]
            if (name in aliases and aliases[name] not in explicit
                    and re.search(r'=[ym]$', line)):
                mapped = aliases[name]
                aliased.append(dict(source=str(path.relative_to(ws)), option=line,
                                    vendor_option=mapped))
                line = line.replace('CONFIG_' + name, 'CONFIG_' + mapped, 1)
                name = mapped
            if name in vendor:
                values[name] = line
            else:
                row = dict(source=str(path.relative_to(ws)), option=line)
                (ignored if name in core else unknown).append(row)
    values['DEVICE_MODULES_ALLOW_BUILTIN'] = '# CONFIG_DEVICE_MODULES_ALLOW_BUILTIN is not set'
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text('\n'.join(values[n] for n in sorted(values)) + '\n')
    args.output.with_suffix('.audit.json').write_text(json.dumps(dict(
        vendor_options=len(values), aliased_core_options=aliased, excluded_core_options=ignored,
        unknown_options=unknown), indent=2) + '\n')
    print(f'Vendor options: {len(values)}; excluded core assignments: {len(ignored)}')


if __name__ == '__main__':
    main()
