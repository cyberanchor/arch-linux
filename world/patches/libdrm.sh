#!/bin/bash
# The world build runs with !check, so makepkg does not install checkdepends; libdrm's meson needs cairo (a checkdepend)
# because install-test-programs=true builds modetest with cairo. Arch builds it with cairo present: add it to makedepends
# so the package comes out the same as Arch's.
set -euo pipefail
grep -q "^makedepends=(.*'cairo'" PKGBUILD && exit 0
grep -q "^makedepends=('python-docutils' 'meson')$" PKGBUILD || { echo "libdrm.sh: makedepends changed, review" >&2; exit 1; }
sed -i "s/^makedepends=('python-docutils' 'meson')$/makedepends=('python-docutils' 'meson' 'cairo')/" PKGBUILD
grep -q "^makedepends=(.*'cairo'" PKGBUILD
