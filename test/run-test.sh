#!/bin/bash
# runs on the Ubuntu host: boots the test image in QEMU/KVM, serial log to file
V=${1:-gcc}; D=/srv/hardarch/vm
CMD="root=LABEL=testroot rw console=ttyS0 $(cat /srv/hardarch/overlay/rootfs/usr/lib/hardarch/cmdline | sed 's/ quiet / /')"
timeout 300 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 2048 -nographic -no-reboot \
  -kernel $D/vmlinuz-$V -initrd $D/initramfs-$V.img -append "$CMD" \
  -drive file=$D/test-$V.img,if=none,id=d0,format=raw -device nvme,serial=hardtest,drive=d0 \
  -nic none < /dev/null > /srv/hardarch/logs/qemu-$V.log 2>&1
echo "qemu exit $?"
