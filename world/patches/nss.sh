#!/bin/bash
# SHSTK: freebl/softoken asm (intel-gcm, sha, mpi, ...) is assembled without the GNU property note.
# libfreeblpriv3.so is dlopen'ed by libsoftokn3.so -> an unmarked one would make dlopen fail in a
# shadow-stack process. Force the mark through LDFLAGS (gyp ninja generator honours it; verified by the build test).
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
anchor='  ./build.sh "${buildsh_options[@]}"'
[ "$(grep -cxF "$anchor" "$f")" = 1 ] || { echo "nss.sh: build.sh anchor not found exactly once" >&2; exit 1; }
sed -i "\|^  ./build.sh \"\${buildsh_options\[@\]}\"\$|i\\  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "nss.sh: edit failed" >&2; exit 1; }
