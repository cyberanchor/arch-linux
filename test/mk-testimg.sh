#!/bin/bash
# runs as root inside hardarch-builder: builds a raw test disk with our kernel + LKRG + overlay
set -euo pipefail
V=${1:-gcc}
R=/build/repo/x86_64; mkdir -p $R
cp -f /build/src/linux-hardened-custom/linux-hardened-custom-7*.pkg.tar.zst $R/
cp -f /build/pkgbuilds/lkrg-linux-hardened-custom/lkrg-*.pkg.tar.zst $R/
rm -f $R/hardarch.db* $R/hardarch.files*
repo-add -q $R/hardarch.db.tar.zst $R/*.pkg.tar.zst
sed '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file:///build/repo/$arch\n' /etc/pacman.conf > /tmp/pacman-test.conf
IMG=/build/vm/test-$V.img; MNT=/mnt/test-$V
rm -f $IMG; truncate -s 6G $IMG; mkfs.ext4 -q -F -L testroot $IMG
mkdir -p $MNT; mount -o loop $IMG $MNT
cleanup() { gpgconf --homedir $MNT/etc/pacman.d/gnupg --kill all 2>/dev/null || true; pkill -f "$MNT" 2>/dev/null || true; sleep 1; sync; umount -R $MNT; }
trap cleanup EXIT
pacstrap -C /tmp/pacman-test.conf -K $MNT base mkinitcpio linux-hardened-custom lkrg-linux-hardened-custom >/build/logs/pacstrap-$V.log 2>&1
cp -a /build/overlay/rootfs/. $MNT/
# test-only: no autodetect (would detect the build server), serial console
sed -i 's/^HOOKS=.*/HOOKS=(base systemd modconf kms keyboard block filesystems fsck)/' $MNT/etc/mkinitcpio.conf
cat > $MNT/usr/local/bin/selftest <<'T'
#!/bin/bash
exec > /dev/ttyS0 2>&1
echo "=====SELFTEST-BEGIN====="
uname -r
echo "cmdline: $(cat /proc/cmdline)"
echo "lockdown: $(cat /sys/kernel/security/lockdown)"
echo "lsm: $(cat /sys/kernel/security/lsm)"
echo "modules_disabled: $(sysctl -n kernel.modules_disabled)"
echo "--- lkrg sysctls"; sysctl -a 2>/dev/null | grep '^lkrg\.' | sort
echo "--- lsmod"; lsmod | awk 'NR>1{print $1}' | sort | tr '\n' ' '; echo
echo "--- failed units"; systemctl --failed --no-legend
echo "--- dmesg lkrg/lockdown/btf/oops/warn"
dmesg | grep -iE 'lkrg|lockdown|btf|oops|warning|BUG|panic|error|module verification|denied' | head -60
echo "--- try loading an unsigned path / new module after lockdown"
modprobe -n -v loop 2>&1; modprobe dummy 2>&1 | head -2
echo "--- sysctl errors"; journalctl -b -u systemd-sysctl --no-pager -o cat | tail -15
echo "--- late-lockdown"; journalctl -b -u hardarch-late-lockdown --no-pager -o cat | tail -15
echo "--- ipv6"; ls /proc/sys/net/ipv6 2>&1 | head -2
echo "=====SELFTEST-END====="
systemctl poweroff
T
chmod +x $MNT/usr/local/bin/selftest
cat > $MNT/etc/systemd/system/selftest.service <<'T'
[Unit]
Description=hardarch selftest
After=multi-user.target hardarch-late-lockdown.service lkrg.service
[Service]
Type=oneshot
ExecStart=/usr/local/bin/selftest
[Install]
WantedBy=multi-user.target
T
arch-chroot $MNT systemctl enable lkrg.service hardarch-late-lockdown.service selftest.service >/dev/null 2>&1
arch-chroot $MNT mkinitcpio -P >/build/logs/mkinitcpio-$V.log 2>&1 || { tail -20 /build/logs/mkinitcpio-$V.log; exit 1; }
KV=$(ls $MNT/usr/lib/modules | grep hardened-custom)
cp $MNT/boot/vmlinuz-linux-hardened-custom /build/vm/vmlinuz-$V
cp $MNT/boot/initramfs-linux-hardened-custom.img /build/vm/initramfs-$V.img
cleanup; trap - EXIT
grep -q " $MNT " /proc/mounts && { echo "still mounted" >&2; exit 1; }
echo "image ready (unmounted): $IMG kernel $KV"
