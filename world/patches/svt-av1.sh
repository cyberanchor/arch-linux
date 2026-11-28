#!/bin/bash
# SHSTK: SVT-AV1's x86 SIMD kernels are nasm .asm files without .note.gnu.property (leaf routines, plain call/ret,
# no stack switching) -> force the mark at link time. IBT stays absent (see svt-av1.shstk-allow).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_ld build
shstk_done || { echo "svt-av1.sh: edit failed" >&2; exit 1; }
