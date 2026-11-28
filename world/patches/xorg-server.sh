#!/bin/bash
# SHSTK: libunwind is not shadow-stack marked. Xorg only uses it for backtraces -> build without it
# (it then falls back to glibc backtrace()) and drop the dependency from every split package.
set -euo pipefail
f=PKGBUILD
if grep -q -- '-D libunwind=false' "$f"; then exit 0; fi
n=$(grep -cxF '    -D libunwind=true' "$f" || true)
[ "$n" = 1 ] || { echo "xorg-server.sh: '-D libunwind=true' found $n times, expected 1" >&2; exit 1; }
n=$(grep -cE "^  depends=\(.* libunwind( |\)|$)" "$f" || true)
[ "$n" = 4 ] || { echo "xorg-server.sh: libunwind in depends= found on $n lines, expected 4" >&2; exit 1; }
n=$(grep -cF " 'libunwind'" "$f" || true)
[ "$n" = 1 ] || { echo "xorg-server.sh: 'libunwind' in makedepends found $n times, expected 1" >&2; exit 1; }
sed -E -i -e 's/^    -D libunwind=true$/    -D libunwind=false/' \
       -e "/^  depends=\(/s/ libunwind( |\)|$)/\1/" \
       -e "s/ 'libunwind'//" "$f"
grep -q 'libunwind=false' "$f" && ! grep -q 'libunwind=true' "$f" || { echo "xorg-server.sh: edit failed" >&2; exit 1; }
if grep -n 'libunwind' "$f" | grep -v 'libunwind=false'; then echo "xorg-server.sh: libunwind references remain" >&2; exit 1; fi
