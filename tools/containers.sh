#!/bin/bash
# Create (or recreate with --force) the two build containers.
#  hardarch-builder : kernel, LKRG, images, ISO (privileged: loop devices, mounts)
#  hardarch-selinux : SELinux userland (replaces pam/systemd/coreutils inside it)
set -euo pipefail
[ "${1:-}" = --force ] && podman rm -f hardarch-builder hardarch-selinux >/dev/null 2>&1 || true
IMG=docker.io/library/archlinux:latest
setup() { # name
  podman exec "$1" bash -c '
    sed -i "s/^#ParallelDownloads.*/ParallelDownloads = 8/" /etc/pacman.conf
    pacman-key --init >/dev/null 2>&1; pacman-key --populate archlinux >/dev/null 2>&1
    id builder >/dev/null 2>&1 || useradd -m -u 1000 builder
    echo "builder ALL=(ALL) NOPASSWD: ALL" > /etc/sudoers.d/builder
    mkdir -p /etc/makepkg.conf.d && cp /build/conf/makepkg-hardening.conf /etc/makepkg.conf.d/hardening.conf'
}
if ! podman container exists hardarch-builder; then
  podman run -d --init --name hardarch-builder --privileged --memory 12g --cpus 10 --hostname builder \
    -v /srv/hardarch:/build -v /dev:/dev $IMG sleep infinity
  setup hardarch-builder
  podman exec hardarch-builder pacman -Syu --noconfirm --needed base-devel archiso devtools git dialog \
    squashfs-tools libisoburn grub cryptsetup arch-install-scripts pacman-contrib bc cpio python pahole \
    clang llvm lld podman fuse-overlayfs minisign
  # podman inside the (overlay) builder container needs fuse-overlayfs
  podman exec hardarch-builder sh -c 'printf "[storage]\ndriver = \"overlay\"\n[storage.options.overlay]\nmount_program = \"/usr/bin/fuse-overlayfs\"\n" > /etc/containers/storage.conf'
fi
if ! podman container exists hardarch-selinux; then
  podman run -d --init --name hardarch-selinux --memory 10g --cpus 2 --hostname selinux-builder \
    -v /srv/hardarch:/build $IMG sleep infinity
  setup hardarch-selinux
  podman exec hardarch-selinux pacman -Syu --noconfirm --needed base-devel git pacman-contrib
fi
podman ps --filter name=hardarch --format '{{.Names}}  {{.Status}}'
