#!/bin/bash
# The PKGBUILD pins makedepends "glib2=$_glibver" (2.86.3) and also builds against the glib *source* tag of that version
# (b2sum-pinned). The frozen snapshot has a newer glib2 -> "target not found: glib2=2.86.3" (snapshot skew).
# Pin both to the glib2 version the snapshot provides; the glib source tag stays PGP-signature-checked (validpgpkeys),
# only its b2sum becomes SKIP (the old hash belongs to 2.86.3).
set -euo pipefail
v=$(pacman -Si glib2 | awk '/^Version/{print $3; exit}'); v=${v%-*}; v=${v#*:}
[ -n "$v" ] || { echo "gobject-introspection.sh: cannot determine glib2 version" >&2; exit 1; }
sed -i "s/^_glibver=.*/_glibver=$v/" PKGBUILD
sed -i -E "s/^( *)'c384d8196e[0-9a-f]+'/\1'SKIP'/" PKGBUILD
grep -q "^_glibver=$v" PKGBUILD
[ "$(grep -c "'SKIP'" PKGBUILD)" -ge 2 ] || { echo "gobject-introspection.sh: b2sum edit failed" >&2; exit 1; }
