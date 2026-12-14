#!/usr/bin/env python3
"""从 .ko 的符号依赖生成有序 modules.load（不依赖 depmod，避开厂商栈的循环依赖）。

读取每个 .ko 的实际 EXPORT_SYMBOL 表和未定义符号，按依赖拓扑排序。
重复导出或依赖环会中止；打包前另由 audit-modules.py 检查 CRC 和闭包。
用法：gen-modules-load.py <ko_dir> <out_file>
"""
import os, re, subprocess, sys, collections

NM = os.environ.get('NM', 'llvm-nm')
ko_dir, out = sys.argv[1], sys.argv[2]
kos = sorted(f for f in os.listdir(ko_dir) if f.endswith('.ko'))
name = {f: f[:-3] for f in kos}

# Only __ksymtab exports can satisfy a module import. Plain global definitions
# are not a public module API (including many same-named local driver helpers).
from pathlib import Path
import importlib.util
spec = importlib.util.spec_from_file_location('module_audit', Path(__file__).with_name('audit-modules.py'))
audit = importlib.util.module_from_spec(spec)
spec.loader.exec_module(audit)
kmod = os.environ.get('MODPROBE', '/usr/sbin/modprobe')
metadata = {f[:-3]: audit.read_module(Path(ko_dir) / f, kmod) for f in kos}
exports = {m: set(data['exports']) for m, data in metadata.items()}
undefined = {m: data['strong'] | data['weak'] for m, data in metadata.items()}

owner = {}
for m, syms in exports.items():
    for s in syms:
        if s in owner and owner[s] != m:
            raise SystemExit(f'Duplicate export {s}: {owner[s]}, {m}')
        owner[s] = m

deps = collections.defaultdict(set)
for m, syms in undefined.items():
    for s in syms:
        o = owner.get(s)
        if o and o != m:
            deps[m].add(o)

order, state, cycles = [], {}, []
def visit(m):
    st = state.get(m)
    if st == 2:
        return
    if st == 1:          # 环：打断
        cycles.append(m)
        return
    state[m] = 1
    for d in sorted(deps.get(m, ())):
        visit(d)
    state[m] = 2
    order.append(m)

for m in sorted(deps):
    visit(m)
for m in sorted(exports):
    visit(m)

# 关键子系统优先加载（时钟/引脚/存储/PMIC/总线/IPI），保证 init 第一阶段拿到块设备。
#
# XAGA-PORT: 额外分出 EARLY 一档。真实事故：ufshci 的 supplier 是 scpsys 电源域与
# ti,syscon-reset 复位控制器，它们原本和不匹配 CRITICAL 的模块一起排在 ufs 之后，
# 于是 ufs-mediatek-mod 加载时 supplier 还没 probe → ufshci 永远 deferred probe →
# 没有 /dev/block → recovery 报 "by-name/misc: No such file or directory"。
# 所以「时钟 / 引脚 / 电源域 / 复位 / regulator」必须排在存储之前。
# XAGA-PORT: 真实事故（真机 2026-11-22）：mmqos 的 ICC provider 是 dvfsrc 探测时
# platform_device_register_data() 造出来的 "mediatek-emi-icc"，由 mtk-emibus-icc.ko
# 提供驱动。原顺序把 mtk-emibus-icc 排在 mmqos 之后 10ms → mmqos 的
# of_icc_get("icc-bw") 拿到 -EPROBE_DEFER，被驱动自己改写成 -EINVAL 硬失败 →
# mmqos 永不 bind → dispsys_config（mediatek-drm master）的 interconnects=<&mmqos>
# 被 fw_devlink 挡住 → mtk_drm_probe() 根本不执行 → 没有 /dev/dri/card0。
# 所以 ICC provider 必须排在 mmqos（以及一切消费者）之前。
PRE = re.compile(r'^(mtk-emibus-icc|icc-emi)')
EARLY = re.compile(r'^(clk|clk-common|clkchk|pinctrl|mtk-scpsys|scpsys|pd-chk|reset-|'
                   r'regulator|mt6315|mt6363|mt6368|rt5133|rt6160|spmi|mtk-pmic-wrap|'
                   r'mtk-pmic-keys|mtk-spmi-pmic|i2c|spi|soc|hwccf|mtk-icc)')
