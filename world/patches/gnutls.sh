#!/bin/bash
# SHSTK: the cryptogams AES-NI/GHASH/SHA/PadLock asm in lib/accelerated/x86 carries no SHSTK property
# (they are plain call/ret leaf routines) -> force the mark at link time, keep the hardware asm enabled.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
anchor='  ./configure --prefix=/usr \'
[ "$(grep -cxF "$anchor" "$f")" = 1 ] || { echo "gnutls.sh: ./configure anchor not found exactly once" >&2; exit 1; }
sed -i "\|^  ./configure --prefix=/usr \\\\\$|i\\  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "gnutls.sh: edit failed" >&2; exit 1; }
