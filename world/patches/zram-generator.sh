#!/bin/bash
# SHSTK: Rust binary -> force the mark at link time. Deps (anyhow, clap, fasteval, ini, liboverdrive, log) have no
# stack-switching crate. The Makefile `install` rule may rebuild -> export in build() and package(). IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build package
shstk_done || { echo "zram-generator.sh: edit failed" >&2; exit 1; }
