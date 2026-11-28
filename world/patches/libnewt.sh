#!/bin/bash
# pagure.io/newt/archive/<tag>/ answers HTTP 404 for every tag (generated archive endpoint broken); there is no byte-identical
# copy of that archive. Build from the official git instead, pinned to the commit tag r0-52-25 points to:
#   9b9e7e8936f51f83a7259c5f0a9b4ff909cbd39a  (lightweight tag, "0.52.25", 2025-03-10; the same id is served by pagure.io and
#   by the independent GitHub mirror mlichvar/newt under tags r0-52-25 and 0.52.25). `#commit=` makes makepkg fail if the id
#   is missing; the git commit id (SHA-1 over tree + history) is the integrity check, so the checksum is SKIP for this source.
# The archive tree == the git tree (autogen.sh is run in prepare() in both cases); only the directory name differs
# (git checkout dir = "newt" instead of "newt-r0-52-25"). pkgver stays 0.52.25.
set -euo pipefail
f=PKGBUILD
grep -q 'git+https://pagure.io/newt.git' "$f" && exit 0
grep -q '^source=("https://pagure.io/newt/archive/r\$_pkgver/newt-r\$_pkgver.tar.gz")' "$f" || { echo "libnewt.sh: source line changed, review" >&2; exit 1; }
grep -q '^pkgver=0.52.25$' "$f" || { echo "libnewt.sh: pkgver changed, review commit id" >&2; exit 1; }
sed -i 's|^source=(.*|source=("git+https://pagure.io/newt.git#commit=9b9e7e8936f51f83a7259c5f0a9b4ff909cbd39a")|' "$f"
sed -i "s|^b2sums=(.*|b2sums=('SKIP')|" "$f"
sed -i 's|newt-r\$_pkgver"|newt"|g' "$f"
sed -i 's|^makedepends=(|makedepends=(\n  git|' "$f"
grep -q 'commit=9b9e7e89' "$f" && ! grep -q 'newt-r' "$f" && grep -q "b2sums=('SKIP')" "$f" || { echo "libnewt.sh: edit failed" >&2; exit 1; }
