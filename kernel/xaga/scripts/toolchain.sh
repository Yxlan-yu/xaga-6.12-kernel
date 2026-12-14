# Shared toolchain for the GKI rebuild and its vendor modules.
# Source this file; do not fall back to an unrelated host clang.
CLANG=${CLANG:-/usr/lib/llvm-22}
if [ ! -x "$CLANG/bin/clang" ] || [ ! -x "$CLANG/bin/ld.lld" ]; then
  echo "Missing Clang/LLD 22.1.8 in $CLANG" >&2
  exit 1
fi
case "$("$CLANG/bin/clang" --version | head -1)" in
  *"clang version 22.1.8"*) ;;
  *) echo "This rebuild requires Clang 22.1.8: $CLANG" >&2; exit 1 ;;
esac
case "$("$CLANG/bin/ld.lld" --version)" in
  *"LLD 22.1.8"*) ;;
  *) echo "This rebuild requires LLD 22.1.8: $CLANG" >&2; exit 1 ;;
esac
export CLANG
export PATH="$CLANG/bin:$PATH"
export LLVM="$CLANG/bin/" LLVM_IAS=1
export RUSTC=${RUSTC:-${RUSTUP_HOME:-$HOME/.rustup}/toolchains/1.82.0-x86_64-unknown-linux-gnu/bin/rustc}
if [ ! -x "$RUSTC" ] || [[ "$("$RUSTC" --version)" != "rustc 1.82.0 "* ]]; then
  echo "ACK requires Rust 1.82.0; set RUSTC to that compiler" >&2
  exit 1
fi
export PATH="$CLANG/bin:$(dirname "$RUSTC"):$PATH"
export LIBCLANG_PATH=${LIBCLANG_PATH:-/usr/lib/x86_64-linux-gnu/libclang-19.so.1}

# AOSP android16 bindgen; newer editions rename Rust fields and change KMI CRCs.
XAGA_WS=$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)
export BINDGEN=${BINDGEN:-$XAGA_WS/out/host-tools/bin/bindgen}
if [ ! -x "$BINDGEN" ] || [ "$("$BINDGEN" --version)" != "bindgen 0.69.5" ]; then
  echo "ACK requires bindgen 0.69.5; set BINDGEN to the pinned executable" >&2
  exit 1
fi

# Honor ACK kABI rules when deriving module symbol versions.
export KBUILD_GENDWARFKSYMS_STABLE=1

# Parsing uses ACK-era libclang; Clang 22 adds warning flags it cannot name.
# This affects bindgen diagnostics only, never kernel C compilation.
case " ${BINDGEN_EXTRA_CLANG_ARGS:-} " in
  *" -Wno-error=unknown-warning-option "*) ;;
  *) export BINDGEN_EXTRA_CLANG_ARGS="${BINDGEN_EXTRA_CLANG_ARGS:-} -Wno-error=unknown-warning-option" ;;
esac

export PATH="$CLANG/bin:$(dirname "$BINDGEN"):$(dirname "$RUSTC"):$PATH"

if [ ! -f "$LIBCLANG_PATH" ]; then
  echo "Set LIBCLANG_PATH to the libclang 19 shared-library file" >&2
  exit 1
fi
XAGA_TOOLCHAIN_ID=$(printf '%s\n' "$CLANG" "$("$CLANG/bin/clang" --version | head -1)" \
  "$("$RUSTC" --version)" "$(sha256sum "$BINDGEN" "$LIBCLANG_PATH")" \
  "$BINDGEN_EXTRA_CLANG_ARGS" "$KBUILD_GENDWARFKSYMS_STABLE" | sha256sum | cut -d' ' -f1)
