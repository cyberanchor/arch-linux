#!/bin/bash
# One full iteration: packages -> repo -> rootfs -> test disk -> desktop test.
# Usage: pipeline-iter.sh [permissive|enforcing] [--images]
set -e
MODE=${1:-permissive}
cd /opt/arch-linux
make sync
[ "${2:-}" = --images ] && make images
make config-pkg
podman exec -u builder -w /build/pkgbuilds/selinux-hardarch-local hardarch-selinux makepkg -f -d --noconfirm > /srv/hardarch/logs/pkg-selinux-hardarch-local.log 2>&1
tail -1 /srv/hardarch/logs/pkg-selinux-hardarch-local.log
find /srv/hardarch/repo/x86_64 -maxdepth 1 -name '*.pkg.tar.zst' -delete
make repo
find /srv/hardarch/repo/x86_64 -maxdepth 1 \( -name 'selinux-refpolicy-arch-*' -o -name 'base-selinux-*' -o -name 'base-devel-selinux-*' -o -name 'selinux-refpolicy-git-*' \) -delete
podman exec hardarch-builder bash -c 'cd /build/repo/x86_64 && rm -f hardarch.db* hardarch.files* && repo-add -q hardarch.db.tar.zst *.pkg.tar.zst'
make rootfs
make sysimg MODE=$MODE
make systest MODE=$MODE
