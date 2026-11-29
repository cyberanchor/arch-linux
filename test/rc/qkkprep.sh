set -e
IMG=/build/vm/sysimg.img; MNT=/mnt/sysimg
mountpoint -q $MNT && umount -R $MNT || true
mkdir -p $MNT; mount -o loop $IMG $MNT
trap 'umount -l $MNT' EXIT
rm -rf /build/logs/rc-smoke; cp -a $MNT/var/log/smoke /build/logs/rc-smoke
printf '[Unit]\nConditionKernelCommandLine=!smoke=1\nConditionKernelCommandLine=!qkk=1\n' > $MNT/etc/systemd/system/sysimg-selftest.service.d/10-nosmoke.conf
cat > $MNT/etc/systemd/system/sysimg-qkk.service <<'U'
[Unit]
Description=hardarch pacman -Qkk
After=graphical.target
ConditionKernelCommandLine=qkk=1
[Service]
Type=oneshot
ExecStartPre=/bin/sleep 30
ExecStart=/bin/bash -c 'exec >/dev/ttyS0 2>&1; echo ==QKK-BEGIN==; pacman -Qkk 2>&1 | grep -v " 0 altered files$"; echo ==QKK-RC==; echo "--- total packages: $(pacman -Q | wc -l)"; echo ==QKK-END==; systemctl poweroff'
TimeoutStartSec=infinity
[Install]
WantedBy=graphical.target
U
ln -sf /etc/systemd/system/sysimg-qkk.service $MNT/etc/systemd/system/graphical.target.wants/sysimg-qkk.service
