#!/bin/bash
# Build a STOCK Arch userland disk (binary packages of the frozen snapshot, same hardened kernel modules) for the
# performance comparison. Result: $D/stock.img (ext4, label sysroot), $D/stock-vmlinuz, $D/stock-initramfs.img.
# Serial console autologin as root (test VM only). Needs: podman, the world image, snapshot in $W/snap, unsquashfs.
set -euo pipefail
D=${D:-/srv/hardarch/vm/st}; W=${W:-/srv/hardarch/world}; S=${S:-/srv/hardarch/stress}
ISO=${ISO:-/srv/hardarch/iso/hardarch-2026.11.29-x86_64.iso}
SFS=${SFS:-/srv/hardarch/work/rootfs-hardarch.sfs}
IMG=$D/stock.img; MNT=$D/stockroot
mkdir -p $D $MNT; mountpoint -q $MNT && umount -R $MNT || true
rm -f $IMG; truncate -s 12G $IMG; mkfs.ext4 -q -F -L sysroot $IMG; mount -o loop $IMG $MNT
cl() { for m in $(grep " $MNT" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" 2>/dev/null || true; done; }
trap cl EXIT
# kernel modules + vmlinuz + LKRG of the release candidate (identical kernel/LSM stack in both VMs)
R=${REPO:-/srv/hardarch/repo/hardarch/x86_64}; T=$(mktemp -d); mkdir -p $T/k
bsdtar -xf $R/linux-hardened-custom-7.3.6.hardened1-1-x86_64.pkg.tar.zst -C $T/k usr/lib/modules
bsdtar -xf $R/lkrg-linux-hardened-custom-*.pkg.tar.zst -C $T/k
KVER=$(ls $T/k/usr/lib/modules | grep hardened-custom | head -1); echo "kernel $KVER"
cp $T/k/usr/lib/modules/$KVER/vmlinuz $D/stock-vmlinuz
PK=$(cat $S/w/tmp/stock.txt | tr '\n' ' ')
podman run --rm --user 0 --security-opt label=disable -v $W/snap:/snap:ro -v $MNT:/mnt/r -v $S/w/out:/tout:ro \
  -v /opt/arch-linux-wt/stress/world/pacman.conf:/etc/pacman.conf:ro "localhost/hardarch-world:$(cat $W/SNAPSHOT)" bash -c "
  set -e; mkdir -p /mnt/r/var/lib/pacman
  pacman -r /mnt/r --noconfirm --cachedir /snap/pool -Sy --needed $PK mkinitcpio 2>&1 | tail -5"
ac() { local r=$1; shift; mount --bind /proc $r/proc; mount --bind /sys $r/sys; mount --bind /dev $r/dev; chroot $r "$@"; local rc=$?; umount -l $r/dev $r/sys $r/proc; return $rc; }
cp -a $T/k/usr/. $MNT/usr/
ac $MNT depmod -a $KVER; echo stockvm > $MNT/etc/hostname
echo 'LABEL=sysroot / ext4 rw,noatime 0 1' > $MNT/etc/fstab
systemd-machine-id-setup --root=$MNT >/dev/null
ac $MNT bash -c 'useradd -m -G wheel -s /bin/bash tester; echo "tester:Hq7-Rw2x!m" | chpasswd; echo "root:Hq7-Rw2x!m" | chpasswd; echo "%wheel ALL=(ALL:ALL) NOPASSWD: ALL" > /etc/sudoers.d/10-wheel; ln -sf /usr/share/zoneinfo/UTC /etc/localtime; echo en_US.UTF-8 UTF-8 > /etc/locale.gen; locale-gen >/dev/null'
mkdir -p $MNT/etc/systemd/system/serial-getty@ttyS0.service.d
printf '[Service]\nExecStart=\nExecStart=-/sbin/agetty --autologin root --noclear --keep-baud 115200,38400,9600 %%I $TERM\n' > $MNT/etc/systemd/system/serial-getty@ttyS0.service.d/autologin.conf
sed -i 's/^HOOKS=.*/HOOKS=(base systemd modconf kms keyboard block filesystems fsck)/' $MNT/etc/mkinitcpio.conf
ac $MNT mkinitcpio -k $KVER -g /boot/initramfs-stock.img >/dev/null 2>&1
cp $MNT/boot/initramfs-stock.img $D/stock-initramfs.img
rm -rf $T; cl; trap - EXIT
echo "stock image ready: $IMG"
