#!/bin/bash
# SHSTK: Rust binary -> force the mark at link time. Cargo.lock 0.2.0: no stack-switching crate (only `backtrace`, a
# stack walker). `make install` may rebuild -> export in build() and package(). IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build package
shstk_done || { echo "arch-audit.sh: edit failed" >&2; exit 1; }
