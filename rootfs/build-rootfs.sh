#!/bin/bash
# Build the system image of hardarch (inside hardarch-builder, as root): the FULL system, used both as the live system on the
# ISO and as the source of the installer.
# pacstrap every package list into $HW/rootfs, run customize.sh in the chroot, preload the container images into a read-only
# containers/storage tree (usr/share/hardarch/containers.sfs), label the whole tree for SELinux (the labels travel as squashfs
# xattrs: the live overlay root and the installer copy get them as they are), pack it as $HW/rootfs.sfs.
# Usage: build-rootfs.sh [--no-selinux] [--repo NAME]
#   --repo NAME  (NAME = hardarch | hardarch-testfill) pacstrap ONLY from our signed repository
#                $HR/NAME (tools/repo-build.sh): no core/extra, SigLevel Required, only our key
#                trusted (builder keyring $HW/NAME-gnupg and the target keyring). Output work/rootfs-NAME.sfs,
#                rootfs dir work/rootfs-NAME (the default image is left alone). Without --repo: old behaviour.
# Environment (defaults = the shared work area; the live branch builds in its own directories):
#   HB source tree (conf packages rootfs overlay)  HW work dir  HR repo root  HL log dir
#   HIMG container image archive directories, colon separated (default $HW/images:$HW/images-mon)
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}
HIMG=${HIMG:-$HW/images:$HW/images-mon}
W=${HW:?}; ROOT=$W/rootfs; LISTS=$HB/packages
SEL=1; REPO=
while [ $# -gt 0 ]; do case $1 in
  --no-selinux) SEL=0 ;;
  --repo) REPO=$2; shift ;;
  *) echo "unknown option $1" >&2; exit 2 ;; esac; shift; done
