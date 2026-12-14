#!/bin/bash
# Build the ACK cfg80211 provider as an external module, without changing GKI.
set -euo pipefail
WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
source "$WS/kernel/xaga/scripts/toolchain.sh"
OUT=${OUT:-$WS/out/gki-device}
K=$WS/kernel-6.12
[ "$(cat "$OUT/.xaga-gki-tools")" = "$XAGA_TOOLCHAIN_ID" ] || {
  echo "Build the matching device core first" >&2; exit 1;
}
before=$(sha256sum "$OUT/.config" "$OUT/Module.symvers" "$OUT/arch/arm64/boot/Image")
# CONFIG_CFG80211=m selects the external target; the module define makes its
# headers use the enabled API instead of the disabled inline stubs. None of
# these command-line options is merged into the core .config.
flock /tmp/xaga-vendor-build.lock make -C "$K" O="$OUT" \
  M="$K/net/wireless" ARCH=arm64 LLVM=1 LLVM_IAS=1 \
  CONFIG_CFG80211=m KCFLAGS=-DCONFIG_CFG80211_MODULE=1 \
  KBUILD_MODPOST_WARN= -j"${JOBS:-12}" modules
[ "$before" = "$(sha256sum "$OUT/.config" "$OUT/Module.symvers" "$OUT/arch/arm64/boot/Image")" ] || {
  echo "External cfg80211 build unexpectedly changed core artifacts" >&2; exit 1;
}
mkdir -p "$OUT/external-cfg80211"
cp "$K/net/wireless/cfg80211.ko" "$K/net/wireless/Module.symvers" "$OUT/external-cfg80211/"
python3 - "$OUT" <<'PY'
from pathlib import Path
import sys
out = Path(sys.argv[1])
order = out / 'xaga-external-modules.order'
names = set(order.read_text().splitlines()) if order.exists() else set()
names.add('external-cfg80211/cfg80211.ko')
order.write_text(''.join(n + '\n' for n in sorted(names)))
PY
