#!/bin/bash
# SHSTK: Rust binary + cdylib (cargo-c); the asm (nasm, dav1d-style x86inc) is plain call/ret. Cargo.lock 0.8.1 has no
# stack-switching crate (stacker/psm/corosensei/context/generator/may; only `backtrace`, which is a stack walker).
# build() and package() (cargo install / cinstall) both build -> export in both. IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build package
shstk_done || { echo "rav1e.sh: edit failed" >&2; exit 1; }
