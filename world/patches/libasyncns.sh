#!/bin/bash
# git.0pointer.net presents a certificate for another hostname (TLS verification must stay on). The PKGBUILD pins an exact
# commit (68cd5af, Lennart Poettering, "use O_CLOEXEC if available"): fetch it from the GitHub mirror Seafoam-Labs/libasyncns,
# which carries the full upstream history incl. that commit id. The git commit id (SHA-1 over tree+history) is the
# integrity check; makepkg's #commit= makes the build fail if the id is missing. The mirror's tags differ from upstream's
# (extra tag v0.8-r3, v0.8 not an ancestor), so `git describe` in pkgver() would give another version; pkgver() is
# derived from the pinned commit instead (same result as upstream: 0.8+r3+g68cd5af).
set -euo pipefail
grep -q 'Seafoam-Labs' PKGBUILD && exit 0
grep -q '^_commit=68cd5aff1467638c086f1bedcc750e34917168e4' PKGBUILD || { echo "libasyncns.sh: pinned commit changed, review" >&2; exit 1; }
sed -i 's#git+https://git.0pointer.net/clone/libasyncns.git#git+https://github.com/Seafoam-Labs/libasyncns.git#' PKGBUILD
sed -i 's#^  git describe --tags | sed .*#  echo "0.8+r3+g${_commit:0:7}"#' PKGBUILD
grep -q 'Seafoam-Labs' PKGBUILD && grep -q '0.8+r3+g\${_commit:0:7}' PKGBUILD
