#!/bin/bash
# Runs INSIDE a container as user builder. usage: prefetch-one.sh <pkgbase>
# Downloads + verifies (checksums, PGP) all sources of a PKGBUILD into SRCDEST, without building. Mirrors the key and
# patch logic of build-one.sh (kept as a copy so that build-one.sh stays untouched).
base=$1
set -u
export SRCDEST=/srcdest LANG=C.UTF-8
B=$HOME/pf/$base
rm -rf "$B"; mkdir -p "$B"; cp -a /pkgsrc/. "$B"/; cd "$B" || exit 90
rm -rf .git
compgen -G "keys/pgp/*.asc" >/dev/null && gpg --batch -q --import keys/pgp/*.asc 2>&1 | tail -3
keys=$(bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf "%s\n" "${validpgpkeys[@]}"' 2>/dev/null | tr -d ' ')
fetch_key() {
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
  gpg --batch --list-keys "$k" >/dev/null 2>&1 || { echo "== key $k not in keys/pgp: fetching by fingerprint"; fetch_key "$k" || echo "== WARNING key $k could not be fetched"; }
done
for D in /world/patches /opt/arch-linux/world/patches; do [ -f "$D/$base.sh" ] && { P=$D/$base.sh; break; }; done
P=${P:-/nonexistent}
if [ -f "$P" ]; then echo "== applying patch $P"; bash "$P" || { echo "PATCH FAILED"; exit 91; }; fi
vs() { makepkg --verifysource -f --noconfirm --noprogressbar >/tmp/vs.log 2>&1; }
if vs; then echo "== VERIFY OK"; exit 0; fi
if [ -n "$keys" ] && grep -q 'unknown public key' /tmp/vs.log; then
  echo "== unknown public key -> refreshing validpgpkeys"
  for k in $keys; do fetch_key "$k" all; done
  if vs; then echo "== VERIFY OK (after key refresh)"; exit 0; fi
fi
cat /tmp/vs.log
echo "== VERIFY FAILED"; exit 1
