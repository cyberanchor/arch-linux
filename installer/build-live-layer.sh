#!/bin/bash
# Build the live-only layer of the ISO from the system image directory (inside hardarch-builder, root).
# The live layer is what the live session has and the installed system must NOT have:
#   the user "live" (staff_u, password "live", LightDM autologin), volatile journald, live fstab (tmpfs), the installer and its
#   tools (dialog, gptfdisk, arch-install-scripts), the install target. It is captured as the upper directory of an overlayfs
#   whose lower layer is the system image directory: every command below runs in a chroot of that overlay, so the result is
#   exactly the difference to the image (including whiteouts), packed as live.sfs and stacked over airootfs.sfs at boot.
# The initramfs of the medium is built here too (the live hook needs the kernel modules of the image).
# Usage: build-live-layer.sh [--repo NAME]       Output: $HW/live[-NAME]/out/{live.sfs,initramfs-*.img,vmlinuz-*}
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}
REPO=; [ "${1:-}" = --repo ] && REPO=$2
ROOT=$HW/rootfs${REPO:+-$REPO}; WK=$HW/live${REPO:+-$REPO}; M=$WK/merged; U=$WK/upper
KNAME=linux-hardened-custom
[ -f $ROOT/usr/lib/hardarch/cmdline ] || { echo "system image directory $ROOT missing: run rootfs/build-rootfs.sh first" >&2; exit 1; }
KVER=$(ls $ROOT/usr/lib/modules | grep hardened-custom | head -1)
[ -n "$KVER" ] || { echo "no kernel in $ROOT" >&2; exit 1; }
cleanup() { for m in $(grep -E " ($M|$ROOT/mnt/live)" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" || true; done; }
trap cleanup EXIT
cleanup
rm -rf "${WK:?}"; mkdir -p $WK/{upper,work,merged,out}
mount -t overlay overlay -o lowerdir=$ROOT,upperdir=$U,workdir=$WK/work,metacopy=off,redirect_dir=off,index=off,xino=off,nfs_export=off $M

echo "== live-only packages (signature-checked, extracted into the layer, not in the pacman database)"
RD=$HR/${REPO:-hardarch}/x86_64
GNUPG=$HW/${REPO:-hardarch}-gnupg
for p in $(grep -vE '^\s*(#|$)' $HB/installer/live-packages.txt | awk '{print $1}'); do
  f=$(ls $RD/$p-[0-9]*.pkg.tar.zst 2>/dev/null | grep -E "/$p-[0-9][^/]*\.pkg\.tar\.zst$" | sort -V | tail -1)
  [ -n "$f" ] || { echo "package $p not in $RD" >&2; exit 1; }
  gpg --homedir $GNUPG --verify "$f.sig" "$f" 2>&1 | grep -E 'Good signature' || { echo "BAD or missing signature on $f" >&2; exit 1; }
  # files only: the directory entries of a package carry the builder's owner/mode and must not change /usr, /usr/bin, ...
  bsdtar -tf "$f" | grep -vE '/$|^\.[A-Z]' > $WK/pkg-files.txt
  bsdtar -xpf "$f" -C $M -T $WK/pkg-files.txt
  echo "  $(basename $f)"
done

echo "== layer files"
# owner root, files 644/755, new directories 755; directories that exist in the image keep their own metadata
tar -C $HB/installer/live/layer --owner=0 --group=0 --numeric-owner --mode='u=rwX,go=rX' -cf - . | tar -C $M -xf - --no-overwrite-dir --no-same-owner
install -Dm755 $HB/installer/hardarch-install $M/usr/local/bin/hardarch-install
echo hardarch-live > $M/etc/hostname
printf '127.0.0.1 localhost\n127.0.1.1 hardarch-live\n' > $M/etc/hosts

echo "== live user (staff_u, password \"live\", autologin), root stays locked"
arch-chroot $M env LIVE_DEBUG_DONTAUDIT=${LIVE_DEBUG_DONTAUDIT:-0} /bin/bash -e <<'C'
getent group proc >/dev/null || groupadd -r proc
# mount points of the tmpfs in /etc/fstab (created here, labelled with the layer: systemd's own mkdir at boot gets a wrong label and the mount is refused)
mkdir -p -m 0750 /var/log/tetragon /var/log/audit; mkdir -p /var/lib/containers/storage /var/lib/hardarch-mon
# password "live", no prompt at boot (owner's decision 2026-12-07). The hash is set directly: chpasswd goes through PAM, and
# pam_passwdqc refuses such a password. Group autologin: LightDM's autologin PAM service lets only its members in.
getent group autologin >/dev/null || groupadd -r autologin
useradd -m -u 1000 -U -G wheel,hmon-view,autologin -s /bin/bash -c 'hardarch live session' live
usermod -p "$(openssl passwd -6 live)" live
passwd -S live | grep -q '^live P ' || { echo "live user has no usable password" >&2; exit 1; }
semanage login -a -s staff_u -r s0-s0:c0.c1023 live
if [ "${LIVE_DEBUG_DONTAUDIT:-0}" = 1 ]; then   # debug builds only: log the denials that dontaudit rules hide, report on the console
  semodule -DB
  cat > /usr/lib/hardarch/live/debug <<'D'
#!/bin/bash
exec >/dev/console 2>&1
sleep 3
echo "=== LIVE-DEBUG ==="; getenforce; cat /proc/self/attr/current; echo
while read -r l; do case "$l" in *cowspace*|*" / "*) echo "MOUNT $l";; esac; done < /proc/mounts
ls -Zd /run/archiso/cowspace /run/archiso/cowspace/upperdir /run/archiso/airootfs /run/archiso/live
ls -Zd /var/lib/containers/storage /var/log/tetragon /var/log/audit /dev/shm
mkdir -p /run/dbgm; mount -t tmpfs -o size=3G,mode=0700 tmpfs /var/lib/containers/storage; echo "manual mount rc=$?"
grep -E "storage|tetragon|shm" /proc/mounts | cut -c1-200
exec 3</dev/kmsg; while read -r -t 0.2 -u 3 l; do case "$l" in *avc*|*"mount invalid"*|*EBUSY*|*"SELinux:  Conv"*) echo "KMSG ${l:0:260}";; esac; done
ls -Zd / /usr /usr/bin/kmod /usr/lib/libzstd.so.1 /usr/lib/libnftables.so.1
/usr/bin/kmod --version; echo "kmod rc=$?"
strace -f -e trace=openat,execve,access /usr/bin/kmod --version 2>&1 | grep -E "zstd|EACCES|execve" | head -8
dmesg | grep -i "avc" | tail -8 | cut -c1-250
echo "=== LIVE-DEBUG END ==="
D
  chmod 755 /usr/lib/hardarch/live/debug
  printf '[Unit]\nDescription=live debug\nDefaultDependencies=no\nAfter=systemd-journald.socket\nBefore=local-fs.target\n[Service]\nType=oneshot\nExecStart=/usr/lib/hardarch/live/debug\n[Install]\nWantedBy=local-fs.target\n' > /etc/systemd/system/hardarch-live-debug.service
  systemctl enable hardarch-live-debug.service
