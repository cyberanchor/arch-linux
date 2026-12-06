#!/bin/bash
# The PKGBUILD fetches the Fedora patches from the moving branch "rawhide" and pins sha512 sums. Fedora rewrote
# unzip-zipbomb-switch.patch on 2025-08-20 (commit 97c9106), so the pinned sum no longer matches and the makepkg validity check fails.
# The sum Arch pinned is that of the file at Fedora commit a6d716a (2021-12-13): fetch exactly that revision (immutable URL);
# the sha512 check stays on and is the integrity proof.
set -euo pipefail
grep -q 'a6d716afe05ebb723d223e397945aaa437f045bc' PKGBUILD && exit 0
sed -i 's#raw/rawhide/f/unzip-zipbomb-switch.patch#raw/a6d716afe05ebb723d223e397945aaa437f045bc/f/unzip-zipbomb-switch.patch#' PKGBUILD
grep -q 'a6d716afe05ebb723d223e397945aaa437f045bc' PKGBUILD
