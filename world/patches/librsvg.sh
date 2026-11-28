#!/bin/bash
# SHSTK: Rust output is unmarked, and librsvg-2.so is linked by meson/gcc from a Rust staticlib (needs LDFLAGS)
# as well as the rustc link-arg for cargo-linked binaries. Cargo.lock of librsvg 2.63.4 has no stack-switching crates.
# The exports live inside build(): assignments at PKGBUILD top level are not reliably seen by meson/cargo.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
[ "$(grep -cx 'build() {' "$f")" = 1 ] || { echo "librsvg.sh: build() { not found exactly once" >&2; exit 1; }
sed -i "/^build() {$/a\\
  # SHSTK: force the mark on Rust output and on the meson-linked objects\\
  export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "librsvg.sh: edit failed" >&2; exit 1; }
