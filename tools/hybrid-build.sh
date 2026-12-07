#!/bin/bash
# Experimental "hybrid" kernel: the release PKGBUILD (pkgbuilds/linux-hardened-custom) plus the patch series listed in
# kernel-hybrid/series (applied after the linux-hardened patch) plus kconfig/50-hybrid.config, and LKRG built against it.
# Same package names as the release; the kernel release string gets "-hybrid". The packages go to /srv/hardarch/pkgs/hybrid,
# a pacman repo "hybrid" of their own, never into the release repos. `make testimg VARIANT=hybrid` installs from it first.
# Runs on the build host as root from /opt/arch-linux (make hybrid). Log: /srv/hardarch/logs/hybrid-build.log
set -euo pipefail
TOP=/opt/arch-linux; W=/srv/hardarch; H=$W/hybrid; OUT=$W/pkgs/hybrid
K=$H/linux-hardened-custom; LK=$H/lkrg-linux-hardened-custom
BU=(podman exec -u builder)
cd $TOP
mapfile -t SERIES < <(grep -vE '^\s*(#|$)' kernel-hybrid/series)
for p in "${SERIES[@]}"; do [ -f "kernel-hybrid/patches/$p" ] || { echo "missing kernel-hybrid/patches/$p" >&2; exit 1; }; done
make sync >/dev/null

echo "== kernel PKGBUILD with ${#SERIES[@]} hybrid patches"
rm -rf "${K:?}" "${LK:?}"; mkdir -p $K $LK $OUT
R=$W/pkgbuilds/linux-hardened-custom
cp -a $R/PKGBUILD $R/keys $R/config.x86_64 $K/      # release config as a start; replaced by apply.sh hybrid below
# the sources the release build already downloaded and verified: no second download
cp -a $R/linux-7.3.6.tar.xz $R/linux-7.3.6.tar.sign $R/linux-hardened-v7.3.6-hardened1.patch $R/linux-hardened-v7.3.6-hardened1.patch.sig $K/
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
t = t.replace(lv, lv + '  echo "-hybrid" > localversion.30-hybrid\n')
t = t.replace("pkgdesc='Security-Hardened Linux (custom minimal laptop config)'",
              "pkgdesc='Security-Hardened Linux (custom minimal laptop config; hybrid: experimental patches)'")
open(p, "w").write(t)
PY
chown -R 1000:1000 $H

echo "== sources and patched tree (makepkg -od)"
# the PGP keys of validpgpkeys (kept in the repo) into the builder keyring: a recreated container starts with an empty one
"${BU[@]}" hardarch-builder sh -c 'gpg --batch --quiet --import /build/hybrid/linux-hardened-custom/keys/pgp/*.asc' 2>/dev/null
"${BU[@]}" -w /build/hybrid/linux-hardened-custom hardarch-builder updpkgsums >/dev/null 2>&1
"${BU[@]}" -w /build/hybrid/linux-hardened-custom hardarch-builder makepkg -od --noconfirm >$W/logs/hybrid-prepare.log 2>&1 \
  || { tail -30 $W/logs/hybrid-prepare.log; exit 1; }

echo "== config (kconfig/apply.sh hybrid)"
"${BU[@]}" -e KTREE=/build/hybrid/linux-hardened-custom/src/linux-7.3.6 hardarch-builder /build/kconfig/apply.sh hybrid
cp $W/kconfig/generated/final-hybrid.config $K/config.x86_64
cp $W/kconfig/generated/final-hybrid.config $TOP/kconfig/generated/final-hybrid.config
chown 1000:1000 $K/config.x86_64
"${BU[@]}" -w /build/hybrid/linux-hardened-custom hardarch-builder updpkgsums >/dev/null 2>&1

echo "== kernel build (makepkg, -j10)"
# fresh tree: makepkg extracts over an existing src/ and the patches that create files then fail (as `make kernel` does)
rm -rf "${K:?}/src" "${K:?}/pkg"
"${BU[@]}" -w /build/hybrid/linux-hardened-custom -e MAKEFLAGS=-j10 hardarch-builder makepkg -s -f --noconfirm \
  >$W/logs/hybrid-kernel.log 2>&1 || { tail -40 $W/logs/hybrid-kernel.log; exit 1; }

echo "== LKRG against the hybrid tree"
cp -a $TOP/pkgbuilds/lkrg-linux-hardened-custom/. $LK/
chown -R 1000:1000 $LK
"${BU[@]}" -w /build/hybrid/lkrg-linux-hardened-custom -e MAKEFLAGS=-j10 \
  -e HARDARCH_KSRC=/build/hybrid/linux-hardened-custom/src/linux-7.3.6 hardarch-builder makepkg -f --noconfirm \
  >$W/logs/hybrid-lkrg.log 2>&1 || { tail -30 $W/logs/hybrid-lkrg.log; exit 1; }

echo "== repo hybrid"
rm -f $OUT/*.pkg.tar.zst $OUT/hybrid.db* $OUT/hybrid.files*
cp $K/*.pkg.tar.zst $LK/*.pkg.tar.zst $OUT/
chown -R 1000:1000 $OUT
"${BU[@]}" hardarch-builder bash -c 'cd /build/pkgs/hybrid && repo-add -q hybrid.db.tar.zst *.pkg.tar.zst'
ls -la $OUT
grep -E '^CONFIG_(SLAB_VIRTUAL|SECURITY_IPE|DM_VERITY|KFENCE|PAX[A-Z_]*)=' $K/src/linux-7.3.6/.config || true
echo "kernel release: $(cat $K/src/linux-7.3.6/version)"
