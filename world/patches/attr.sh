#!/bin/bash
# include/attributes.h (legacy IRIX attr_list API): attrlist_ent_t ends in the struct hack `char a_name[1]`, and
# libattr.c attr_list_pack() strncpy()s a name of up to size-4 bytes into it. With -fstrict-flex-arrays=3 the trailing [1]
# is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts in __strncpy_chk: `attr -l FILE` dies with
# "*** buffer overflow detected ***". Source fix: real flexible array member (entries are addressed by byte offsets inside the
# caller's buffer, never allocated with sizeof, so the layout/ABI of the buffer format is unchanged). All hardening stays on.
set -euo pipefail
f=PKGBUILD
grep -q 'a_name' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "attr.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # attrlist_ent_t.a_name[1] struct hack + strncpy trips FORTIFY with -fstrict-flex-arrays=3 -> real flexible array
  sed -i 's/\<a_name\[1\];/a_name[];/' include/attributes.h
  test "$(grep -c 'a_name\[\];' include/attributes.h)" = 1
EOT
sed -i '/^prepare() *{/,/^}/ { /^  cd \$pkgname/ r '"$ins"'
}' "$f"
rm -f "$ins"
grep -q 'a_name' "$f" || { echo "attr.sh: edit failed" >&2; exit 1; }
