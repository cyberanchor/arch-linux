#!/bin/bash
# Stage 1 of installer/run-install-test.sh only: unattended install of the RC ISO into blank NVMe + USB-stick images
# (LUKS root, SELinux enforcing, as shipped), under a CPU/memory cap. Result: $D/nvme.img, $D/stick.img.
# env: D (work dir), L (log dir), ISO, QCAP (qemu wrapper)
set -euo pipefail
MODE=${1:-legacy}
D=${D:-/srv/hardarch/vm/st/inst}; L=${L:-/srv/hardarch/stress/logs}; QCAP=${QCAP:-"systemd-run --scope -q -p CPUQuota=400% -p MemoryMax=9G nice -n 10"}; ISO=${ISO:-$(ls -t /srv/hardarch/iso/hardarch-*.iso | head -1)}
mkdir -p $D $L
LUKS='correct horse battery staple 2026'
UPW='Hq7-Rw2x!m'
qemu-img create -q -f raw $D/nvme.img 40G
qemu-img create -q -f raw $D/stick.img 4G
# answers disk (vfat, label ANSWERS)
truncate -s 8M $D/answers.img; mkfs.vfat -n ANSWERS $D/answers.img >/dev/null
cat > $D/answers.env <<EOF
L=en
SYS=/dev/nvme0n1
USB=\$(readlink -f /dev/disk/by-id/usb-*HARDSTICK* 2>/dev/null | grep -v part | head -1)
BOOT=both
CIPHER=aes-xts-plain64
INTEG=no
FILL=no
ANS_LUKS='$LUKS'
U=tester
ANS_UPW='$UPW'
H=hardtest
LANGSEL=ru_RU.UTF-8
TZ=Europe/Moscow
ANS_CMDLINE_EXTRA='console=tty0 console=ttyS0,115200 ${TEST_CMDLINE_EXTRA:-}'
EOF
mcopy -i $D/answers.img $D/answers.env ::answers.env
# kernel + initramfs of the live ISO for direct boot (to pass hardarch.answers)
mkdir -p $D/live; bsdtar -xf "$ISO" -C $D/live arch/boot/x86_64/vmlinuz-linux-hardened-custom arch/boot/x86_64/initramfs-linux-hardened-custom.img
LABEL=$(isoinfo -d -i "$ISO" 2>/dev/null | awk -F': ' '/Volume id/{print $2}')
FW=(); [ "$MODE" = uefi ] && FW=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=$D/vars.fd) && cp /usr/share/OVMF/OVMF_VARS_4M.fd $D/vars.fd
echo "== stage 1: unattended install from $ISO"
timeout 1800 $QCAP qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot \
  -kernel $D/live/arch/boot/x86_64/vmlinuz-linux-hardened-custom -initrd $D/live/arch/boot/x86_64/initramfs-linux-hardened-custom.img \
  -append "archisobasedir=arch archisolabel=$LABEL hardarch.answers=ANSWERS console=tty0 console=ttyS0,115200" \
  -drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd -device ide-cd,drive=cd \
  -drive file=$D/nvme.img,if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
  -device qemu-xhci -drive file=$D/stick.img,if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK \
  -drive file=$D/answers.img,if=none,id=an,format=raw -device usb-storage,drive=an,serial=ANSWERS \
  -display none -serial file:$L/install-stage1.log < /dev/null || true
grep -aE "hardarch-install finished|FATAL" $L/install-stage1.log | tail -3
