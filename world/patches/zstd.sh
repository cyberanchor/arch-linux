#!/bin/bash
# SHSTK: huf_decompress_amd64.S has no .note.gnu.property for x86 -> force the mark at link time.
# The asm only uses push/pop/call/ret/jmp (no stack switching), so forcing is correct.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
anchor="  export CXXFLAGS+=' -ffat-lto-objects'"
grep -qxF "$anchor" "$f" || { echo "zstd.sh: anchor not found in PKGBUILD" >&2; exit 1; }
sed -i "\|^${anchor}\$|a\\  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "zstd.sh: edit failed" >&2; exit 1; }
