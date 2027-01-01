#!/bin/bash
# archvm guest kernel: the hybrid kernel (kernel-hybrid/series patches + 50-hybrid.config) built as a QEMU/KVM guest kernel
# with kconfig/60-archvm-guest.config and the module-less kconfig/archvm-lsmod.txt (docs/archvm/PLAN.md A10, KI-AV-007).
# LKRG is built against it. Same package names as the release; kernel release suffix "-archvm"; packages go to
# /srv/hardarch/pkgs/archvm (pacman repo "archvm"), never into the hardarch repos.
# Unlike tools/hybrid-build.sh this does not run `make sync`: the archvm branch must not overwrite the shared work area.
# Only kconfig/ is copied (no --delete). Set SRCDIR to the verified kernel tarball, patch, signatures and config.x86_64.
# Usage (build host, root, from a checkout of the archvm branch): tools/archvm-kernel.sh [--config-only]
# Log: /srv/hardarch/logs/archvm-kernel*.log
set -euo pipefail
TOP=$(cd "$(dirname "$0")/.." && pwd); W=/srv/hardarch; H=$W/archvm-kernel; OUT=$W/pkgs/archvm
K=$H/linux-hardened-custom; LK=$H/lkrg-linux-hardened-custom; KV=${KV:-7.3.11}   # kernel version (linux-hardened tag v$KV-hardened1); KV=7.3.6 rebuilds the old one
R=${SRCDIR:-$W/pkgbuilds/linux-hardened-custom}       # where the verified tarball + hardened patch of $KV are
# RC3 keeps the RC2 LKRG sources. Rebuilding against the new kernel changes the module and its signature.
LKRG_COMMIT=${LKRG_COMMIT-14b2dcc4d189e4d0ec6320621b2469afc836fccc}
LKRG_PKGREL=${LKRG_PKGREL:-2}
[[ -z "$LKRG_COMMIT" || "$LKRG_COMMIT" =~ ^[0-9a-f]{40}$ ]] || { echo 'invalid LKRG commit' >&2; exit 2; }
[[ "$LKRG_PKGREL" =~ ^[1-9][0-9]*$ ]] || { echo 'invalid LKRG pkgrel' >&2; exit 2; }
BU=(podman exec -u builder)
CONFIG_ONLY=0; [ "${1:-}" = --config-only ] && CONFIG_ONLY=1
cd "$TOP"
mapfile -t SERIES < <(grep -vE '^\s*(#|$)' kernel-hybrid/series)
for p in "${SERIES[@]}"; do [ -f "kernel-hybrid/patches/$p" ] || { echo "missing kernel-hybrid/patches/$p" >&2; exit 1; }; done
for f in linux-$KV.tar.xz linux-$KV.tar.sign linux-hardened-v$KV-hardened1.patch linux-hardened-v$KV-hardened1.patch.sig; do
  [ -f "$R/$f" ] || { echo "missing $R/$f (download and PGP-verify it, or run make sources on main)" >&2; exit 1; }
done
rsync -a --chown=1000:1000 kconfig/ $W/kconfig/

echo "== kernel PKGBUILD with ${#SERIES[@]} hybrid patches, suffix -archvm"
rm -rf "${K:?}" "${LK:?}"; mkdir -p "$K" "$LK" "$OUT"
cp -a "$TOP/pkgbuilds/linux-hardened-custom/PKGBUILD" "$TOP/pkgbuilds/linux-hardened-custom/keys" "$K/"
sed -i "s/^pkgver=.*/pkgver=$KV.hardened1/; s/^pkgrel=.*/pkgrel=1/" "$K/PKGBUILD"
cp -a "$R/config.x86_64" "$R/linux-$KV.tar.xz" "$R/linux-$KV.tar.sign" \
  "$R/linux-hardened-v$KV-hardened1.patch" "$R/linux-hardened-v$KV-hardened1.patch.sig" "$K/"
NAMES=()
for p in "${SERIES[@]}"; do n=hybrid-$(echo "$p" | tr '/' '-'); cp "kernel-hybrid/patches/$p" "$K/$n"; NAMES+=("$n"); done
python3 - "$K/PKGBUILD" "${NAMES[@]}" <<'PY'
import sys
p, names = sys.argv[1], sys.argv[2:]
t = open(p).read()
src = "  ${url}/releases/download/${_srctag}/linux-hardened-${_srctag}.patch{,.sig}\n)"
assert t.count(src) == 1, "source array changed"
t = t.replace(src, src[:-1] + "".join("  %s\n" % n for n in names) + ")")
lv = '  echo "${pkgbase#linux}" > localversion.20-pkgname\n'
assert t.count(lv) == 1, "prepare() changed"
t = t.replace(lv, lv + '  echo "-archvm" > localversion.30-archvm\n')
old = "pkgdesc='Security-Hardened Linux (custom minimal laptop config)'"
assert t.count(old) == 1, "pkgdesc changed"
t = t.replace(old, "pkgdesc='Security-Hardened Linux (archvm: hybrid patches, QEMU/KVM guest config)'")
open(p, "w").write(t)
PY
chown -R 1000:1000 "$H"

