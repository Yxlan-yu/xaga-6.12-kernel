#!/usr/bin/env python3
"""Package a tested xaga boot set with a matching EROFS vendor_dlkm mirror."""
import argparse
import gzip
import hashlib
import importlib.util
import json
from pathlib import Path
import shutil
import struct
import subprocess
import tempfile
from elftools.elf.elffile import ELFFile


def digest(data):
    return hashlib.sha256(data).hexdigest()


def module(name):
    spec = importlib.util.spec_from_file_location(name, Path(__file__).with_name(name + '.py'))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument('--tested-images', type=Path, required=True)
    p.add_argument('--modules', type=Path, required=True)
    p.add_argument('--symvers', type=Path, required=True)
    p.add_argument('--stock-dlkm-root', type=Path, required=True)
    p.add_argument('--current-dlkm-size', type=int, required=True)
    p.add_argument('--output', type=Path, required=True)
    a = p.parse_args()
    if a.output.exists():
        p.error('output directory must not already exist')
    boot = (a.tested_images / 'boot.img').read_bytes()
    dtbo = (a.tested_images / 'dtbo.img').read_bytes()
    vendor_boot = (a.tested_images / 'vendor_boot.img').read_bytes()
    if boot[:8] != b'ANDROID!' or vendor_boot[:8] != b'VNDRBOOT':
        p.error('invalid tested Android boot images')
    if struct.unpack_from('>I', dtbo)[0] != 0xd7b7ab1e:
        p.error('dtbo must be an Android DT table, not a raw FDT')
    packer = module('pack-gki-vendor-boot')
    page = struct.unpack_from('<I', vendor_boot, 12)[0]
    size = struct.unpack_from('<I', vendor_boot, 24)[0]
    ramdisk = vendor_boot[page:page + size]
    cpio = gzip.decompress(ramdisk) if ramdisk.startswith(b'\x1f\x8b') else subprocess.check_output(
        ['lz4', '-d', '-c'], input=ramdisk)
    image_files = {n.decode().removeprefix('./'): d for n, _, d, _ in packer.entries(cpio)}
    paths = sorted(a.modules.glob('*.ko'))
    expected = {n.removeprefix('lib/modules/') for n in image_files
                if n.startswith('lib/modules/') and n.endswith('.ko')}
    if expected != {f.name for f in paths}:
        p.error('module pool must exactly match the tested vendor_boot module inventory')
    for f in paths:
        if f.read_bytes() != image_files['lib/modules/' + f.name]:
            p.error(f'{f.name}: differs from the tested vendor_boot')
    load = image_files['lib/modules/modules.load']
    recovery_load = image_files['lib/modules/modules.load.recovery']
    audit = module('audit-modules').validate(paths, a.symvers, '/usr/sbin/modprobe')
    if audit['errors']:
        p.error(f'module ABI audit failed: {audit["errors"][:5]}')
    loaded = set()
    for filename in load.decode().splitlines():
        name = filename.removesuffix('.ko')
        missing = set(audit['dependencies'][name]) - loaded
        if missing:
            p.error(f'normal load order: {filename} precedes {sorted(missing)}')
        loaded.add(name)
    a.output.mkdir(parents=True)
    with tempfile.TemporaryDirectory(prefix='xaga-vendor-dlkm-') as work:
        work = Path(work)
        root = work / 'root'
        dest = root / 'lib/modules'
        dest.mkdir(parents=True)
        (root / 'etc').mkdir()
        for name in ['build.prop', 'NOTICE.xml.gz', 'NOTICE_GPL.xml.gz']:
            source = a.stock_dlkm_root / 'etc' / name
            if source.is_file():
                shutil.copyfile(source, root / 'etc' / name)
        for f in paths:
            shutil.copyfile(f, dest / f.name)
        (dest / 'modules.load').write_bytes(load)
        (dest / 'modules.load.recovery').write_bytes(recovery_load)
        (dest / 'modules.dep').write_text(''.join(
            name + '.ko:' + ''.join(' ' + d + '.ko' for d in deps) + '\n'
            for name, deps in sorted(audit['dependencies'].items())))
        aliases, softdeps = [], []
        for f in paths:
            with f.open('rb') as stream:
                info = ELFFile(stream).get_section_by_name('.modinfo').data()
            for entry in info.split(b'\0'):
                if entry.startswith(b'alias='):
                    aliases.append('alias ' + entry[6:].decode() + ' ' + f.stem)
                elif entry.startswith(b'softdep='):
                    softdeps.append('softdep ' + f.stem + ' ' + entry[8:].decode())
        (dest / 'modules.alias').write_text('\n'.join(aliases) + '\n')
        (dest / 'modules.softdep').write_text('\n'.join(softdeps) + ('\n' if softdeps else ''))
        # Names used by the existing stock init.insmod.mt6895.cfg.
        compat = {'gpueb.ko': 'mtk_gpueb.ko', 'mali_kbase_mt6895.ko': 'mali_kbase.ko'}
        for alias, target in compat.items():
            if (dest / target).is_file() and not (dest / alias).exists():
                (dest / alias).symlink_to(target)
        for entry in root.rglob('*'):
            if not entry.is_symlink():
                entry.chmod(0o755 if entry.is_dir() else 0o644)
        root.chmod(0o755)
        contexts = work / 'file_contexts'
        contexts.write_text('/vendor_dlkm(/.*)? u:object_r:vendor_file:s0\n'
                            '/vendor_dlkm/etc(/.*)? u:object_r:vendor_configs_file:s0\n')
        image = a.output / 'vendor_dlkm.img'
        subprocess.run(['mkfs.erofs', '-zlz4hc,level=12', '-b4096', '-T1230768000',
                        '--all-root', '--mount-point=/vendor_dlkm',
                        '--file-contexts=' + str(contexts), str(image), str(root)], check=True)
        extracted = work / 'verified'
        subprocess.run(['fsck.erofs', '--extract=' + str(extracted), '--no-preserve-owner',
                        str(image)], check=True)
        for f in paths:
            if (extracted / 'lib/modules' / f.name).read_bytes() != f.read_bytes():
                raise ValueError('EROFS extraction mismatch: ' + f.name)
        for name in ['modules.load', 'modules.dep', 'modules.alias', 'modules.softdep']:
            if (extracted / 'lib/modules' / name).read_bytes() != (dest / name).read_bytes():
                raise ValueError('EROFS metadata mismatch: ' + name)
        for alias, target in compat.items():
            if (dest / alias).is_symlink() and (extracted / 'lib/modules' / alias).readlink() != Path(target):
                raise ValueError('EROFS alias mismatch: ' + alias)
    for name in ['boot.img', 'dtbo.img', 'vendor_boot.img']:
        shutil.copyfile(a.tested_images / name, a.output / name)
    sizes = {f.name: f.stat().st_size for f in a.output.glob('*.img')}
    required = (sizes['vendor_dlkm.img'] + 1048575) // 1048576 * 1048576
    report = dict(layout='tested vendor_boot plus full matching vendor_dlkm runtime mirror',
                  modules=len(paths), normal_autoload=len(loaded),
                  optional_not_autoloaded=len(paths) - len(loaded),
                  current_vendor_dlkm_partition_bytes=a.current_dlkm_size,
                  required_vendor_dlkm_partition_bytes=required,
                  vendor_dlkm_resize_required=required > a.current_dlkm_size,
                  image_sizes=sizes, abi_errors=0, extracted_modules_verified=True,
                  boot_dtbo_vendor_boot_unchanged=True, four_image_flash_test_performed=False,
                  ksu_camera_module_required=False)
    (a.output / 'manifest.json').write_text(json.dumps(report, indent=2) + '\n')
    (a.output / 'module-sha256.json').write_text(json.dumps(
        {f.name: digest(f.read_bytes()) for f in paths}, indent=2) + '\n')
    (a.output / 'modules.load').write_bytes(load)
    (a.output / 'SHA256SUMS').write_text(''.join(
        digest(f.read_bytes()) + '  ' + f.name + '\n' for f in sorted(a.output.glob('*.img'))))
    print(json.dumps(report, indent=2))


if __name__ == '__main__':
    main()
