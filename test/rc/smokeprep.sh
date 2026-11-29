set -e
IMG=/build/vm/sysimg.img; MNT=/mnt/sysimg
mountpoint -q $MNT && umount -R $MNT || true
mkdir -p $MNT; mount -o loop $IMG $MNT
trap 'umount -l $MNT' EXIT
install -Dm755 /build/test/smoke-binaries.sh $MNT/usr/local/bin/smoke-binaries.sh
install -Dm755 /build/test-rc/malloc-check.sh $MNT/usr/local/bin/malloc-check.sh
install -Dm755 /build/test-rc/update-check.sh $MNT/usr/local/bin/update-check.sh
mkdir -p $MNT/etc/systemd/system/sysimg-selftest.service.d
printf '[Unit]\nConditionKernelCommandLine=!smoke=1\n' > $MNT/etc/systemd/system/sysimg-selftest.service.d/10-nosmoke.conf
cat > $MNT/etc/systemd/system/sysimg-smoke.service <<'U'
[Unit]
Description=hardarch smoke test
After=graphical.target
ConditionKernelCommandLine=smoke=1
[Service]
Type=oneshot
ExecStartPre=/bin/sleep 60
ExecStart=/bin/bash -c 'exec >/dev/ttyS0 2>&1; echo ==MALLOC-BEGIN==; /usr/local/bin/malloc-check.sh; echo ==MALLOC-END==; echo ==UPDATE-BEGIN==; /usr/local/bin/update-check.sh; echo ==UPDATE-END==; echo ==SMOKE-BEGIN==; /usr/local/bin/smoke-binaries.sh all; echo ==SMOKE-END==; sync; systemctl poweroff'
TimeoutStartSec=infinity
[Install]
WantedBy=graphical.target
U
mkdir -p $MNT/etc/systemd/system/graphical.target.wants
ln -sf /etc/systemd/system/sysimg-smoke.service $MNT/etc/systemd/system/graphical.target.wants/sysimg-smoke.service
rm -rf $MNT/var/log/smoke