SFS=$W/rootfs.sfs; PKGLIST=$W/rootfs-packages.txt
if [ -n "$REPO" ]; then
  ROOT=$W/rootfs-$REPO; SFS=$W/rootfs-$REPO.sfs; PKGLIST=$W/rootfs-$REPO-packages.txt
  RD=$HR/$REPO/x86_64; GNUPG=$W/$REPO-gnupg
  [ -f $RD/hardarch.db.sig ] || { echo "run tools/repo-build.sh first (signed $RD/hardarch.db missing)" >&2; exit 1; }
  FPR=$(gpg --show-keys --with-colons $RD/../hardarch-repo.asc | awk -F: '$1=="fpr"{print $10; exit}')
  # builder-side keyring that trusts only our repo key
  rm -rf "${GNUPG:?}"; mkdir -p $GNUPG; chmod 700 $GNUPG
  pacman-key --gpgdir $GNUPG --init >/dev/null 2>&1
  pacman-key --gpgdir $GNUPG --add $RD/../hardarch-repo.asc >/dev/null 2>&1
  pacman-key --gpgdir $GNUPG --lsign-key $FPR >/dev/null 2>&1
  rm -rf "${W:?}/${REPO:?}-cache"; mkdir -p $W/$REPO-cache
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|$GNUPG|; s|@CACHEDIR@|$W/$REPO-cache|" $HB/conf/pacman-pacstrap.conf.in > $W/pacman-rootfs.conf
else
  [ -f $HR/x86_64/hardarch.db ] || { echo "run make repo first" >&2; exit 1; }
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file://'$HR'/$arch\n' /etc/pacman.conf > $W/pacman-rootfs.conf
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
rm -rf "${ROOT:?}"; mkdir -p $ROOT
cleanup() { gpgconf --homedir $ROOT/etc/pacman.d/gnupg --kill all 2>/dev/null || true; for m in $(grep " $ROOT" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" || true; done; }
trap cleanup EXIT
# The relabel hook of selinux-alpm-hook exits at once when SELinux is disabled (the build host kernel) without reading the list of
# target files from its stdin; with a big transaction pacman then gets EPIPE and pacstrap fails ("unable to write to pipe"). The
# image is labelled by setfiles below anyway: the hook is not extracted by pacstrap and put into the image afterwards.
RELABEL_HOOK=usr/share/libalpm/hooks/zzz-relabel-selinux.hook
sed -i "/^\[options\]/a NoExtract = $RELABEL_HOOK" $W/pacman-rootfs.conf
echo "pacstrap ${#P[@]} packages (selinux=$SEL)"
# -G: no host keyring copy (own repo: the conf GPGDir verifies, the target gets its own keyring below)
PSFLAG="-K -c"; [ -n "$REPO" ] && PSFLAG=-G   # own repo: never the host package cache (stale/foreign-signed copies)
pacstrap -C $W/pacman-rootfs.conf $PSFLAG $ROOT "${P[@]}" > $HL/rootfs-pacstrap${REPO:+-$REPO}.log 2>&1 \
  || { tail -30 $HL/rootfs-pacstrap${REPO:+-$REPO}.log; exit 1; }
if [ -n "$REPO" ]; then
  # the installed system trusts only the hardarch repo key and has only [hardarch] (manual updates: docs/UPDATES.md)
  install -Dm644 $HR/$REPO/hardarch-repo.asc $ROOT/usr/share/hardarch/hardarch-repo.asc
  install -Dm644 $HB/conf/pacman-target.conf $ROOT/etc/pacman.conf
  rm -rf "${ROOT:?}/etc/pacman.d/gnupg" "${ROOT:?}"/var/lib/pacman/sync/*; mkdir -p $ROOT/var/lib/hardarch-repo/x86_64
  arch-chroot $ROOT pacman-key --init >/dev/null 2>&1
  arch-chroot $ROOT pacman-key --add /usr/share/hardarch/hardarch-repo.asc >/dev/null 2>&1
  arch-chroot $ROOT pacman-key --lsign-key $FPR >/dev/null 2>&1
  [ "$(cat $HR/$REPO/MODE 2>/dev/null)" = testfill ] && \
    printf 'TEST-FILL IMAGE: packages not rebuilt by hardarch come unmodified from the Arch snapshot. Not for real use.\n' > $ROOT/usr/share/hardarch/TESTFILL
fi
hookpkg=$(ls ${RD:-$HR}/selinux-alpm-hook-*.pkg.tar.zst 2>/dev/null | tail -1)
[ -z "$hookpkg" ] || bsdtar -xpf "$hookpkg" -C $ROOT $RELABEL_HOOK
cp $HB/rootfs/customize.sh $ROOT/root/customize.sh
arch-chroot $ROOT /bin/bash /root/customize.sh $SEL > $HL/rootfs-customize${REPO:+-$REPO}.log 2>&1 \
  || { tail -40 $HL/rootfs-customize${REPO:+-$REPO}.log; exit 1; }
rm -f $ROOT/root/customize.sh
cleanup; trap - EXIT

# files of overlay/rootfs that the hardarch-config package of the repo does not carry yet
{ grep -vE '^\s*(#|$)' $HB/rootfs/overlay-patch.list || true; } | while read -r mode path; do
  install -D -m "$mode" -o root -g root "$HB/overlay/rootfs/$path" "$ROOT/$path"
done
mkdir -p -m 0755 $ROOT/var/lib/hardarch/imagestore $ROOT/usr/share/hardarch/images

# Container images: preloaded at build time into a read-only containers/storage tree that is packed as
# usr/share/hardarch/containers.sfs and mounted at /var/lib/hardarch/imagestore (podman additionalimagestores,
# etc/containers/storage.conf.d). Loaded by the builder's podman (the same version as the image's, 6.x) with the KERNEL overlay
# graph driver (no fuse-overlayfs mount program: it would mark the store and write other opaque/whiteout xattrs). Why a store
# of its own and not one inside the root: a live root is an overlayfs, and the overlay layers (with their whiteout files) of a
# store on it would be seen through that overlay; a separate squashfs is mounted as it is.
IS=$W/imagestore${REPO:+-$REPO}
rm -rf "${IS:?}"; mkdir -p $IS/storage $IS/run $IS/tmp
printf '[storage]\ndriver = "overlay"\n' > $IS/storage.conf
# --tmpdir: libpod keeps its runtime state, with the boot ID it checks, in the store wiped above. The default (/run/libpod
# of the long-lived builder container) outlives a reboot of the build host, and podman then refuses every command
# ("current system boot ID differs from cached boot ID", KI-RC3-003).
PM() { CONTAINERS_STORAGE_CONF=$IS/storage.conf podman --root $IS/storage --runroot $IS/run --tmpdir $IS/tmp --storage-driver overlay "$@"; }
n=0; IFS=: read -ra IDIRS <<< "$HIMG"
: > $HL/rootfs-images${REPO:+-$REPO}.log
for d in "${IDIRS[@]}"; do for a in "$d"/*.tar; do
  [ -f "$a" ] || continue
  PM load -q -i "$a" >> $HL/rootfs-images${REPO:+-$REPO}.log 2>&1 \
    || { tail -20 $HL/rootfs-images${REPO:+-$REPO}.log; echo "podman load $a failed" >&2; exit 1; }
  n=$((n+1))
done; done
echo "preloaded $n image archives"
PM images --format '{{.Repository}}:{{.Tag}} {{.ID}}' | tee $W/imagestore${REPO:+-$REPO}.txt
[ "$(cat $IS/storage/overlay/.has-mount-program 2>/dev/null || echo false)" = false ] || { echo "the store was written with a mount program" >&2; exit 1; }
trap cleanup EXIT
if [ $SEL = 1 ]; then
  # standard labels of a graph root (container_ro_file_t for layers, container_var_lib_t for the rest), as if it sat at /var/lib/containers/storage
  mkdir -p $ROOT/var/lib/containers/storage
  mount --bind $IS/storage $ROOT/var/lib/containers/storage
  arch-chroot $ROOT setfiles -F /etc/selinux/hardarch/contexts/files/file_contexts /var/lib/containers/storage > $HL/rootfs-imagestore-setfiles${REPO:+-$REPO}.log 2>&1 \
    || { tail -5 $HL/rootfs-imagestore-setfiles${REPO:+-$REPO}.log; echo "labelling the image store failed" >&2; exit 1; }
fi
cleanup; trap - EXIT
rm -rf "${ROOT:?}/mnt/images"
# only the parts of the store that hold images (the libpod state and run files are not needed)
rm -rf "${IS:?}"/storage/{libpod,db.sql,overlay-containers,volumes,tmp,defaultNetwork}
ls -A $IS/storage
rm -f $ROOT/usr/share/hardarch/containers.sfs
mksquashfs $IS/storage $ROOT/usr/share/hardarch/containers.sfs -comp zstd -Xcompression-level 15 -b 256K -processors 8 -noappend -quiet -xattrs
ls -la $ROOT/usr/share/hardarch/containers.sfs
printf 'nameserver 127.0.0.1\noptions edns0 trust-ad\n' > $ROOT/etc/resolv.conf
rm -rf "${ROOT:?}"/var/cache/pacman/pkg/* "${ROOT:?}"/var/log/pacman.log "${ROOT:?}"/etc/machine-id "${ROOT:?}"/var/lib/systemd/random-seed
: > $ROOT/etc/machine-id

# SELinux labels of the whole image (as xattrs in the squashfs): the live root and the installer copy start labelled.
# The installer relabels the target anyway; here it makes the live system boot enforcing without a relabel pass.
if [ $SEL = 1 ]; then
  trap cleanup EXIT
  arch-chroot $ROOT setfiles -F /etc/selinux/hardarch/contexts/files/file_contexts / > $HL/rootfs-setfiles${REPO:+-$REPO}.log 2>&1 \
    || { tail -5 $HL/rootfs-setfiles${REPO:+-$REPO}.log; echo "labelling the image failed" >&2; exit 1; }
  # arch-chroot bind-mounts the builder's resolv.conf, so label the real one from outside
  setfattr -n security.selinux -v system_u:object_r:net_conf_t:s0 $ROOT/etc/resolv.conf
  cleanup; trap - EXIT
fi
rm -f $SFS
mksquashfs $ROOT $SFS -comp zstd -Xcompression-level 15 -b 1M -processors 12 -noappend -quiet -xattrs
du -sh $ROOT $SFS
pacman -r $ROOT -Q > $PKGLIST; wc -l < $PKGLIST
