#!/bin/bash
# Assemble and sign the hardarch pacman repository (OUR packages only).
#
#   tools/repo-build.sh [--test-fill] [--inventory-only] [--no-sign]
#
# Output: /srv/hardarch/repo/hardarch/x86_64/            (release: world rebuilds + own pkgbuilds + arch=any of the snapshot)
#         /srv/hardarch/repo/hardarch-testfill/x86_64/   (--test-fill: additionally unmodified snapshot binaries for everything
#                                                          that was not rebuilt yet; TEST IMAGES ONLY)
#         /srv/hardarch/repo/INVENTORY.txt               (what the images need and where each package comes from)
#         <out>/MISSING.txt, <out>/hardarch-repo.asc     (list of gaps, public signing key)
# Signing key: $HARDARCH_KEYDIR (default /opt/arch-linux/private/repo-key, gitignored, created on first run; the private
# key never leaves that directory except into a throw-away container copy while signing). Public key: keys/hardarch-repo.asc.
# Runs on the build host; pacman/repo-add/gpg signing run in podman containers (hardarch-builder image).
set -euo pipefail
TOP=$(cd "$(dirname "$0")/.." && pwd)
WORK=${HARDARCH_WORK:-/srv/hardarch}
KEYDIR=${HARDARCH_KEYDIR:-/opt/arch-linux/private/repo-key}
TESTFILL=0; INVONLY=0; SIGN=1
for a in "$@"; do case $a in
  --test-fill) TESTFILL=1 ;; --inventory-only) INVONLY=1 ;; --no-sign) SIGN=0 ;;
  -h|--help) sed -n '2,13p' "$0"; exit 0 ;;
  *) echo "unknown option $a" >&2; exit 2 ;; esac; done
OUT=$WORK/repo/hardarch; [ $TESTFILL = 1 ] && OUT=$WORK/repo/hardarch-testfill
if [ $TESTFILL = 1 ]; then
  { echo; echo '################################################################################'
    echo '#  WARNING: --test-fill. Packages that were NOT rebuilt are taken from the frozen  #'
    echo '#  Arch snapshot as UNMODIFIED BINARIES (no hardening flags, no CET/SHSTK marks).  #'
    echo '#  The repo and every image built from it are FOR TESTS ONLY. Never install them.  #'
    echo '################################################################################'; echo; } >&2
fi
export GNUPGHOME=$KEYDIR/gnupg
if [ $INVONLY = 0 ] || [ $SIGN = 1 ]; then
  if [ ! -d "$GNUPGHOME" ] || ! gpg --list-secret-keys --with-colons 2>/dev/null | grep -q '^sec'; then
    install -d -m 700 "$KEYDIR" "$GNUPGHOME"
    gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key 'hardarch repo signing key <repo@hardarch.invalid>' ed25519 sign never >/dev/null 2>&1
    echo "created new repo signing key in $KEYDIR (private part stays there; never commit it)" >&2
  fi
  FPR=$(gpg --list-keys --with-colons | awk -F: '$1=="fpr"{print $10; exit}')
  mkdir -p "$TOP/keys"; gpg --export --armor "$FPR" > "$TOP/keys/hardarch-repo.asc"
  echo "repo key fingerprint: $FPR"
fi
args=(--out "$OUT"); [ $TESTFILL = 1 ] && args+=(--test-fill); [ $INVONLY = 1 ] && args+=(--inventory-only)
nice -n 10 python3 -I "$TOP/tools/repo-assemble.py" "${args[@]}"
[ $INVONLY = 1 ] && exit 0
cp "$TOP/keys/hardarch-repo.asc" "$OUT/hardarch-repo.asc"
if [ $SIGN = 0 ]; then
  IMG=$(podman inspect hardarch-builder --format '{{.Image}}')
  podman run --rm --network none -v "$OUT":/repo "$IMG" bash -c 'cd /repo/x86_64 && rm -f hardarch.db* hardarch.files* && repo-add -q hardarch.db.tar.zst *.pkg.tar.zst'
  echo "repo built UNSIGNED in $OUT/x86_64"; exit 0
fi
IMG=$(podman inspect hardarch-builder --format '{{.Image}}')
# sign every package (detached, binary .sig next to it, like Arch) and the databases with repo-add --sign.
# The key is copied into the container's tmpfs-less /tmp (removed with --rm) from a read-only mount.
nice -n 10 podman run --rm --network none -v "$OUT":/repo -v "$GNUPGHOME":/keysrc:ro -e FPR="$FPR" "$IMG" bash -c '
  set -euo pipefail
  cp -a /keysrc /tmp/g && chmod 700 /tmp/g && export GNUPGHOME=/tmp/g
  cd /repo/x86_64
  [ "$(cat .signed-by 2>/dev/null)" = "$FPR" ] || rm -f -- *.sig
  n=0; for f in *.pkg.tar.zst; do
    [ -s "$f.sig" ] && continue
    gpg --batch --yes --no-tty --pinentry-mode loopback --passphrase "" -u "$FPR" --detach-sign --no-armor -o "$f.sig" "$f"; n=$((n+1))
  done
  echo "$FPR" > .signed-by; echo "signed $n new package(s)"
  rm -f hardarch.db* hardarch.files*
  repo-add --sign --key "$FPR" -q hardarch.db.tar.zst *.pkg.tar.zst
  ls hardarch.db* | tr "\n" " "; echo
  gpgconf --kill gpg-agent 2>/dev/null || true
'
echo "repo: $OUT/x86_64 ($(ls "$OUT"/x86_64/*.pkg.tar.zst | wc -l) packages), key $FPR"
echo "MISSING list: $OUT/MISSING.txt ($(grep -vc '^#' "$OUT/MISSING.txt" || true) entries)"