fi
systemctl enable hardarch-usr-ro.service hardarch-live-prep.service
ldconfig
C

echo "== initramfs of the medium (kernel $KVER)"
install -Dm644 $HB/installer/live/initcpio/hooks/hardarch_live $M/usr/lib/initcpio/hooks/hardarch_live
install -Dm644 $HB/installer/live/initcpio/install/hardarch_live $M/usr/lib/initcpio/install/hardarch_live
install -Dm644 $HB/installer/live/mkinitcpio-live.conf $M/root/mkinitcpio-live.conf
arch-chroot $M mkinitcpio -c /root/mkinitcpio-live.conf -k "$KVER" -g /root/initramfs-live.img > $HL/live-mkinitcpio${REPO:+-$REPO}.log 2>&1 \
  || echo "mkinitcpio returned non-zero (kms/microcode warnings are normal), checking the image"
[ -s $M/root/initramfs-live.img ] || { tail -30 $HL/live-mkinitcpio${REPO:+-$REPO}.log; echo "no initramfs" >&2; exit 1; }
arch-chroot $M lsinitcpio -l /root/initramfs-live.img > $WK/initramfs-files.txt
for need in hardarch_live squashfs overlay loop isofs losetup lsblk; do grep -q "$need" $WK/initramfs-files.txt || { echo "initramfs lacks $need" >&2; exit 1; }; done
cp $M/root/initramfs-live.img $WK/out/initramfs-$KNAME.img
cp $ROOT/boot/vmlinuz-$KNAME $WK/out/vmlinuz-$KNAME
# nothing of the build leaves traces in the layer
rm -f $M/root/initramfs-live.img $M/root/mkinitcpio-live.conf $M/usr/lib/initcpio/hooks/hardarch_live $M/usr/lib/initcpio/install/hardarch_live
rm -rf "${M:?}"/var/cache/ldconfig/* "${M:?}"/root/.bash_history 2>/dev/null || true
sync
cleanup
rmdir $WK/merged 2>/dev/null || true
echo "layer files: $(find $U -mindepth 1 | wc -l), size $(du -sh $U | cut -f1)"
( cd $U && find . -maxdepth 3 -mindepth 1 -type d | sort | head -60 ) > $WK/layer-dirs.txt
find $U -type c | head -20 > $WK/layer-whiteouts.txt

# the root directory of the layer becomes the mode of "/" of the live root (overlay: the top layer wins): world-searchable
chmod 0755 $U; chown 0:0 $U
echo "== SELinux labels of the layer (path based, as for the image)"
mkdir -p $ROOT/mnt/live
mount --bind $U $ROOT/mnt/live
arch-chroot $ROOT setfiles -r /mnt/live -F /etc/selinux/hardarch/contexts/files/file_contexts /mnt/live > $HL/live-setfiles${REPO:+-$REPO}.log 2>&1 \
  || { tail -5 $HL/live-setfiles${REPO:+-$REPO}.log; echo "labelling the layer failed" >&2; exit 1; }
cleanup
rmdir $ROOT/mnt/live

echo "== live.sfs"
rm -f $WK/out/live.sfs
mksquashfs $U $WK/out/live.sfs -comp zstd -Xcompression-level 15 -b 256K -processors 8 -noappend -quiet -xattrs
ls -la $WK/out
