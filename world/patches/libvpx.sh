#!/bin/bash
# SHSTK: libvpx's x86 SIMD code is nasm .asm without .note.gnu.property (leaf routines, plain call/ret, no stack
# switching) -> force the mark at link time (configure copies the environment LDFLAGS into config.mk).
# IBT stays absent (see libvpx.shstk-allow).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_ld build
shstk_done || { echo "libvpx.sh: edit failed" >&2; exit 1; }
