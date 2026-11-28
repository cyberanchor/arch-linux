#!/bin/bash
# git.0pointer.net presents a certificate for another hostname (TLS verification must stay on). The PKGBUILD pins an exact
# commit (c0620e4, Michael Meeks, "gtk: Don't assume all GdkDisplays are GdkX11Displays"): fetch it from the GitHub mirror
# Seafoam-Labs/libcanberra, which carries that commit id and the upstream tags (git describe -> v0.30-2-gc0620e4, same
# pkgver). The git commit id is the integrity check; makepkg's #commit= fails if the id is missing.
set -euo pipefail
grep -q 'Seafoam-Labs' PKGBUILD && exit 0
grep -q '^_commit=c0620e432650e81062c1967cc669829dbd29b310' PKGBUILD || { echo "libcanberra.sh: pinned commit changed, review" >&2; exit 1; }
sed -i 's#git+https://git.0pointer.net/clone/libcanberra.git#git+https://github.com/Seafoam-Labs/libcanberra.git#' PKGBUILD
grep -q 'Seafoam-Labs' PKGBUILD
