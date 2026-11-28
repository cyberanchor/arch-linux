#!/bin/bash
# Clang kernel: wait for the running iteration, keep the GCC packages, build
# kernel + LKRG with LLVM=1 (kCFI, RANDSTRUCT_FULL, ThinLTO), boot test in QEMU.
set -e
cd /opt/arch-linux
while tmux has-session -t pipe 2>/dev/null && ! grep -q '^EXIT=' /srv/hardarch/logs/pipeline-iter.log; do sleep 30; done
mkdir -p /srv/hardarch/pkgs/gcc /srv/hardarch/pkgs/clang
cp -f pkgbuilds/linux-hardened-custom/linux-hardened-custom-7*.pkg.tar.zst /srv/hardarch/pkgs/gcc/ 2>/dev/null || cp -f /srv/hardarch/pkgbuilds/linux-hardened-custom/linux-hardened-custom-7*.pkg.tar.zst /srv/hardarch/pkgs/gcc/
cp -f /srv/hardarch/pkgbuilds/lkrg-linux-hardened-custom/lkrg-*.pkg.tar.zst /srv/hardarch/pkgs/gcc/
podman update --memory 12g --memory-swap 12g hardarch-builder >/dev/null
make kernel VARIANT=clang
make lkrg VARIANT=clang
cp -f /srv/hardarch/pkgbuilds/linux-hardened-custom/linux-hardened-custom-7*.pkg.tar.zst /srv/hardarch/pkgbuilds/lkrg-linux-hardened-custom/lkrg-*.pkg.tar.zst /srv/hardarch/pkgs/clang/
podman update --memory 9g --memory-swap 9g hardarch-builder >/dev/null
make config-pkg
make testimg VARIANT=clang
make test VARIANT=clang
K=/srv/hardarch/pkgbuilds/linux-hardened-custom/src/linux-7.3.6
grep -E '^CONFIG_(CFI|RANDSTRUCT_FULL|LTO_CLANG_THIN|CC_IS_CLANG|DEBUG_INFO_BTF)=' $K/.config
