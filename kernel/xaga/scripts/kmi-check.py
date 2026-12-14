#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-2.0
"""
kmi-check.py - 厂商模块 vs GKI KMI 符号缺口检查（纯静态分析，不编译内核）

对每个厂商 .ko:
  1. 用 llvm-nm 列出未定义符号 (U)
  2. 减掉同一批 .ko 之间互相导出的符号（__ksymtab_<name>）
     -> 得到「必须由内核提供的外部符号」
  3. 与 Module.symvers 求差 -> 「内核未导出」
  4. 与 KMI 符号清单（abi_gki_aarch64_mtk 等）求差 -> 「不在 KMI 清单」，再二分：
       (a) 内核已导出 -> 可以（且应当）追加进 KMI 符号清单
       (b) 内核未导出 -> **禁止**写进 KMI 清单，必须由其它厂商模块/内核源码提供
            （用 --vendor-src 可定位是哪个厂商源文件 EXPORT_SYMBOL 了它）
并输出可直接追加到 KMI 清单的条目（ACK 格式：`[abi_symbol_list]` + 两空格缩进、字典序）。

用法:
  scripts/kmi-check.py \
      --symvers out/Module.symvers \
      --ko-dir kernel/kernel_device_modules-6.12 \
      --kmi-list kernel/gki/aarch64/symbols/mtk \
      --kmi-list kernel/gki/aarch64/symbols/base \
      [--append-out out/kmi-append.txt] \
      [--json-out out/kmi-report.json] \
      [--vendor-src kernel/kernel_device_modules-6.12] \
      [--nm /path/to/llvm-nm] \
      [--no-fail]       # 有缺口时返回码 1（默认），--no-fail 强制返回 0

约束: 只读 .ko/.symvers/清单，不修改任何输入文件。
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from dataclasses import dataclass, field

# 默认 llvm-nm 搜索路径（XAGA-PORT: 宿主工具链优先，不再写死 prebuilt clang）
DEFAULT_NM_CANDIDATES = [
    os.environ.get("NM", ""),
    "/usr/bin/llvm-nm",
    "llvm-nm",
]


# --------------------------------------------------------------------------
# 基础工具
# --------------------------------------------------------------------------
def find_nm(explicit: str | None) -> str:
    for cand in ([explicit] if explicit else []) + DEFAULT_NM_CANDIDATES:
        if not cand:
            continue
        p = cand if os.path.isabs(cand) else shutil.which(cand)
        if p and os.path.exists(p):
            return p
    sys.exit("ERROR: 找不到 llvm-nm，请用 --nm 指定")


def nm_run(nm: str, ko: str, undefined_only: bool) -> list[tuple[str, str]]:
    """返回 [(symbol, type)]，posix 格式: 'symbol type value size'"""
    cmd = [nm, "--format=posix"]
    if undefined_only:
        cmd.append("-u")
    cmd.append(ko)
    out = subprocess.run(cmd, capture_output=True, text=True)
    if out.returncode != 0:
        raise RuntimeError(f"llvm-nm 失败 ({ko}): {out.stderr.strip()}")
    syms: list[tuple[str, str]] = []
    for line in out.stdout.splitlines():
        parts = line.split()
        if len(parts) < 2:
            continue
        syms.append((parts[0], parts[1]))
    return syms


# --------------------------------------------------------------------------
# 解析输入
# --------------------------------------------------------------------------
def parse_symvers(path: str) -> dict[str, str]:
    """Module.symvers -> {symbol: export_type}"""
    exports: dict[str, str] = {}
    with open(path, encoding="utf-8", errors="replace") as fh:
        for line in fh:
            fields = line.rstrip("\n").split("\t")
            if len(fields) < 4:
                fields = line.split()
            if len(fields) < 2:
                continue
            sym = fields[1].strip()
            etype = fields[3].strip() if len(fields) > 3 else "?"
            if sym:
                exports[sym] = etype
    return exports


_SYM_RE = re.compile(r"^[A-Za-z_][A-Za-z0-9_]*$")
_MTK_PLATFORM_RE = re.compile(r"^mt[0-9]{4}")


def parse_kmi(path: str) -> set[str]:
    """KMI 符号清单（ACK 格式：可含 [abi_symbol_list] 头、# 注释、任意缩进）"""
    syms: set[str] = set()
    with open(path, encoding="utf-8", errors="replace") as fh:
        for raw in fh:
            line = raw.strip()
            if not line or line.startswith("#") or line.startswith("["):
                continue
            # 允许 "symbol" 或 "symbol<TAB>..." 形式
            sym = line.split()[0]
            if _SYM_RE.match(sym):
                syms.add(sym)
    return syms


