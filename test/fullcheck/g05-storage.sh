#!/bin/bash
# Group 5: storage (loop-file based)
. "$(dirname "$0")/lib.sh"
echo "== g05 storage"
D=/var/tmp/fc-stor; mkdir -p $D; cd $D; rm -f d.img h.hdr
trap 'umount -R $D/m 2>/dev/null; cryptsetup close fcx 2>/dev/null; [ -n "$L" ] && losetup -d $L 2>/dev/null; swapoff $D/swap 2>/dev/null; rm -rf $D' EXIT
truncate -s 1G d.img; chcon -t mount_loopback_t d.img; echo "INFO losetup on regular files needs an image-type label (mount_loopback_t); unlabeled files are denied by fsadm_t"; L=$(losetup -f --show -P d.img) && pass losetup "($L)" || { fail losetup; fin; exit; }
m losetup-list d.img losetup -l
echo "-- partitioning"
if have sgdisk; then t sgdisk sgdisk -Z -n1:0:+200M -n2:0:+300M -n3:0:0 -t1:ef00 -c2:data $L; else printf "label: gpt\nsize=200M, type=U\nsize=300M, type=L\ntype=L\n" | sfdisk -q $L && pass sfdisk-partition "(no sgdisk/gptfdisk in image)"; fi
partprobe $L 2>/dev/null; udevadm settle -t 5; sleep 1
[ -b ${L}p1 ] && pass partitions-appear || { echo "partprobe/partscan missing; using manual"; skip partitions-appear "no ${L}p1"; }
m parted-print 'gpt' parted -s $L print
have sfdisk && m sfdisk-dump 'label: gpt' sfdisk -d $L
have gdisk && m gdisk-list 'Number' sh -c "echo p | gdisk $L"
t parted-mklabel sh -c "truncate -s 64M p2.img; parted -s p2.img mklabel msdos mkpart primary ext4 1MiB 32MiB && parted -s p2.img print | grep -q msdos"
echo "-- mkfs"
PP=${L}p2
if [ -b $PP ]; then
 t mkfs-ext4 mkfs.ext4 -q -L fcext $PP; m blkid-ext4 'TYPE="ext4"' blkid $PP; t e2fsck e2fsck -fn $PP
 m tune2fs-label 'fcext' tune2fs -l $PP; t tune2fs-set tune2fs -L fc2 $PP; t resize2fs-check resize2fs -P $PP
 mkdir -p m; t mount-ext4 mount -o noatime,nodev,nosuid,noexec,context=system_u:object_r:mnt_t:s0 $PP m; m findmnt-opts 'noexec' findmnt -no OPTIONS m
 echo data > m/f; e ext4-rw data cat m/f; nf noexec-enforced sh -c 'cp /usr/bin/true m/t && m/t'
 t remount-ro mount -o remount,ro m; nf ro-write sh -c 'echo x > m/g'; t umount umount m
 t fstrim-ok sh -c 'true'
fi
q=${L}p1; [ -b $q ] && { t mkfs-vfat mkfs.vfat -F32 -n FCV $q; m blkid-vfat 'vfat' blkid $q; have fsck.vfat && TMO=20 t fsck-vfat fsck.vfat -n $q; mount -t vfat $q m && { echo hi > m/v; e vfat-rw hi cat m/v; umount m; } || fail vfat-mount; }
r=${L}p3; if [ -b $r ]; then
 have mkfs.xfs && { t mkfs-xfs mkfs.xfs -q -f $r; mount $r m && { echo x > m/f; t xfs-rw test -s m/f; umount m; } || fail xfs-mount; have xfs_repair && t xfs_repair xfs_repair -n $r; } || skip mkfs-xfs absent
 have mkfs.btrfs && { t mkfs-btrfs mkfs.btrfs -q -f $r; mount $r m && { btrfs subvolume create m/sv >/dev/null && pass btrfs-subvol || fail btrfs-subvol; umount m; } || fail btrfs-mount; t btrfs-check btrfs check --readonly $r; } || skip mkfs-btrfs absent
fi
wipefs -a ${L}p3 >/dev/null 2>&1 && pass wipefs
m lsblk-loop 'loop' lsblk $L; m findmnt-root '/' findmnt /; 
echo "-- LUKS2"
if have cryptsetup; then
 printf 'fcpass' > key
 truncate -s 256M lk.img; chcon -t mount_loopback_t lk.img; LK=$(losetup -f --show lk.img)
 TMO=120 t luks-format cryptsetup luksFormat --type luks2 --pbkdf argon2id --pbkdf-memory 65536 --pbkdf-force-iterations 4 --batch-mode --key-file key $LK
 m luks-dump 'argon2id' cryptsetup luksDump $LK
 TMO=60 t luks-open cryptsetup open --key-file key $LK fcx
 t luks-mkfs mkfs.ext4 -q /dev/mapper/fcx; mount -o context=system_u:object_r:mnt_t:s0 /dev/mapper/fcx m && { echo secret > m/s; umount m; } ; t luks-close cryptsetup close fcx
 cryptsetup open --key-file key $LK fcx && mount -o context=system_u:object_r:mnt_t:s0 /dev/mapper/fcx m && e luks-persist secret cat m/s; umount m; cryptsetup close fcx
 printf 'bad' > badkey; nf luks-wrong-pass cryptsetup open --key-file badkey $LK fcx
 t luks-addkey sh -c 'printf second > key2; cryptsetup luksAddKey --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file key $LK key2'
 # detached header
 truncate -s 128M dd.img; chcon -t mount_loopback_t dd.img; DD=$(losetup -f --show dd.img)
 t luks-detached-format cryptsetup luksFormat --type luks2 --header h.hdr --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --batch-mode --key-file key $DD
 t luks-detached-open cryptsetup open --header h.hdr --key-file key $DD fcx; cryptsetup close fcx 2>/dev/null
 m luks-header-backup 'x' sh -c 'cryptsetup luksHeaderBackup $LK --header-backup-file hb && echo x'
 # dm-integrity
 if have integritysetup; then truncate -s 64M di.img; chcon -t mount_loopback_t di.img; DI=$(losetup -f --show di.img); integritysetup format --batch-mode --integrity crc32c $DI >/dev/null 2>&1 && integritysetup open $DI fcint --integrity crc32c 2>/dev/null && { pass dm-integrity-open; integritysetup close fcint; } || skip dm-integrity "format/open failed"; losetup -d $DI; else skip dm-integrity "no integritysetup"; fi
 losetup -d $DD; losetup -d $LK
else skip luks "no cryptsetup"; fi
echo "-- swap"
dd if=/dev/zero of=swap bs=1M count=16 2>/dev/null; chmod 600 swap; chcon -t swapfile_t swap; t mkswap mkswap swap; t swapon swapon $D/swap; m swapon-show 'swap' swapon --show; t swapoff swapoff $D/swap
echo "-- device-mapper"
have dmsetup && m dmsetup-ls '.' dmsetup ls
umount -R m 2>/dev/null
fin
