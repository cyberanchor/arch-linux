#!/bin/bash
# SHSTK: Rust std/crates are not built with cf-protection, so the output is unmarked. Force the mark at link time.
# librsvg-2.so itself is linked by meson/gcc from a Rust staticlib, so LDFLAGS is needed as well as the rustc link-arg.
# Cargo.lock of librsvg has no stack-switching crates (stacker/psm/corosensei/context/generator/may), so
# plain call/ret shadow stacks are correct. Applies to cdylib, loaders and tools.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
anchor='export CARGO_PROFILE_RELEASE_LTO=true CARGO_PROFILE_RELEASE_CODEGEN_UNITS=1'
[ "$(grep -cxF "$anchor" "$f")" = 1 ] || { echo "librsvg.sh: LTO export anchor not found exactly once" >&2; exit 1; }
sed -i "\|^$anchor\$|a\\
\\
# SHSTK: mark Rust output (rustc link-arg for cargo-linked bins, LDFLAGS for the meson-linked .so)\\
export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "librsvg.sh: edit failed" >&2; exit 1; }
