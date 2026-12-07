#!/bin/bash
# Test ISOs with the hybrid kernel (kernel-hybrid/README.md): the release package set with the kernel and LKRG of
# /srv/hardarch/pkgs/hybrid (tools/hybrid-build.sh). Everything goes to directories of its own and never touches the
# release repo, rootfs or ISOs:
#   signed repo  /srv/hardarch/repo/hardarch-hybrid   (tools/repo-build.sh --kernel hybrid, same signing key)
#   rootfs       /srv/hardarch/hybrid/work/rootfs-hardarch-hybrid
#   ISOs         /srv/hardarch/hybrid/iso/hardarch-hybrid{,-test}-<date>-x86_64.iso (build-iso.sh names an ISO after its repo)
# Runs on the build host as root from /opt/arch-linux after `make hybrid`. Status lines on stdout.
set -euo pipefail
W=/srv/hardarch; H=$W/hybrid
[ -f $W/pkgs/hybrid/hybrid.db ] || { echo "run make hybrid first" >&2; exit 1; }
mkdir -p $H/work $H/logs $H/iso
chown 1000:1000 $H $H/work $H/logs $H/iso
step() { echo "$1 rc=$2 $(date -u +%F_%T)"; [ "$2" = 0 ] || exit 1; }
cd /opt/arch-linux
make sync >/dev/null; step sync $?
nice -n 10 tools/repo-build.sh --kernel hybrid > $H/logs/repo-build.log 2>&1; step repo $?
podman exec hardarch-builder env HW=/build/hybrid/work HL=/build/hybrid/logs HIMG=/build/work/images:/build/work/images-mon \
  nice -n 10 /build/rootfs/build-rootfs.sh --repo hardarch-hybrid > $H/logs/rootfs.log 2>&1; step rootfs $?
podman exec hardarch-builder env HW=/build/hybrid/work HL=/build/hybrid/logs HO=/build/hybrid/iso ISO_TEST=1 ISO_SUFFIX=-test \
  nice -n 10 /build/installer/build-iso.sh --repo hardarch-hybrid > $H/logs/iso-test.log 2>&1; step iso-test $?
podman exec hardarch-builder env HW=/build/hybrid/work HL=/build/hybrid/logs HO=/build/hybrid/iso \
  nice -n 10 /build/installer/build-iso.sh --repo hardarch-hybrid > $H/logs/iso.log 2>&1; step iso $?
(cd $H/iso && sha256sum *.iso > SHA256SUMS); step sha256 $?
grep -h linux-hardened-custom $W/hybrid/work/rootfs-hardarch-hybrid-packages.txt 2>/dev/null | head -3 || true
