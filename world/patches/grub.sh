#!/bin/bash
# SHSTK: the PKGBUILD does `unset CFLAGS` (grub's own TARGET_CFLAGS must not see the makepkg flags), and configure then
# derives HOST_CFLAGS from the empty CFLAGS: the host utilities (grub-install, grub-mkimage, grub-editenv, grub-probe, ...:
# ordinary Linux processes) came out without -fcf-protection and without the SHSTK note.
#  1. HOST_CFLAGS=-fcf-protection=full for ./configure (all host utilities' own objects).
#  2. The bundled gnulib (grub-core/lib/gnulib/libgnu.a, linked into every utility) takes its flags from plain CFLAGS.
#     Passing CFLAGS to the top-level configure is not an option (it leaks into the 32-bit TARGET build: "-fcf-protection is
#     not compatible with this target"), and editing its generated Makefile does not survive (make re-runs config.status).
#     So build that directory first with CFLAGS on the make command line. One unmarked object in the link drops SHSTK/IBT
#     from the whole binary. Command-line make variables are exported to the recipes: if the first make in that directory
#     re-runs config.status (timestamps), a CFLAGS on its command line reaches ./configure --recheck and leaks into the
#     target build as well, so the Makefile is brought up to date first, without the variable.
# The target side (boot images and modules, TARGET_CFLAGS; not Linux processes) is untouched, see grub.shstk-allow.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
grep -q 'HOST_CFLAGS=-fcf-protection=full' PKGBUILD && exit 0
shstk_replace_once './configure PACKAGE_VERSION="${epoch}:${pkgver}-${pkgrel}" \' \
  './configure HOST_CFLAGS=-fcf-protection=full PACKAGE_VERSION="${epoch}:${pkgver}-${pkgrel}" \'
shstk_after_match 'echo "Run make for ${i} build..."' \
'    make -C grub-core/lib/gnulib Makefile  # SHSTK(hardarch)
    make -C grub-core/lib/gnulib CFLAGS=-fcf-protection=full  # SHSTK(hardarch)'
grep -q 'HOST_CFLAGS=-fcf-protection=full' PKGBUILD && shstk_done || { echo "grub.sh: edit failed" >&2; exit 1; }