def ko_modinfo(ko: str) -> dict[str, str]:
    """从 .ko 里读关键 modinfo（vermagic / name / license / depends）。

    只依赖 posix strings，避免额外依赖 readelf。
    """
    info: dict[str, str] = {}
    try:
        raw = subprocess.run(["strings", "-a", ko], capture_output=True, text=True).stdout
    except FileNotFoundError:
        return info
    for line in raw.splitlines():
        for key in ("vermagic=", "name=", "license=", "depends=", "intree=", "srcversion="):
            if line.startswith(key) and key[:-1] not in info:
                info[key[:-1]] = line[len(key):]
    return info


# --------------------------------------------------------------------------
# 数据结构
# --------------------------------------------------------------------------
@dataclass
class KoInfo:
    path: str
    rel: str
    name: str
    modinfo: dict[str, str] = field(default_factory=dict)
    undefined: set[str] = field(default_factory=set)
    exported: set[str] = field(default_factory=set)
    external: set[str] = field(default_factory=set)   # 需要内核提供
    missing_kernel: set[str] = field(default_factory=set)
    not_in_kmi: set[str] = field(default_factory=set)


def collect_kos(nm: str, ko_dirs: list[str]) -> list[KoInfo]:
    kos: list[KoInfo] = []
    for d in ko_dirs:
        if not os.path.isdir(d):
            sys.exit(f"ERROR: --ko-dir 不是目录: {d}")
        for root, _dirs, files in os.walk(d):
            for fn in sorted(files):
                if not fn.endswith(".ko"):
                    continue
                full = os.path.join(root, fn)
                rel = os.path.relpath(full, d)
                info = KoInfo(path=full, rel=rel, name=fn[:-3], modinfo=ko_modinfo(full))
                und = {s for s, t in nm_run(nm, full, True) if t in ("U", "u", "w", "v")}
                allsym = nm_run(nm, full, False)
                exp = {s[len("__ksymtab_"):] for s, t in allsym if s.startswith("__ksymtab_")}
                info.undefined = {s for s in und if _SYM_RE.match(s)}
                info.exported = exp
                kos.append(info)
    return kos


# --------------------------------------------------------------------------
# 「内核未导出」符号的出处定位（仅扫描厂商源码，只读）
# --------------------------------------------------------------------------
_EXPORT_RE = re.compile(r"EXPORT_SYMBOL(?:_GPL)?\s*\(\s*([A-Za-z_][A-Za-z0-9_]*)\s*\)")


def find_providers(symbols: set[str], srcdirs: list[str]) -> dict[str, list[str]]:
    """在厂商源码树里定位 EXPORT_SYMBOL(<sym>) 的出处 -> {sym: ["file:line", ...]}"""
    hints: dict[str, list[str]] = {}
    if not srcdirs or not symbols:
        return hints
    want = set(symbols)
    for d in srcdirs:
        if not os.path.isdir(d):
            continue
        for root, _dirs, files in os.walk(d):
            for fn in files:
                if not fn.endswith(".c"):
                    continue
                path = os.path.join(root, fn)
                try:
                    with open(path, encoding="utf-8", errors="replace") as fh:
                        for lineno, line in enumerate(fh, 1):
                            if "EXPORT_SYMBOL" not in line:
                                continue
                            m = _EXPORT_RE.search(line)
                            if m and m.group(1) in want:
                                hints.setdefault(m.group(1), []).append(f"{path}:{lineno}")
                except OSError:
                    continue
    return hints


