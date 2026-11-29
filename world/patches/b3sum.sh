#!/bin/bash
# SHSTK: libblake3's SSE2/SSE4.1/AVX2/AVX512 .S files are leaf routines (plain call/ret) built without
# the GNU property note, and the Rust b3sum binary is unmarked as well -> force the mark at link time
# (LDFLAGS for the cmake library, RUSTFLAGS link-arg for cargo). Keeps the SIMD asm backends.
set -euo pipefail
f=PKGBUILD
grep -q 'z,shstk' "$f" && exit 0
anchor='  cmake "${cmake_options[@]}"'
[ "$(grep -cxF "$anchor" "$f")" = 1 ] || { echo "b3sum.sh: cmake anchor not found exactly once" >&2; exit 1; }
sed -i "\|^  cmake \"\${cmake_options\[@\]}\"\$|i\\
  export LDFLAGS+=' -Wl,-z,shstk'\\
  export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
" "$f"
grep -q 'z,shstk' "$f" || { echo "b3sum.sh: edit failed" >&2; exit 1; }
