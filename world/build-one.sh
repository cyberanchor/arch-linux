#!/bin/bash
# Runs INSIDE a fresh container as user builder. usage: build-one.sh <pkgbase> <main|fallback>
# Mounts: /pkgsrc (ro, PKGBUILD repo), /out (PKGDEST), /srcdest (SRCDEST), /shstk, optional /opt/arch-linux/world (ro, patches)
base=$1; mode=${2:-main}
set -u
export PKGDEST=/out SRCDEST=/srcdest LANG=C.UTF-8
B=$HOME/build/$base
rm -rf "$B"; mkdir -p "$B"; cp -a /pkgsrc/. "$B"/; cd "$B" || exit 90
rm -rf .git
rm -f /out/*.pkg.tar.* 2>/dev/null

echo "== build-one $base mode=$mode $(date -u +%FT%TZ) flags: $(grep -c strict-flex /etc/makepkg.conf.d/zz-hardarch.conf) =="
# --- PGP keys
compgen -G "keys/pgp/*.asc" >/dev/null && gpg --batch -q --import keys/pgp/*.asc 2>&1 | tail -3
keys=$(bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${validpgpkeys[@]}"' 2>/dev/null)
for k in $keys; do
  gpg --batch --list-keys "$k" >/dev/null 2>&1 || { echo "recv key $k"; timeout 90 gpg --batch --keyserver hkps://keyserver.ubuntu.com --recv-keys "$k" 2>&1 | tail -2; }
done
# --- patch + pkgrel
P=/opt/arch-linux/world/patches/$base.sh
if [ -f "$P" ]; then echo "== applying patch $P"; bash "$P" || { echo "PATCH FAILED"; exit 91; }; fi
sed -i -E "0,/^pkgrel=/ s/^pkgrel=['\"]?([0-9][0-9.]*)['\"]?/pkgrel=\1.1/" PKGBUILD
grep -E '^(epoch|pkgver|pkgrel)=' PKGBUILD | head -3
# --- build
makepkg -s -f --noconfirm --nocheck --noprogressbar
rc=$?
[ $rc -eq 0 ] || { echo "== makepkg failed rc=$rc"; exit $rc; }

# --- SHSTK check
mkdir -p /shstk; X=$(mktemp -d); U=/shstk/$base.unmarked; : > "$U.tmp"
ALLOW=/opt/arch-linux/world/patches/$base.shstk-allow
shopt -s extglob
globs=(); [ -f "$ALLOW" ] && mapfile -t globs < <(grep -v '^[[:space:]]*\(#\|$\)' "$ALLOW")
for pkg in /out/*.pkg.tar.zst; do
  pn=$(basename "$pkg"); rm -rf "$X"/*; mkdir -p "$X/r"
  bsdtar -xf "$pkg" -C "$X/r" 2>/dev/null
  ( cd "$X/r" && find . -type f -print0 | xargs -0 -r file --mime-type -F '|' ) 2>/dev/null |
   grep -E '\|\s*application/(x-executable|x-pie-executable|x-sharedlib)$' | sed 's/|.*//; s/ *$//; s#^\./##' |
   while read -r f; do
     out=$(readelf -n "$X/r/$f" 2>/dev/null | grep 'x86 feature:' | head -1)
     if [[ $out == *IBT* && $out == *SHSTK* ]]; then continue; fi
     ok=0; for g in "${globs[@]}"; do [[ $f == $g ]] && { ok=1; break; }; done
     [ $ok = 1 ] || echo "$f  [${pn%%-[0-9]*}]" >> "$U.tmp"
   done
done
rm -rf "$X"
sort -u "$U.tmp" > "$U"; rm -f "$U.tmp"
echo "== SHSTK unmarked: $(wc -l < "$U")"
echo "== packages: $(ls /out | tr '\n' ' ')"
exit 0
