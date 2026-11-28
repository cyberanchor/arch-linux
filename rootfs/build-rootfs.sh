#!/bin/bash
# Build the installed-system image (inside hardarch-builder, as root):
# pacstrap every package list into /build/work/rootfs, run customize.sh in
# the chroot, pack it as /build/work/rootfs.sfs. Usage: build-rootfs.sh [--no-selinux]
set -euo pipefail
W=/build/work; ROOT=$W/rootfs; LISTS=/build/packages
SEL=1; [ "${1:-}" = --no-selinux ] && SEL=0
[ -f /build/repo/x86_64/hardarch.db ] || { echo "run make repo first" >&2; exit 1; }
sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file:///build/repo/$arch\n' /etc/pacman.conf > $W/pacman-rootfs.conf
pkgs() { grep -hvE '^\s*(#|$)' "$@" | awk '{print $1}' | sort -u; }
lists=("$LISTS/base.txt" "$LISTS/security.txt" "$LISTS/network.txt" "$LISTS/virt.txt" "$LISTS/desktop.txt")
[ $SEL = 1 ] && lists+=("$LISTS/selinux.txt")
mapfile -t P < <(pkgs "${lists[@]}")
if [ $SEL = 1 ]; then
  # names replaced by *-selinux packages must not be requested directly (conflicts)
  rep='^(pam|pambase|coreutils|findutils|iproute2|logrotate|openssh|psmisc|shadow|sudo|util-linux|systemd|dbus|dbus-broker)$'
  mapfile -t P < <(printf '%s\n' "${P[@]}" | grep -vE "$rep")
else
  mapfile -t P < <(printf '%s\n' "${P[@]}" | sed 's/^libvirt-selinux$/libvirt/; /^aide$/d')
fi
if mountpoint -q $ROOT; then umount -R $ROOT; fi
rm -rf $ROOT; mkdir -p $ROOT
cleanup() { gpgconf --homedir $ROOT/etc/pacman.d/gnupg --kill all 2>/dev/null || true; for m in $(grep " $ROOT" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" || true; done; }
trap cleanup EXIT
echo "pacstrap ${#P[@]} packages (selinux=$SEL)"
pacstrap -C $W/pacman-rootfs.conf -K -c $ROOT "${P[@]}" > /build/logs/rootfs-pacstrap.log 2>&1 \
  || { tail -30 /build/logs/rootfs-pacstrap.log; exit 1; }
cp /build/rootfs/customize.sh $ROOT/root/customize.sh
arch-chroot $ROOT /bin/bash /root/customize.sh $SEL > /build/logs/rootfs-customize.log 2>&1 \
  || { tail -40 /build/logs/rootfs-customize.log; exit 1; }
rm -f $ROOT/root/customize.sh
cleanup; trap - EXIT
# container images go in as OCI archives and are loaded on first boot by
# hardarch-images.service (loading into a podman store from the build host would
# record the build path as the store's static dir)
install -d -m 0755 $ROOT/usr/share/hardarch/images
cp /build/work/images/*.tar $ROOT/usr/share/hardarch/images/
# monitoring stack (Grafana, Loki, Alloy, Prometheus, node-exporter, Suricata): containers/monitoring/build.sh
cp /build/work/images-mon/*.tar $ROOT/usr/share/hardarch/images/
printf 'nameserver 127.0.0.1\noptions edns0 trust-ad\n' > $ROOT/etc/resolv.conf
cleanup; trap - EXIT
rm -rf $ROOT/var/cache/pacman/pkg/* $ROOT/var/log/pacman.log $ROOT/etc/machine-id $ROOT/var/lib/systemd/random-seed
: > $ROOT/etc/machine-id
rm -f $W/rootfs.sfs
mksquashfs $ROOT $W/rootfs.sfs -comp zstd -Xcompression-level 15 -b 1M -processors 12 -noappend -quiet -xattrs
du -sh $ROOT $W/rootfs.sfs
pacman -r $ROOT -Q > $W/rootfs-packages.txt; wc -l < $W/rootfs-packages.txt
