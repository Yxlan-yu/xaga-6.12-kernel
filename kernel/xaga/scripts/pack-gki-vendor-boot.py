#!/usr/bin/env python3
"""Repack the single-fragment xaga stock vendor_boot without re-creating init files."""
import argparse
import hashlib
import json
from pathlib import Path
import struct
import subprocess
import sys
import tempfile


def align(value, boundary):
    return (value + boundary - 1) // boundary * boundary


def sha(data):
    return hashlib.sha256(data).hexdigest()


def entries(data):
    off = 0
    while off + 110 <= len(data):
        header = data[off:off + 110]
        if header[:6] not in (b'070701', b'070702'):
            raise ValueError(f'Invalid newc record at {off}')
        fields = [int(header[i:i + 8], 16) for i in range(6, 110, 8)]
        size, name_size = fields[6], fields[11]
        if not name_size or off + 110 + name_size > len(data):
            raise ValueError('Invalid cpio filename bounds')
        name = data[off + 110:off + 110 + name_size - 1]
        start = align(off + 110 + name_size, 4)
        end = align(start + size, 4)
        if end > len(data):
            raise ValueError('Truncated cpio data')
        if name == b'TRAILER!!!':
            if data[end:].strip(b'\0'):
                raise ValueError('Multiple cpio archives are not supported by this packer')
            return
        yield name, fields, data[start:start + size], data[off:end]
        off = end
    raise ValueError('No cpio trailer')


