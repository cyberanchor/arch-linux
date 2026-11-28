#!/bin/bash
# git.gnu.org.ua (upstream's own host) answers HTTP 500 -> clone the same signed tag from the Savannah mirror.
# The tag signature is still checked against validpgpkeys.
set -euo pipefail
sed -i 's#git+https://git.gnu.org.ua/gdbm.git#git+https://git.savannah.gnu.org/git/gdbm.git#' PKGBUILD
grep -q git.savannah.gnu.org PKGBUILD
