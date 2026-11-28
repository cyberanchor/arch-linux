#!/bin/bash
# SHSTK: Rust std/crates are not built with cf-protection, so the output is unmarked -> force the mark at link time.
# Cargo.lock of glycin 2.2.6 has no stack-switching crates (stacker/psm/corosensei/context/generator/may):
# plain call/ret shadow stacks are correct for libglycin-2.so and the loaders.
# The exports live inside build(): assignments at PKGBUILD top level are not reliably seen by meson/cargo.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
[ "$(grep -cx 'build() {' "$f")" = 1 ] || { echo "glycin.sh: build() { not found exactly once" >&2; exit 1; }
sed -i "/^build() {$/a\\
  # SHSTK: force the mark on Rust output and on the meson-linked objects\\
  export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "glycin.sh: edit failed" >&2; exit 1; }
