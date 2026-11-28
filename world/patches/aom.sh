#!/bin/bash
# SHSTK: libaom's x86 SIMD code is yasm/nasm .asm (x86inc, aom_ports/*.asm) without .note.gnu.property.
# All of it are leaf routines with plain call/ret (no stack switching), so forcing the mark at link time is correct.
# aom has no CET/property option of its own. IBT stays absent (asm has no endbr64): see aom.shstk-allow.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_ld build
shstk_done || { echo "aom.sh: edit failed" >&2; exit 1; }
