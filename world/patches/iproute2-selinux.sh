#!/bin/bash
# iproute2 uses GNU zero-length arrays as flexible array members: misc/ss.c `struct buf_chunk { ...; char data[0]; }` and
# `struct buf_token { ...; char data[0]; }`, ip/ipnetns.c `struct nsid_cache { ...; char name[0]; }`.
# With -fstrict-flex-arrays=3 a trailing [0] is a real zero-size array, so _FORTIFY_SOURCE=3 sees a 0-byte destination:
# every `ss` invocation (even `ss -n`) aborts with "*** buffer overflow detected ***" in __vsnprintf_chk (ss.c out() writes
# into buf_chunk.data), and `ip netns` (strcpy into nsid_cache.name) would too.
# Source fix: C99 flexible array members `[]` (same layout and sizeof; all hardening stays on). Same as acl.sh.
set -euo pipefail
f=PKGBUILD
grep -q 'flexible array' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "iproute2-selinux.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'

  # zero-length arrays -> real flexible array members (strict-flex-arrays=3 + FORTIFY abort otherwise)
  sed -i 's/\<data\[0\];/data[];/' misc/ss.c
  sed -i 's/\<name\[0\];/name[];/' ip/ipnetns.c
  test "$(grep -c 'char data\[\];' misc/ss.c)" = 2
  test "$(grep -c 'char[[:space:]]*name\[\];' ip/ipnetns.c)" = 1
EOT
sed -i '/^  patch -Np1 -i .*0001-make-iproute2-fhs-compliant\.patch$/ r '"$ins" "$f"
rm -f "$ins"
grep -q 'flexible array' "$f" || { echo "iproute2-selinux.sh: edit failed" >&2; exit 1; }
