#!/bin/bash
# guest: mount the STRESS disk, install the test tools (hard kind) -- run as root in sysadm_t (hard) or root (stock)
mkdir -p /mnt/s; mountpoint -q /mnt/s || mount -o noatime /dev/disk/by-label/STRESS /mnt/s
sed 's/^LocalFileSigLevel.*/LocalFileSigLevel=Optional/;s/^SigLevel.*/SigLevel=Optional/' /etc/pacman.conf > /tmp/pm.conf
mount -o remount,rw /usr 2>&1; pacman --config /tmp/pm.conf -U --noconfirm --needed /mnt/s/pkgs/*.pkg.tar.zst 2>&1 | tail -15