def record(name, data, inode, mode=0o100644):
    name = name.encode() + b'\0'
    fields = [inode, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(name), 0]
    result = b'070701' + ''.join(f'{v:08x}' for v in fields).encode() + name
    result += bytes(align(len(result), 4) - len(result))
    result += data + bytes(align(len(data), 4) - len(data))
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--stock', type=Path, required=True)
    p.add_argument('--modules', type=Path, required=True)
    p.add_argument('--symvers', type=Path, required=True)
    p.add_argument('--dtb', type=Path, required=True)
    p.add_argument('--output', type=Path, required=True)
    p.add_argument('--ramdisk-compression', choices=('lz4', 'gzip'), default='lz4',
                   help='ramdisk codec; gzip requires CONFIG_RD_GZIP=y in the target kernel')
    p.add_argument('--append-cmdline', default='', help='extra vendor kernel command-line options')
    p.add_argument('--skyward-static-font', type=Path,
                   help='replace Skyward MiSans variable font with a validated static instance')
    p.add_argument('--allow-deferred-modules', action='store_true',
                   help='store additional modules without loading them during first-stage init')
    p.add_argument('--allow-distinct-recovery-list', action='store_true',
                   help='validate normal and recovery module subsets independently')
    a = p.parse_args()
    ws = Path(__file__).resolve().parents[3]
    if a.output.resolve() == a.stock.resolve():
        p.error('Output must not overwrite the stock input')
    modules = sorted(a.modules.glob('*.ko'))
    config = a.symvers.parent / '.config'
    if (a.ramdisk_compression == 'gzip'
            and (not config.is_file() or 'CONFIG_RD_GZIP=y' not in config.read_text().splitlines())):
        p.error('gzip ramdisk requires verified CONFIG_RD_GZIP=y in the target kernel')
    if (config.is_file()
            and 'CONFIG_DEVICE_MODULES_MEDIATEK_WATCHDOG=m' in config.read_text().splitlines()
            and not (a.modules / 'mtk_wdt.ko').is_file()):
        p.error('Configured MTK watchdog module is missing; refusing an unsafe boot set')
    load = (a.modules / 'modules.load').read_bytes()
    recovery_load = (a.modules / 'modules.load.recovery').read_bytes()
    if not modules or (load != recovery_load and not a.allow_distinct_recovery_list):
        p.error('Missing modules or different normal/recovery manifests without explicit option')
    module_names = {f.name for f in modules}
    lists = {}
    for label, raw in [('normal', load), ('recovery', recovery_load)]:
        names = [x.decode() for x in raw.splitlines() if x]
        if not names or len(set(names)) != len(names) or not set(names) <= module_names:
            p.error(f'{label}: duplicate, missing or invalid module filenames')
        if not a.allow_deferred_modules and set(names) != module_names:
            p.error(f'{label}: partial load set requires --allow-deferred-modules')
        if 'mtk_wdt.ko' in module_names and names[0] != 'mtk_wdt.ko':
            p.error(f'{label}: boot watchdog must be the first module loaded')
        for driver, alternatives in [
                ('camera-dpe', {'camera_dpe_isp60.ko', 'camera_dpe_isp70.ko'}),
                ('ccu', {'ccu_isp4.ko', 'ccu_isp6s.ko'})]:
            conflict = sorted(set(names) & alternatives)
            if len(conflict) > 1:
                p.error(f'{label}: duplicate platform driver {driver}: {conflict}')
        # These notifier dependencies are not represented by ELF imports.
        if 'mtk_chg_type_det.ko' in names:
            chain = ['tcpc_mt6375.ko', 'mt6375-charger.ko', 'mtk_pd_adapter.ko']
            for provider in chain:
                if provider not in names or names.index(provider) > names.index('mtk_chg_type_det.ko'):
                    p.error(f'{label}: {provider} must load before charge detection')
            if ('tcpci_late_sync.ko' not in names or
                    names.index('tcpci_late_sync.ko') < names.index('mtk_chg_type_det.ko')):
                p.error(f'{label}: TCPC initialization must follow charge notifier registration')
        if 'pd_cp_manager.ko' in names:
            for provider in ['sc8551.ko', 'mt6375-charger.ko', 'mtk_charger_framework.ko',
                             'mtk_pd_adapter.ko']:
                if provider not in names or names.index(provider) > names.index('pd_cp_manager.ko'):
                    p.error(f'{label}: {provider} must load before the PD charge-pump manager')
            if ('tcpci_late_sync.ko' not in names or
                    names.index('pd_cp_manager.ko') > names.index('tcpci_late_sync.ko')):
                p.error(f'{label}: PD charge-pump manager must load before TCPC initialization')
        if 'mtk-dvfsrc.ko' in names and 'mtk-dvfsrc-start.ko' not in names:
            p.error(f'{label}: DVFSRC requires its free-run startup module')
        if label == 'normal' and 'mediatek-cpufreq-hw.ko' in names:
            for driver in ['mtk_cm_ipi.ko', 'mtk_cm_mgr.ko', 'mtk_cm_mgr_mt6895.ko']:
                if driver not in names:
                    p.error(f'{label}: CPU/DDR load tracking requires {driver}')
        if label == 'normal' and 'mtk-cam-isp.ko' in names:
            camera_closure = (ws / 'kernel/xaga/scripts/camera-runtime/modules.load.camera-test').read_text().splitlines()
            aliases = subprocess.check_output(
                ['/usr/sbin/modinfo', '-F', 'alias', str(a.modules / 'mtk_aie.ko')], text=True)
            if 'mediatek,aie-hw3.0' not in aliases:
                p.error(f'{label}: MT6895 camera requires the ISP71 AIE backend')
            missing = sorted(set(camera_closure) - set(names))
            if missing:
                p.error(f'{label}: incomplete camera module closure: {missing}')
        if 'mtk-pmic-keys-vendor.ko' in names and 'mtk-kpd.ko' not in names:
            p.error(f'{label}: xaga volume-down requires the keypad module')
        lists[label] = names
    load_names = lists['normal']
    subprocess.run([sys.executable, str(ws / 'kernel/xaga/scripts/audit-modules.py'),
                    str(a.modules), str(a.symvers)], check=True)
    if a.allow_deferred_modules:
        # Providers present on disk cannot satisfy imports until loaded.
        # Validate each subset and its actual order against the ELF graph.
        import importlib.util
        spec = importlib.util.spec_from_file_location('xaga_audit',
            ws / 'kernel/xaga/scripts/audit-modules.py')
        audit = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(audit)
        for label, names in lists.items():
            result = audit.validate([a.modules / n for n in names], a.symvers, '/usr/sbin/modprobe')
            if result['errors']:
                p.error(f'{label}: module subset audit failed: {result["errors"][:5]}')
            loaded = set()
            for filename in names:
                name = filename.removesuffix('.ko')
                missing = set(result['dependencies'][name]) - loaded
                if missing:
                    p.error(f'{label}: {filename} loads before {sorted(missing)}')
                loaded.add(name)
    stock = a.stock.read_bytes()
    if stock[:8] != b'VNDRBOOT' or struct.unpack_from('<I', stock, 8)[0] != 4:
        p.error('Expected a vendor_boot v4 image')
    page = struct.unpack_from('<I', stock, 12)[0]
    header_size, dt_size = struct.unpack_from('<II', stock, 2096)
    rd_size = struct.unpack_from('<I', stock, 24)[0]
    table_size, count, entry_size, config_size = struct.unpack_from('<4I', stock, 2112)
    if page != 4096 or header_size != 2128 or count != 1 or entry_size != 108 or table_size != 108:
        p.error('Expected the stock xaga single-fragment layout')
    dt_off = page + align(rd_size, page)
    table_off = dt_off + align(dt_size, page)
    config_off = table_off + align(table_size, page)
    old_table = stock[table_off:table_off + table_size]
    fragment_size, fragment_off, fragment_type = struct.unpack_from('<III', old_table)
    if fragment_off or fragment_size > rd_size or fragment_type != 1:
        p.error('Unexpected stock platform ramdisk fragment')
    # This stock image's sole VRT entry understates the complete LZ4 stream by
    # 2005 bytes. The header ramdisk size covers the valid stream; require a
    # successful full decompression and cpio parse before using that skeleton.
    old_stream = stock[page:page + rd_size]
    old_codec = 'gzip' if old_stream.startswith(b'\x1f\x8b') else 'lz4'
    old_cpio = subprocess.check_output([old_codec, '-d', '-c'], input=old_stream)
    kept, removed, inode, replacements = [], 0, 0, []
    for name, fields, _, raw in entries(old_cpio):
        inode = max(inode, fields[0])
        canonical = name.removeprefix(b'./')
        if canonical == b'lib/modules' or canonical.startswith(b'lib/modules/'):
            removed += 1
        else:
            if canonical == b'skyward/MiSansVF.ttf' and a.skyward_static_font:
                if fields[1] & 0o170000 != 0o100000 or fields[4] != 1:
                    p.error('Expected an independent regular Skyward font file')
                payload = a.skyward_static_font.read_bytes()
                if payload[:4] != b'\0\1\0\0':
                    p.error('Expected a static TrueType font')
                start = align(110 + fields[11], 4)
                header = bytearray(raw[:start])
                header[54:62] = f'{len(payload):08x}'.encode()
                if raw[:6] == b'070702':
                    header[102:110] = f'{sum(payload) & 0xffffffff:08x}'.encode()
                replacements.append(dict(path=canonical.decode(), original_bytes=fields[6],
                                         replacement_bytes=len(payload),
                                         original_sha256=sha(raw[start:start + fields[6]]),
                                         replacement_sha256=sha(payload)))
                raw = bytes(header) + payload + bytes(align(len(payload), 4) - len(payload))
            kept.append(raw)
    if a.skyward_static_font and len(replacements) != 1:
        p.error('Expected exactly one Skyward font to replace')
    inode += 1
    new_cpio = b''.join(kept) + record('lib/modules', b'', inode, 0o40755)
    for f in sorted(a.modules.iterdir()):
        if not f.is_file() or f.is_symlink():
            raise ValueError(f'Unexpected staged module entry {f}')
        inode += 1
        new_cpio += record('lib/modules/' + f.name, f.read_bytes(), inode)
    new_cpio += record('TRAILER!!!', b'', inode + 1, 0)
    new_cpio += bytes(align(len(new_cpio), 512) - len(new_cpio))
    preserved = [raw for name, _, _, raw in entries(new_cpio)
                 if not (name == b'lib/modules' or name.startswith(b'lib/modules/'))]
    if preserved != kept:
        raise ValueError('Non-module cpio records changed')
    if a.ramdisk_compression == 'gzip':
        compressed = subprocess.check_output(['gzip', '-n', '-9', '-c'], input=new_cpio)
        decompressed = subprocess.check_output(['gzip', '-d', '-c'], input=compressed)
    else:
        compressed = subprocess.check_output(['lz4', '-l', '-12', '-c'], input=new_cpio)
        decompressed = subprocess.check_output(['lz4', '-d', '-c'], input=compressed)
    if decompressed != new_cpio:
        raise ValueError('Ramdisk compression roundtrip failed')
    with tempfile.TemporaryDirectory(prefix='xaga-dtb-') as work:
        table = Path(work) / 'dtb.table'
        subprocess.run([sys.executable, str(ws / 'kernel/xaga/scripts/mkdtimg.py'),
                        'create', '-o', str(table), '--page_size', '2048', str(a.dtb)], check=True)
        dt = table.read_bytes()
    header = bytearray(stock[:page])
    original_cmdline = stock[28:2076].split(b'\0', 1)[0].decode()
    cmdline = (original_cmdline + ' ' + a.append_cmdline).strip()
    if len(cmdline.encode()) >= 2048:
        p.error('Vendor command line exceeds header capacity')
    header[28:2076] = cmdline.encode() + bytes(2048 - len(cmdline.encode()))
    struct.pack_into('<I', header, 24, len(compressed))
    struct.pack_into('<I', header, 2100, len(dt))
    vendor_table = bytearray(old_table)
    struct.pack_into('<II', vendor_table, 0, len(compressed), 0)
    bootconfig = stock[config_off:config_off + config_size]
    image = bytes(header)
    for section in [compressed, dt, bytes(vendor_table), bootconfig]:
        image += section + bytes(align(len(section), page) - len(section))
    if len(image) > 67108864:
        raise ValueError(f'vendor_boot exceeds 64 MiB: {len(image)}')
    # Preserve the original partition size and remove any stale AVB footer.
    image += bytes(67108864 - len(image))
    a.output.parent.mkdir(parents=True, exist_ok=True)
    tmp = a.output.with_suffix('.img.tmp')
    tmp.write_bytes(image)
    if tmp.read_bytes() != image:
        raise ValueError('Image readback mismatch')
    tmp.replace(a.output)
    report = dict(stock_sha256=sha(stock), output_sha256=sha(image),
                  image_bytes=len(image), modules=len(modules),
                  ramdisk_compression=a.ramdisk_compression,
                  early_load_modules=len(load_names), deferred_modules=len(modules)-len(load_names),
                  preserved_nonmodule_records=len(kept), removed_old_module_records=removed,
                  nonmodule_cpio_records_unchanged=not replacements,
                  nonmodule_cpio_records_preserved_except_replacements=True,
                  explicit_ramdisk_replacements=replacements,
                  normal_recovery_manifests_match=load == recovery_load,
                  recovery_load_modules=len(lists['recovery']),
                  vendor_ramdisk_bytes=len(compressed), dtb_sha256=sha(a.dtb.read_bytes()),
                  stock_fragment_type=fragment_type, vendor_cmdline=cmdline,
                  stock_header_ramdisk_bytes=rd_size, stock_vrt_ramdisk_bytes=fragment_size,
                  stock_vrt_size_mismatch_corrected=fragment_size != rd_size,
                  avb_resigned=False, boot_test_performed=False)
    a.output.with_suffix('.manifest.json').write_text(json.dumps(report, indent=2) + '\n')
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
