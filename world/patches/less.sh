#!/bin/bash
# www.greenwoodsoftware.com is unreachable (TCP connect timeout, ~37 min lost per attempt). The tarball is pre-seeded into
# SRCDEST from the NetBSD distfiles mirror, byte-identical (b2sum pinned by Arch, re-checked by makepkg). The detached .sig
# exists only on greenwoodsoftware.com, so it is dropped here; integrity rests on Arch's b2sum (Arch verified the signature
# when it pinned that hash).
set -euo pipefail
grep -q 'greenwoodsoftware.com/$pkgname/$pkgname-$pkgver.sig' PKGBUILD || exit 0
[ -s "${SRCDEST:-/srcdest}/less-710.tar.gz" ] || { echo "less.sh: less-710.tar.gz not pre-seeded in SRCDEST" >&2; exit 1; }
sed -i '/^  \$pkgname-\$pkgver.tar.gz.sig::https:\/\/www.greenwoodsoftware.com\/\$pkgname\/\$pkgname-\$pkgver.sig$/d' PKGBUILD
sed -i '/^b2sums=(/,/)/{/^        .SKIP.)$/d}' PKGBUILD
sed -i "/^b2sums=('[0-9a-f]\{128\}'$/s/\$/)/" PKGBUILD
sed -i 's/^validpgpkeys=/#validpgpkeys=/' PKGBUILD
! grep -q '\.sig' PKGBUILD
bash -n PKGBUILD
