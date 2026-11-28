#!/bin/bash
# Build the installed-system image (inside hardarch-builder, as root):
# pacstrap every package list into /build/work/rootfs, run customize.sh in
# the chroot, pack it as /build/work/rootfs.sfs. Usage: build-rootfs.sh [--no-selinux] [--repo NAME]
#   --repo NAME  (NAME = hardarch | hardarch-testfill) pacstrap ONLY from our signed repository
#                /srv/hardarch/repo/NAME (tools/repo-build.sh): no core/extra, SigLevel Required, only our key
#                trusted (builder keyring $W/NAME-gnupg and the target keyring). Output work/rootfs-NAME.sfs,
#                rootfs dir work/rootfs-NAME (the default image is left alone). Without --repo: old behaviour.
set -euo pipefail
W=/build/work; ROOT=$W/rootfs; LISTS=/build/packages
SEL=1; REPO=
while [ $# -gt 0 ]; do case $1 in
  --no-selinux) SEL=0 ;;
  --repo) REPO=$2; shift ;;
  *) echo "unknown option $1" >&2; exit 2 ;; esac; shift; done
SFS=$W/rootfs.sfs; PKGLIST=$W/rootfs-packages.txt
if [ -n "$REPO" ]; then
  ROOT=$W/rootfs-$REPO; SFS=$W/rootfs-$REPO.sfs; PKGLIST=$W/rootfs-$REPO-packages.txt
  RD=/build/repo/$REPO/x86_64; GNUPG=$W/$REPO-gnupg
  [ -f $RD/hardarch.db.sig ] || { echo "run tools/repo-build.sh first (signed $RD/hardarch.db missing)" >&2; exit 1; }
  FPR=$(gpg --show-keys --with-colons $RD/../hardarch-repo.asc | awk -F: '$1=="fpr"{print $10; exit}')
  # builder-side keyring that trusts only our repo key
  rm -rf $GNUPG; mkdir -p $GNUPG; chmod 700 $GNUPG
  pacman-key --gpgdir $GNUPG --init >/dev/null 2>&1
  pacman-key --gpgdir $GNUPG --add $RD/../hardarch-repo.asc >/dev/null 2>&1
  pacman-key --gpgdir $GNUPG --lsign-key $FPR >/dev/null 2>&1
  rm -rf $W/$REPO-cache; mkdir -p $W/$REPO-cache
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|$GNUPG|; s|@CACHEDIR@|$W/$REPO-cache|" /build/conf/pacman-pacstrap.conf.in > $W/pacman-rootfs.conf
else
  [ -f /build/repo/x86_64/hardarch.db ] || { echo "run make repo first" >&2; exit 1; }
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file:///build/repo/$arch\n' /etc/pacman.conf > $W/pacman-rootfs.conf
fi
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
# -G: no host keyring copy (own repo: the conf GPGDir verifies, the target gets its own keyring below)
PSFLAG="-K -c"; [ -n "$REPO" ] && PSFLAG=-G   # own repo: never the host package cache (stale/foreign-signed copies)
pacstrap -C $W/pacman-rootfs.conf $PSFLAG $ROOT "${P[@]}" > /build/logs/rootfs-pacstrap${REPO:+-$REPO}.log 2>&1 \
  || { tail -30 /build/logs/rootfs-pacstrap${REPO:+-$REPO}.log; exit 1; }
if [ -n "$REPO" ]; then
  # the installed system trusts only the hardarch repo key and has only [hardarch] (manual updates: docs/UPDATES.md)
  install -Dm644 /build/repo/$REPO/hardarch-repo.asc $ROOT/usr/share/hardarch/hardarch-repo.asc
  install -Dm644 /build/conf/pacman-target.conf $ROOT/etc/pacman.conf
  rm -rf $ROOT/etc/pacman.d/gnupg $ROOT/var/lib/pacman/sync/*; mkdir -p $ROOT/var/lib/hardarch-repo/x86_64
  arch-chroot $ROOT pacman-key --init >/dev/null 2>&1
  arch-chroot $ROOT pacman-key --add /usr/share/hardarch/hardarch-repo.asc >/dev/null 2>&1
  arch-chroot $ROOT pacman-key --lsign-key $FPR >/dev/null 2>&1
  [ "$(cat /build/repo/$REPO/MODE 2>/dev/null)" = testfill ] && \
    printf 'TEST-FILL IMAGE: packages not rebuilt by hardarch come unmodified from the Arch snapshot. Not for real use.\n' > $ROOT/usr/share/hardarch/TESTFILL
fi
cp /build/rootfs/customize.sh $ROOT/root/customize.sh
arch-chroot $ROOT /bin/bash /root/customize.sh $SEL > /build/logs/rootfs-customize${REPO:+-$REPO}.log 2>&1 \
  || { tail -40 /build/logs/rootfs-customize${REPO:+-$REPO}.log; exit 1; }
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
rm -f $SFS
mksquashfs $ROOT $SFS -comp zstd -Xcompression-level 15 -b 1M -processors 12 -noappend -quiet -xattrs
du -sh $ROOT $SFS
pacman -r $ROOT -Q > $PKGLIST; wc -l < $PKGLIST
