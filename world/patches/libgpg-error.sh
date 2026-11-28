#!/bin/bash
# doc/yat2m.c (build-time man page tool) uses the old struct hack `char name[1]` + xcalloc(sizeof *m + strlen(name)) + strcpy().
# With -fstrict-flex-arrays=3 and _FORTIFY_SOURCE=3 the trailing [1] is a real 1-byte array -> strcpy aborts with
# "*** buffer overflow detected ***" (yat2m-stamp, Error 134). Source fix: make both members real flexible arrays (`name[]`)
# and allocate the terminating NUL explicitly (+ 1; sizeof of the old struct included that byte). All hardening stays on.
set -euo pipefail
f=PKGBUILD
grep -q 'yat2m' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "libgpg-error.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # yat2m: struct hack name[1] + strcpy trips FORTIFY with -fstrict-flex-arrays=3 -> real flexible arrays (+1 for the NUL)
  sed -i -e 's/^  char name\[1\];/  char name[];/' -e 's/\(sizeof \*\(m\|cond\) + strlen ([a-z]*)\));/\1 + 1);/' doc/yat2m.c
  test "$(grep -c 'char name\[\];' doc/yat2m.c)" = 2
  test "$(grep -c 'strlen ([a-z]*) + 1);' doc/yat2m.c)" -ge 4
EOT
sed -i '/^prepare() *{/,/^}/ { /^  cd \${pkgname}-\${pkgver}/ r '"$ins"'
}' "$f"
rm -f "$ins"
grep -q 'yat2m' "$f" || { echo "libgpg-error.sh: edit failed" >&2; exit 1; }