echo "== sources and patched tree (makepkg -od)"
"${BU[@]}" hardarch-builder sh -c 'gpg --batch --quiet --import /build/archvm-kernel/linux-hardened-custom/keys/pgp/*.asc' 2>/dev/null
"${BU[@]}" -w /build/archvm-kernel/linux-hardened-custom hardarch-builder updpkgsums >/dev/null 2>&1
"${BU[@]}" -w /build/archvm-kernel/linux-hardened-custom hardarch-builder makepkg -od --noconfirm >$W/logs/archvm-kernel-prepare.log 2>&1 \
  || { tail -30 $W/logs/archvm-kernel-prepare.log; exit 1; }

echo "== config (kconfig/apply.sh archvm)"
rc=0
"${BU[@]}" -e KTREE=/build/archvm-kernel/linux-hardened-custom/src/linux-$KV hardarch-builder /build/kconfig/apply.sh archvm || rc=$?
cp $W/kconfig/generated/final-archvm.config "$TOP/kconfig/generated/final-archvm.config"
[ $rc = 0 ] || { echo "apply.sh archvm reported mismatches (see above)" >&2; exit 1; }
echo "modules left: $(grep -c '=m$' "$TOP/kconfig/generated/final-archvm.config")"
grep '=m$' "$TOP/kconfig/generated/final-archvm.config" || true
[ $CONFIG_ONLY = 1 ] && exit 0
cp $W/kconfig/generated/final-archvm.config "$K/config.x86_64"
chown 1000:1000 "$K/config.x86_64"
"${BU[@]}" -w /build/archvm-kernel/linux-hardened-custom hardarch-builder updpkgsums >/dev/null 2>&1

echo "== kernel build (makepkg, -j10)"
rm -rf "${K:?}/src" "${K:?}/pkg"
"${BU[@]}" -w /build/archvm-kernel/linux-hardened-custom -e MAKEFLAGS=-j10 hardarch-builder makepkg -s -f --noconfirm \
  >$W/logs/archvm-kernel.log 2>&1 || { tail -40 $W/logs/archvm-kernel.log; exit 1; }

echo "== LKRG against the archvm tree"
cp -a "$TOP/pkgbuilds/lkrg-linux-hardened-custom/." "$LK/"
[ -z "$LKRG_COMMIT" ] || sed -i "s/^_commit=.*/_commit=$LKRG_COMMIT/; s/^pkgver=.*/pkgver=1.0.1.r${LKRG_COMMIT:0:7}/; s/^pkgrel=.*/pkgrel=$LKRG_PKGREL/" "$LK/PKGBUILD"
chown -R 1000:1000 "$LK"
"${BU[@]}" -w /build/archvm-kernel/lkrg-linux-hardened-custom -e MAKEFLAGS=-j10 \
  -e HARDARCH_KSRC=/build/archvm-kernel/linux-hardened-custom/src/linux-$KV hardarch-builder makepkg -f --noconfirm \
  >$W/logs/archvm-kernel-lkrg.log 2>&1 || { tail -30 $W/logs/archvm-kernel-lkrg.log; exit 1; }

echo "== repo archvm"
mkdir -p "$W/pkgs/archvm-old"; cp -an "$OUT"/*.pkg.tar.zst "$W/pkgs/archvm-old/" 2>/dev/null || true   # keep the previous kernel and LKRG packages
rm -f "$OUT"/*.pkg.tar.zst "$OUT"/archvm.db* "$OUT"/archvm.files*
cp "$K"/*.pkg.tar.zst "$LK"/*.pkg.tar.zst "$OUT/"
chown -R 1000:1000 "$OUT"
"${BU[@]}" hardarch-builder bash -c 'cd /build/pkgs/archvm && repo-add -q archvm.db.tar.zst *.pkg.tar.zst'
ls -la "$OUT"
grep -E '^CONFIG_(SLAB_VIRTUAL|SECURITY_IPE|DM_VERITY|KFENCE|PAX[A-Z_]*|VIRTIO_NET|DRM_VIRTIO_GPU|USB_SUPPORT)=' "$K/src/linux-$KV/.config" || true
echo "kernel release: $(cat "$K/src/linux-$KV/version")"