# --------------------------------------------------------------------------
# 主流程
# --------------------------------------------------------------------------
def main() -> int:
    ap = argparse.ArgumentParser(
        description="厂商 .ko 未定义符号 vs Module.symvers / GKI KMI 清单 缺口检查",
        formatter_class=argparse.RawDescriptionHelpFormatter,
    )
    ap.add_argument("--symvers", required=True, help="内核构建产物的 Module.symvers")
    ap.add_argument("--ko-dir", action="append", required=True,
                    help="厂商 .ko 所在目录（可多次指定，递归查找 *.ko）")
    ap.add_argument("--kmi-list", action="append", default=[],
                    help="KMI 符号清单（可多次指定；多个清单取并集）")
    ap.add_argument("--append-out", help="把建议追加条目写到该文件（例: out/kmi-append.txt）")
    ap.add_argument("--json-out", help="把完整结果写成 JSON")
    ap.add_argument("--nm", help="llvm-nm 路径")
    ap.add_argument("--no-fail", action="store_true",
                    help="即使存在缺口也返回 0（默认存在缺口返回 1）")
    ap.add_argument("--check-platform-symbols", action="store_true",
                    help="额外统计 KMI 清单里是否含 mtXXXX 平台专有符号")
    ap.add_argument("--vendor-src", action="append", default=[],
                    help="厂商源码目录（可多次指定）：定位「内核未导出」的符号由哪个源文件 EXPORT_SYMBOL 导出")
    args = ap.parse_args()

    nm = find_nm(args.nm)
    exports = parse_symvers(args.symvers)
    kmi: set[str] = set()
    kmi_per_list: dict[str, int] = {}
    for lst in args.kmi_list:
        s = parse_kmi(lst)
        kmi_per_list[lst] = len(s)
        kmi |= s

    kos = collect_kos(nm, args.ko_dir)
    if not kos:
        sys.exit(f"ERROR: 在 {args.ko_dir} 下没有找到 .ko")

    # 同一批模块之间互相导出的符号（模块 A 用模块 B 的符号，不算内核缺口）
    all_mod_exported: set[str] = set()
    for k in kos:
        all_mod_exported |= k.exported

    for k in kos:
        k.external = k.undefined - all_mod_exported
        k.missing_kernel = k.external - set(exports)
        k.not_in_kmi = k.external - kmi

    ext_all: set[str] = set().union(*(k.external for k in kos)) if kos else set()
    missing_kernel_all = set().union(*(k.missing_kernel for k in kos)) if kos else set()
    not_in_kmi_all = set().union(*(k.not_in_kmi for k in kos)) if kos else set()

    # 「不在 KMI 清单」再二分：
    #   kmi_append   : 内核已导出，只是没登进清单 -> 可以追加
    #   vendor_owned : 内核根本没导出 -> 必须由厂商模块/内核源码提供，禁止写进 KMI 清单
    kmi_append = not_in_kmi_all & set(exports)
    vendor_owned = not_in_kmi_all - set(exports)
    provider_hint = find_providers(vendor_owned, args.vendor_src) if vendor_owned else {}

    # ------------------------------------------------------------------
    # 报告
    # ------------------------------------------------------------------
    print("=" * 78)
    print("KMI 符号缺口检查（静态分析，未编译内核）")
    print("=" * 78)
    print(f"llvm-nm        : {nm}")
    print(f"Module.symvers : {args.symvers}  ({len(exports)} 个导出符号)")
    for lst in args.kmi_list:
        print(f"KMI 清单       : {lst}  ({kmi_per_list[lst]} 个符号)")
    print(f"KMI 清单并集   : {len(kmi)} 个符号")
    print(f".ko 目录       : {', '.join(args.ko_dir)}  ({len(kos)} 个 .ko)")
    print(f"模块之间互相导出: {len(all_mod_exported)} 个符号（不计入内核缺口）")

    print()
    print("-" * 78)
    print("一、逐模块统计")
    print("-" * 78)
    hdr = (f"{'模块':<26}{'未定义':>8}{'外部':>8}{'内核未导出':>12}{'不在KMI':>10}"
           f"   {'vermagic':<24}")
    print(hdr)
    print("-" * 78)
    for k in sorted(kos, key=lambda x: x.rel):
        print(f"{k.name:<26}{len(k.undefined):>8}{len(k.external):>8}"
              f"{len(k.missing_kernel):>12}{len(k.not_in_kmi):>10}"
              f"   {k.modinfo.get('vermagic', '?'):<24}")
    print("-" * 78)
    print(f"{'合计(去重)':<24}{len(set().union(*(k.undefined for k in kos))):>8}"
          f"{len(ext_all):>8}{len(missing_kernel_all):>12}{len(not_in_kmi_all):>10}")

    print()
    print("-" * 78)
    print("二、内核未导出的符号（Module.symvers 里没有）")
    print("-" * 78)
    if missing_kernel_all:
        for s in sorted(missing_kernel_all):
            users = [k.name for k in kos if s in k.missing_kernel]
            print(f"  {s:<48} <- {', '.join(users)}")
    else:
        print("  （无）—— 所有外部符号都能在本内核 Module.symvers 中找到")

    print()
    print("-" * 78)
    print("三、不在 KMI 清单中的符号")
    print("-" * 78)
    lic_all = ",".join(sorted({k.modinfo.get("license", "?") for k in kos}))
    print(f"三之一 内核已导出、但清单里没有（可追加进 KMI 清单）: {len(kmi_append)} 个")
    if kmi_append:
        for s in sorted(kmi_append):
            users = [k.name for k in kos if s in k.not_in_kmi]
            etype = exports.get(s, "?")
            gpl_note = ""
            if etype == "EXPORT_SYMBOL_GPL" and not any(
                    "GPL" in k.modinfo.get("license", "") for k in kos):
                gpl_note = "  <= 注意: GPL-only 导出，模块 license 非 GPL 会加载失败"
            print(f"  {s:<48} {etype:<20} [{lic_all}]{gpl_note}  <- {', '.join(users)}")
    else:
        print("  （无）")

    print()
    print(f"三之二 内核未导出（MUST NOT 写进 KMI 清单，需由厂商模块/内核源码提供）: {len(vendor_owned)} 个")
    if vendor_owned:
        for s in sorted(vendor_owned):
            users = [k.name for k in kos if s in k.not_in_kmi]
            where = ""
            if provider_hint.get(s):
                where = "\n      provider: " + "\n                ".join(provider_hint[s])
            elif args.vendor_src:
                where = "\n      provider: (未在 --vendor-src 指定的源码树中找到 EXPORT_SYMBOL)"
            print(f"  {s:<48} MISSING                     <- {', '.join(users)}{where}")
        if not args.vendor_src:
            print("  （提示: 加 --vendor-src <厂商源码目录> 可定位这些符号应由哪个模块导出）")
    else:
        print("  （无）")

    print()
    print("-" * 78)
    print("四、建议追加到 KMI 符号清单的条目（ACK 格式，两空格缩进 + 字典序）")
    print("-" * 78)
    if kmi_append:
        print("[abi_symbol_list]")
        for s in sorted(kmi_append):
            print(f"  {s}")
        print()
        print("（去掉 [abi_symbol_list] 头后可直接并入现有清单的符号列表）")
    else:
        print("  （无需追加）")

    # 平台专有符号检查（item 4）
    platform_stats = None
    if args.check_platform_symbols and kmi:
        plat = sorted(s for s in kmi if _MTK_PLATFORM_RE.match(s))
        tok: dict[str, int] = {}
        for s in kmi:
            m = _MTK_PLATFORM_RE.match(s)
            if m:
                tok[m.group(0)] = tok.get(m.group(0), 0) + 1
        mtk_pref = sorted(s for s in kmi if s.startswith("mtk_"))
        platform_stats = {
            "mtXXXX_symbols": plat,
            "mtXXXX_tokens": tok,
            "mtk_prefix_count": len(mtk_pref),
            "kmi_size": len(kmi),
        }
        print()
        print("-" * 78)
        print("五、KMI 清单中的平台专有符号 (mtXXXX*) / mtk_ 前缀")
        print("-" * 78)
        print(f"  mtXXXX* 符号数: {len(plat)}   mtk_* 符号数: {len(mtk_pref)}"
              f"   清单总数: {len(kmi)}")
        if tok:
            for t, c in sorted(tok.items()):
                print(f"    {t}: {c}")
        else:
            print("    未发现任何 mtXXXX 平台专有符号 —— 清单为跨平台通用符号集合")

    # ------------------------------------------------------------------
    # 输出文件
    # ------------------------------------------------------------------
    if args.append_out:
        with open(args.append_out, "w", encoding="utf-8") as fh:
            fh.write("# kmi-check.py 生成的建议追加条目\n")
            fh.write(f"# symvers={args.symvers}\n")
            fh.write(f"# kmi-list={','.join(args.kmi_list) or '(none)'}\n")
            fh.write(f"# ko-dirs={','.join(args.ko_dir)}\n")
            fh.write(f"# 可追加符号数（内核已导出）={len(kmi_append)}\n")
            if vendor_owned:
                fh.write("# 注意: 下列符号内核未导出，禁止写入 KMI 清单，须由厂商模块提供:\n")
                for s in sorted(vendor_owned):
                    fh.write(f"#   - {s}\n")
            if kmi_append:
                fh.write("[abi_symbol_list]\n")
                for s in sorted(kmi_append):
                    fh.write(f"  {s}\n")
            else:
                fh.write("# 无需追加\n")
        print(f"\n建议条目已写入: {args.append_out}")

    if args.json_out:
        data = {
            "symvers": args.symvers,
            "symvers_symbols": len(exports),
            "kmi_lists": kmi_per_list,
            "modules": [
                {
                    "path": k.path,
                    "name": k.name,
                    "vermagic": k.modinfo.get("vermagic"),
                    "license": k.modinfo.get("license"),
                    "undefined": len(k.undefined),
                    "external": len(k.external),
                    "missing_kernel": sorted(k.missing_kernel),
                    "not_in_kmi": sorted(k.not_in_kmi),
                }
                for k in kos
            ],
            "totals": {
                "undefined": len(set().union(*(k.undefined for k in kos))),
                "external": len(ext_all),
                "missing_kernel": len(missing_kernel_all),
                "not_in_kmi": len(not_in_kmi_all),
                "kmi_append": len(kmi_append),
                "vendor_owned": len(vendor_owned),
            },
            "missing_kernel_symbols": sorted(missing_kernel_all),
            "not_in_kmi_symbols": sorted(not_in_kmi_all),
            "kmi_append_symbols": sorted(kmi_append),
            "vendor_owned_symbols": sorted(vendor_owned),
            "provider_hints": provider_hint,
            "platform_symbols": platform_stats,
        }
        with open(args.json_out, "w", encoding="utf-8") as fh:
            json.dump(data, fh, indent=2, ensure_ascii=False)
        print(f"JSON 报告已写入: {args.json_out}")

    gaps = bool(missing_kernel_all or not_in_kmi_all)
    return 0 if (args.no_fail or not gaps) else 1


if __name__ == "__main__":
    sys.exit(main())
