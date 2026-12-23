#!/bin/bash
# The world snapshot has no linux/rose.h. Disable only the optional ROSE
# packet radio address and hardware families in net-tools 2.10.
set -eu
grep -q '^pkgver=2\.10$' PKGBUILD || exit 0
grep -q 'archvm-no-rose' PKGBUILD && exit 0
if grep -q '^prepare()' PKGBUILD; then
    echo "net-tools: review existing prepare() before adding ROSE workaround" >&2
    exit 1
fi
cat >> PKGBUILD <<'PATCH'

prepare() {
  # archvm-no-rose
  cd "$pkgname-$pkgver"
  if [[ ! -e /usr/include/linux/rose.h ]]; then
    sed -i -E 's/(HAVE_(AF|HW)ROSE) y$/\1 n/' config.in
    grep -q 'HAVE_AFROSE n$' config.in && grep -q 'HAVE_HWROSE n$' config.in
  fi
}
PATCH
