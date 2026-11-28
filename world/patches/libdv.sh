#!/bin/bash
# SHSTK: libdv's x86_64 .S files (dct/idct/quant/vlc/encode/rgbtoyuv/transpose) only carry .note.GNU-stack, no
# .note.gnu.property. They are leaf MMX/SSE routines (call/ret only, no stack switching) -> force the mark at link time.
# IBT stays absent (see libdv.shstk-allow).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_ld build
shstk_done || { echo "libdv.sh: edit failed" >&2; exit 1; }
