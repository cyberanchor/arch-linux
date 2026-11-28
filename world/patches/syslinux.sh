#!/bin/bash
# The world image has no [multilib] repo: lib32-glibc (makedepends, only needed for the 32-bit EFI loader efi32) cannot be
# installed. hardarch targets x86_64 (UEFI x64 + BIOS): build `bios efi64` only, drop efi32 and lib32-glibc.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
grep -q "^_targets='bios efi64'" PKGBUILD && exit 0
shstk_delete_line 'makedepends_x86_64=(lib32-glibc) # efi32 needs it'
shstk_replace_once "_targets='bios efi64 efi32'" "_targets='bios efi64'"
grep -q "^_targets='bios efi64'" PKGBUILD || { echo "syslinux.sh: edit failed" >&2; exit 1; }
# SHSTK: !buildflags => the host tools (syslinux, extlinux, isohybrid, gethostip, memdiskfind: ordinary Linux processes)
# get no -fcf-protection. Add it to those four Makefiles only (linux, extlinux, mtools = /usr/bin/syslinux, utils); the boot code (bios/efi payloads) is freestanding and
# must keep its own flags (see syslinux.shstk-allow).
grep -q 'SHSTK(hardarch)' PKGBUILD || shstk_after_match '  truncate --size 0 mk/devel.mk' \
"  sed -i 's/^\\(CFLAGS[[:space:]]*=\\)/\\1 -fcf-protection=full/' linux/Makefile extlinux/Makefile mtools/Makefile utils/Makefile  # SHSTK(hardarch)
  [ \"\$(grep -l 'fcf-protection=full' linux/Makefile extlinux/Makefile mtools/Makefile utils/Makefile | wc -l)\" = 4 ] || { echo 'syslinux: host Makefile CFLAGS anchor missing' >&2; exit 1; }  # SHSTK(hardarch)"
grep -q 'SHSTK(hardarch)' PKGBUILD || { echo "syslinux.sh: shstk edit failed" >&2; exit 1; }
