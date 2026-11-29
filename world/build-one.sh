#!/bin/bash
# Runs INSIDE a fresh container as user builder. usage: build-one.sh <pkgbase> <main|fallback>
# Mounts: /pkgsrc (ro, PKGBUILD repo), /out (PKGDEST), /srcdest (SRCDEST), /shstk, optional /world/patches (ro, worktree) and /opt/arch-linux/world (ro, patches)
base=$1; mode=${2:-main}
set -u
export PKGDEST=/out SRCDEST=/srcdest LANG=C.UTF-8
# non-login shell: /etc/profile.d/perlbin.sh is not sourced, so pod2man & co. (core_perl, vendor_perl) would be missing
# from PATH (libtpms failed on pod2man). Same PATH as an Arch login shell / devtools chroot.
export PATH="$PATH:/usr/bin/site_perl:/usr/bin/vendor_perl:/usr/bin/core_perl"
B=$HOME/build/$base
rm -rf "$B"; mkdir -p "$B"; cp -a /pkgsrc/. "$B"/; cd "$B" || exit 90
rm -rf .git
rm -f /out/*.pkg.tar.* 2>/dev/null

echo "== build-one $base mode=$mode $(date -u +%FT%TZ) flags: $(grep -c strict-flex /etc/makepkg.conf.d/zz-hardarch.conf) =="
# --- PGP keys: 1) import keys/pgp/*.asc shipped by the Arch package repo (no network)
#     2) a validpgpkey that is still missing is fetched by its exact fingerprint
#     3) the key files are sometimes stale (signing subkey newer than the file): if source verification fails with
#        "unknown public key", every validpgpkey is refreshed from a keyserver (adds new subkeys) and verified again.
#     Only keys listed in validpgpkeys are ever fetched; the fetched primary fingerprint must equal the listed one.
#     Packages that needed the keyserver are appended to /srcdest/_keys-fetched.txt.
compgen -G "keys/pgp/*.asc" >/dev/null && gpg --batch -q --import keys/pgp/*.asc 2>&1 | tail -3
keys=$(bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${validpgpkeys[@]}"' 2>/dev/null | tr -d ' ')
fetch_key() { # fpr [all] -> 0 if the exact primary fingerprint is in the keyring afterwards.
  # default: stop at the first keyserver that yields the key; "all": ask every keyserver (each one may know different subkeys)
  local k=$1 all=${2:-} ks have=1
  for ks in hkps://keys.openpgp.org hkps://keyserver.ubuntu.com; do
    timeout 90 gpg --batch --keyserver "$ks" --recv-keys "$k" 2>&1 | tail -2
    if gpg --batch --with-colons --list-keys "$k" 2>/dev/null | awk -F: '$1=="fpr"{print $10; exit}' | grep -qix "$k"; then
      have=0; [ -z "$all" ] && return 0
    fi
  done
  return $have
}
for k in $keys; do
  gpg --batch --list-keys "$k" >/dev/null 2>&1 || { echo "== key $k not in keys/pgp: fetching by fingerprint"; fetch_key "$k" && echo "$base $k fetched-missing" >> /srcdest/_keys-fetched.txt || echo "== WARNING key $k could not be fetched"; }
done
# --- patch + pkgrel
for D in /world/patches /opt/arch-linux/world/patches; do [ -f "$D/$base.sh" ] && { P=$D/$base.sh; break; }; done
P=${P:-/nonexistent}
if [ -f "$P" ]; then echo "== applying patch $P"; bash "$P" || { echo "PATCH FAILED"; exit 91; }; fi
# checkdepends: the world build runs with !check, so makepkg would not install them, yet some configure steps need them
# (libdrm: cairo, libnotify: gtk4). Arch always builds with check, so install them too and get the same feature set.
grep -q '^checkdepends=' PKGBUILD && printf '\nmakedepends+=("${checkdepends[@]}")\n' >> PKGBUILD
if [ -n "$keys" ]; then
  if ! makepkg --verifysource -f --noconfirm --noprogressbar >/tmp/vs.log 2>&1; then
    if grep -q 'unknown public key' /tmp/vs.log; then
      echo "== source verification: unknown public key -> refreshing validpgpkeys from keyserver"
      for k in $keys; do fetch_key "$k" all && echo "$base $k refreshed-subkeys" >> /srcdest/_keys-fetched.txt; done
    else tail -5 /tmp/vs.log; fi
  fi
fi
sed -i -E "0,/^pkgrel=/ s/^pkgrel=['\"]?([0-9][0-9.]*)['\"]?/pkgrel=\1.1/" PKGBUILD
grep -E '^(epoch|pkgver|pkgrel)=' PKGBUILD | head -3
# --- build
# Side runs only: `touch /srv/hardarch/world/srcdest/_check-<pkgbase>` runs the package's check() (tests) with the same flags.
# The marker is consumed (deleted) by the build, so the default stays --nocheck. A failing check() is logged
# ("== CHECK FAILED", with the test output above it) and the package is then repackaged from the built tree (makepkg -R),
# so out/<pkgbase> still holds a main-flags build and the world run does not fall back / retry.
if [ -e "/srcdest/_check-$base" ]; then
  rm -f "/srcdest/_check-$base"
  echo "== CHECK MODE: check() enabled (side run)"
  timeout 7200 makepkg -s -f --noconfirm --check --noprogressbar 2>&1 | tee /tmp/mk-check.log
  rc=${PIPESTATUS[0]}
  if [ $rc -ne 0 ] && grep -q 'A failure occurred in check()' /tmp/mk-check.log; then
    echo "== CHECK FAILED ($base): see test output above; repackaging the built tree"
    # full failure detail of the usual test drivers (automake test-suite.log, meson testlog.txt), tail only
    find "$B" \( -name test-suite.log -o -name testlog.txt \) -size +0 2>/dev/null | head -4 | while read -r L; do
      echo "== ---- tail of $L"; tail -n 120 "$L"; done
    # optional diagnostics hook (side runs): $SRCDEST/_diag-<pkgbase>.sh runs in the build dir after a failed check
    if [ -f "/srcdest/_diag-$base.sh" ]; then
      echo "== DIAG /srcdest/_diag-$base.sh"; (cd "$B" && timeout 900 bash "/srcdest/_diag-$base.sh") 2>&1 | tail -n 150
    fi
    makepkg -R -f --noconfirm --noprogressbar; rc=$?
  fi
else
  makepkg -s -f --noconfirm --nocheck --noprogressbar
  rc=$?
fi
[ $rc -eq 0 ] || { echo "== makepkg failed rc=$rc"; exit $rc; }

# --- SHSTK check
mkdir -p /shstk; X=$(mktemp -d); U=/shstk/$base.unmarked; : > "$U.tmp"; : > "/shstk/$base.noibt"
ALLOW=/nonexistent; for D in /world/patches /opt/arch-linux/world/patches; do [ -f "$D/$base.shstk-allow" ] && { ALLOW=$D/$base.shstk-allow; break; }; done
shopt -s extglob
globs=(); [ -f "$ALLOW" ] && mapfile -t globs < <(grep -v '^[[:space:]]*\(#\|$\)' "$ALLOW")
for pkg in /out/*.pkg.tar.zst; do
  pn=$(basename "$pkg"); rm -rf "$X"/*; mkdir -p "$X/r"
  bsdtar -xf "$pkg" -C "$X/r" 2>/dev/null
  ( cd "$X/r" && find . -type f -print0 | xargs -0 -r file --mime-type -F '|' ) 2>/dev/null |
   grep -E '\|\s*application/(x-executable|x-pie-executable|x-sharedlib)$' | sed 's/|.*//; s/ *$//; s#^\./##' |
   while read -r f; do
     # user shadow stack exists only for 64-bit processes: 32-bit (ELF32, lib32-*) objects are out of scope
     readelf -h "$X/r/$f" 2>/dev/null | grep -q 'Class:[[:space:]]*ELF32' && continue
     out=$(readelf -n "$X/r/$f" 2>/dev/null | grep 'x86 feature:' | head -1)
     # glibc enables the shadow stack from SHSTK alone; Linux has no user-space IBT, so a missing IBT bit is only noted
     if [[ $out == *SHSTK* ]]; then [[ $out == *IBT* ]] || echo "$f  [${pn%%-[0-9]*}]" >> "/shstk/$base.noibt"; continue; fi
     ok=0; for g in "${globs[@]}"; do [[ $f == $g ]] && { ok=1; break; }; done
     [ $ok = 1 ] || echo "$f  [${pn%%-[0-9]*}]" >> "$U.tmp"
   done
done
rm -rf "$X"
sort -u "$U.tmp" > "$U"; rm -f "$U.tmp"
echo "== SHSTK unmarked: $(wc -l < "$U")"
echo "== packages: $(ls /out | tr '\n' ' ')"
exit 0
