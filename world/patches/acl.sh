#!/bin/bash
# libacl uses GNU zero-length arrays as flexible array members: string_obj.s_str[0] (libacl/libobj.h),
# struct __acl.x_entries[0] (libacl/libacl.h) and acl_ea_header.a_entries[0] (include/acl_ea.h).
# With -fstrict-flex-arrays=3 a trailing [0] is a real zero-size array, so _FORTIFY_SOURCE=3 sees a 0-byte destination
# and __acl_to_any_text (acl_to_text, getfacl, systemd-tmpfiles "A"/"a" lines, ...) aborts with "*** buffer overflow detected ***".
# Also struct name_list.name[0] in tools/getfacl.c (strcpy -> abort in getfacl -R / directory walks).
# Source fix: C99 flexible array members `[]` (same layout and sizeof; all hardening stays on).
set -euo pipefail
f=PKGBUILD
grep -q 'flexible array' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "acl.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # zero-length arrays -> real flexible array members (strict-flex-arrays=3 + FORTIFY abort otherwise)
  sed -i 's/\<s_str\[0\];/s_str[];/' libacl/libobj.h
  sed -i 's/\<x_entries\[0\];/x_entries[];/' libacl/libacl.h
  sed -i 's/\<a_entries\[0\];/a_entries[];/' include/acl_ea.h
  sed -i 's/^\(\tchar name\)\[0\];/\1[];/' tools/getfacl.c
  test "$(grep -c 'char name\[\];' tools/getfacl.c)" = 1
  test "$(grep -c 's_str\[\];' libacl/libobj.h)" = 1
  test "$(grep -c 'x_entries\[\];' libacl/libacl.h)" = 1
  test "$(grep -c 'a_entries\[\];' include/acl_ea.h)" = 1
EOT
sed -i '/^prepare() *{/,/^}/ { /^  cd \$pkgname/ r '"$ins"'
}' "$f"
rm -f "$ins"
grep -q 'flexible array' "$f" || { echo "acl.sh: edit failed" >&2; exit 1; }