CRITICAL = re.compile(r'^(ufs|phy-|scsi|cqhci|aee|mtk_ipi|mtk_tinysys|mtk-mbox|mtk-smi|mtk-smi-dbg|dramc|mtk_dramc|dvfsrc|mmqos)')
# XAGA-PORT: mmqos 也进 CRITICAL —— mediatek-drm master 的 interconnects=<&mmqos>
# 让它对 mmqos 有硬依赖，mmqos 晚于 mediatek-drm 加载只会白等一轮 deferred probe。


def _tier(m):
    # Take over an LK-enabled watchdog before loading the rest of the drivers.
    if m == 'mtk_wdt':
        return -1
    if PRE.match(m):
        return 0
    if EARLY.match(m):
        return 1
    if CRITICAL.match(m):
        return 2
    return 3


prio = sorted(range(len(order)), key=lambda i: (_tier(order[i]), i))
order = [order[i] for i in prio]


def _stable_topo(order, deps):
    """分档排序会把"被依赖者"排到"依赖者"后面（例如把 mtk-emibus-icc 提前，
    但它是 mtk-dvfsrc 的下游模块）。这里按依赖边做一次稳定拓扑修复：
    以当前列表位置为优先级，只修复违反依赖的相邻关系，其余顺序保持不变。
    """
    import heapq

    pos = {m: i for i, m in enumerate(order)}
    indeg = {m: 0 for m in order}
    adj = {m: [] for m in order}
    for m in order:
        for d in deps.get(m, ()):
            if d in pos:
                adj[d].append(m)
                indeg[m] += 1

    heap = [(pos[m], m) for m in order if indeg[m] == 0]
    heapq.heapify(heap)
    out = []
    while heap:
        _, m = heapq.heappop(heap)
        out.append(m)
        for n in adj[m]:
            indeg[n] -= 1
            if indeg[n] == 0:
                heapq.heappush(heap, (pos[n], n))
    if len(out) != len(order):
        raise SystemExit('Module dependency cycle after priority sorting')
    return out


if cycles:
    raise SystemExit('Module dependency cycle: ' + ', '.join(cycles))

# Repair priority tiers for every collection, including collections without ICC.
if order:
    before = order
    order = _stable_topo(order, deps)
    moved = [(m, before.index(m), order.index(m)) for m in order if before.index(m) != order.index(m)]
    if moved:
        print("   依赖修复（分档→拓扑）: " + ", ".join(
            f"{m}:{b}->{a}" for m, b, a in moved[:8]))

with open(out, 'w') as fh:
    for m in order:
        fh.write(m + '.ko\n')

# 同步生成 modules.dep / modules.alias / modules.softdep
# （init 的 libmodprobe 依赖这两个文件做别名与依赖解析；缺了会导致
#  "LoadWithAliases was unable to load xxx" 并中断后续模块加载）
base = os.path.dirname(out)
with open(os.path.join(base, 'modules.dep'), 'w') as fh:
    for m in order:
        deps_l = sorted(d for d in deps.get(m, ()))
        fh.write(m + '.ko:' + ''.join(' ' + d + '.ko' for d in deps_l) + '\n')

alias_lines = []
for m in order:
    for alias in metadata[m]['info'].get('alias', []):
        if alias.strip():
            if any(c.isspace() for c in alias.strip()):
                raise SystemExit(f"Invalid MODULE_ALIAS in {m}: {alias!r}")
            alias_lines.append(f"alias {alias.strip()} {m}")
with open(os.path.join(base, 'modules.alias'), 'w') as fh:
    fh.write('\n'.join(alias_lines) + ('\n' if alias_lines else ''))
with open(os.path.join(base, 'modules.softdep'), 'w') as fh:
    fh.write('')
print(f"   modules.alias: {len(alias_lines)} 条")
print(f"   modules.load: {len(order)} 条；依赖边 {sum(len(v) for v in deps.values())} 条；"
      f"环处打断 {len(cycles)} 次")
