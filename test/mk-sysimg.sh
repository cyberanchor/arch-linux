#!/bin/bash
# Build a bootable test disk from work/rootfs.sfs (inside hardarch-builder, root).
# TEST ONLY: user "tester" (password "Hq7-Rw2x!m"), LightDM autologin, SELinux
# permissive, serial console, selftest unit. Nothing of this is in the real image.
set -euo pipefail
MODE=${1:-permissive}
SFS=${SFS:-/build/work/rootfs.sfs}; IMG=/build/vm/sysimg.img; MNT=/mnt/sysimg   # SFS=/build/work/rootfs-hardarch-testfill.sfs for an image built from our repo
[ -f $SFS ] || { echo "make rootfs first" >&2; exit 1; }
mountpoint -q $MNT && umount -R $MNT || true
rm -f $IMG; truncate -s 16G $IMG; mkfs.ext4 -q -F -L sysroot $IMG
mkdir -p $MNT; mount -o loop $IMG $MNT
cleanup() { for m in $(grep " $MNT" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" || true; done; }
trap cleanup EXIT
unsquashfs -q -f -d $MNT -xattrs $SFS
echo "LABEL=sysroot / ext4 rw,noatime 0 1" > $MNT/etc/fstab
cat >> $MNT/etc/fstab <<'F'
tmpfs /tmp tmpfs rw,nosuid,nodev,noexec,size=4G,mode=1777 0 0
tmpfs /dev/shm tmpfs rw,nosuid,nodev,noexec 0 0
proc /proc proc rw,nosuid,nodev,noexec,hidepid=invisible,gid=proc 0 0
F
echo sysimg > $MNT/etc/hostname
systemd-machine-id-setup --root=$MNT >/dev/null
# test user + autologin
arch-chroot $MNT bash -c 'getent group proc >/dev/null || groupadd -r proc; useradd -m -G wheel -s /bin/bash tester; echo 'tester:Hq7-Rw2x!m' | chpasswd'
mkdir -p $MNT/etc/lightdm/lightdm.conf.d
printf '[Seat:*]\nautologin-user=tester\nautologin-session=xfce\n' > $MNT/etc/lightdm/lightdm.conf.d/99-test-autologin.conf
arch-chroot $MNT bash -c 'groupadd -r autologin 2>/dev/null; gpasswd -a tester autologin >/dev/null'
# SELinux mode + login mapping for the tester
if [ -f $MNT/etc/selinux/config ]; then
  sed -i "s/^SELINUX=.*/SELINUX=$MODE/" $MNT/etc/selinux/config
  arch-chroot $MNT semanage login -a -s staff_u tester 2>/dev/null || arch-chroot $MNT semanage login -m -s staff_u tester || true
fi
# initramfs for QEMU (no autodetect: it would detect the build host)
sed -i 's/^HOOKS=.*/HOOKS=(base systemd modconf kms keyboard block filesystems fsck)/' $MNT/etc/mkinitcpio.conf
arch-chroot $MNT mkinitcpio -k "$(ls $MNT/usr/lib/modules | grep hardened-custom)" -g /boot/initramfs-test.img > /build/logs/sysimg-mkinitcpio.log 2>&1 || { tail /build/logs/sysimg-mkinitcpio.log; exit 1; }
cp $MNT/boot/vmlinuz-linux-hardened-custom /build/vm/sysimg-vmlinuz
cp $MNT/boot/initramfs-test.img /build/vm/sysimg-initramfs.img
install -Dm755 /build/test/sysimg-selftest $MNT/usr/local/bin/sysimg-selftest
cat > $MNT/etc/systemd/system/sysimg-selftest.service <<'U'
[Unit]
Description=hardarch test-image selftest
After=graphical.target
[Service]
Type=oneshot
ExecStartPre=/bin/sleep 70
ExecStart=/usr/local/bin/sysimg-selftest
[Install]
WantedBy=graphical.target
U
arch-chroot $MNT systemctl enable sysimg-selftest.service >/dev/null 2>&1
# TEST ONLY: no GPU in QEMU; glamor would need execmem in Xorg (llvmpipe)
mkdir -p $MNT/etc/X11/xorg.conf.d
printf 'Section "Device"\n  Identifier "qemu"\n  Driver "modesetting"\n  Option "AccelMethod" "none"\nEndSection\n' > $MNT/etc/X11/xorg.conf.d/99-test-noaccel.conf
# label the whole tree (policy store was built by the package install hook)
if [ -f $MNT/etc/selinux/hardarch/contexts/files/file_contexts ]; then
  arch-chroot $MNT setfiles -F /etc/selinux/hardarch/contexts/files/file_contexts / > /build/logs/sysimg-setfiles.log 2>&1 || echo "setfiles reported problems (see log)"
  # arch-chroot bind-mounts the builder's resolv.conf, so label the real one from outside
  setfattr -n security.selinux -v system_u:object_r:net_conf_t:s0 $MNT/etc/resolv.conf
fi

cleanup; trap - EXIT
echo "sysimg ready ($MODE)"
