#!/bin/bash
# src/copyin.c: struct delayed_link ends in the old struct hack `char target[1]` and symlink_placeholder() allocates
# sizeof (*p) + strlen (oldpath) + newlen + 1, then strcpy()s the target (and the source behind it) into it. With
# -fstrict-flex-arrays=3 the trailing [1] is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts in __strcpy_chk
# (cpio -i with symlinks; testsuite 14 CVE-2015-1197 and 17 linktime01 fail). Source fix: real flexible array
# member, and the allocation gets the NUL of both strings explicitly (+ 2; the old sizeof included the 1 byte of target[1]).
# All hardening stays on.
set -euo pipefail
f=PKGBUILD
grep -q 'trips FORTIFY' "$f" && exit 0
grep -q '^  \./bootstrap$' "$f" || { echo "cpio.sh: no ./bootstrap line in PKGBUILD" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # struct hack target[1] + strcpy trips FORTIFY with -fstrict-flex-arrays=3 -> real flexible array (+1 for the second NUL)
  sed -i -e 's/^    char target\[1\];/    char target[];/' \
         -e 's/xmalloc (sizeof (\*p) + strlen (oldpath) + newlen + 1);/xmalloc (sizeof (*p) + strlen (oldpath) + newlen + 2);/' src/copyin.c
  test "$(grep -c 'char target\[\];' src/copyin.c)" = 1
  test "$(grep -c 'newlen + 2);' src/copyin.c)" = 1

EOT
awk -v ins="$ins" '!done && $0 == "  ./bootstrap" { while ((getline l < ins) > 0) print l; done=1 } { print }' "$f" > "$f.new" && mv "$f.new" "$f"
rm -f "$ins"
grep -q 'trips FORTIFY' "$f" || { echo "cpio.sh: edit failed" >&2; exit 1; }
