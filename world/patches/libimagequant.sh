#!/bin/bash
# SHSTK: Rust cdylib (cargo-c); Rust std/crates carry no cf-protection property -> force the mark at link time.
# imagequant deps (rgb, arrayvec, rayon, thread_local, ...) contain no stack-switching crate (stacker/psm/corosensei/
# context/generator/may). build() and package() both build (cargo cinstall) -> export in both. IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build package
shstk_done || { echo "libimagequant.sh: edit failed" >&2; exit 1; }
