#!/bin/bash
# libteam uses GNU zero-length arrays as flexible array members: teamdctl_private.h `char id[0]` (reply cache item, filled with
# strcpy in libteamdctl.c reply_cache_update) and teamd/teamd_per_port.c `long priv[0]`. With -fstrict-flex-arrays=3 a trailing [0]
# is a real zero-size array, so _FORTIFY_SOURCE=3 aborts in __strcpy_chk (teamdctl state/config queries). Source fix: C99
# flexible array members `[]` (same layout and sizeof). All hardening stays on.
set -euo pipefail
f=PKGBUILD
grep -q 'trips FORTIFY' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "libteam.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # zero-length arrays + strcpy trips FORTIFY with -fstrict-flex-arrays=3 -> real flexible array members
  sed -i 's/\<id\[0\];/id[];/' libteamdctl/teamdctl_private.h
  sed -i 's/\<priv\[0\];/priv[];/' teamd/teamd_per_port.c
  test "$(grep -c 'char id\[\];' libteamdctl/teamdctl_private.h)" = 1
  test "$(grep -c 'long priv\[\];' teamd/teamd_per_port.c)" = 1
EOT
sed -i '/^prepare() *{/,/^}/ { /^  cd libteam/ r '"$ins"'
}' "$f"
rm -f "$ins"
grep -q 'trips FORTIFY' "$f" || { echo "libteam.sh: edit failed" >&2; exit 1; }
