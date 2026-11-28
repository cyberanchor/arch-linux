#!/bin/bash
# SHSTK: options=(!buildflags) + its own safeflags: no -fcf-protection, and the x86-64 SHA1/SHA256 hardware-accel asm
# (libbb/hash_md5_sha*_x86-64*.S) has no .note.gnu.property. Proper fix, no forced link flag: add -fcf-protection=full to
# the busybox CFLAGS and switch the two *_HWACCEL asm options off (sha1sum/sha256sum in the initramfs are not
# performance critical). Everything is then plain C marked by the compiler.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_replace_once '-mtune=generic -Os -pipe -fno-strict-aliasing"' '-mtune=generic -Os -pipe -fno-strict-aliasing -fcf-protection=full"  # SHSTK(hardarch)'
shstk_after_match 'CONFIG_EXTRA_CFLAGS' \
"  sed -i 's/^CONFIG_SHA1_HWACCEL=y/# CONFIG_SHA1_HWACCEL is not set/; s/^CONFIG_SHA256_HWACCEL=y/# CONFIG_SHA256_HWACCEL is not set/' .config  # SHSTK(hardarch)
  ! grep -q 'HWACCEL=y' .config || { echo 'mkinitcpio-busybox: HWACCEL still on' >&2; exit 1; }  # SHSTK(hardarch)"
shstk_done || { echo "mkinitcpio-busybox.sh: edit failed" >&2; exit 1; }
