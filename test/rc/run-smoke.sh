#!/bin/bash
# Boot the test system in QEMU/KVM (on the build host). Serial -> logs/sysimg-smoke-serial.log,
# screenshot of the desktop -> logs/sysimg-screen.ppm (taken 120 s after start).
D=/srv/hardarch/vm; L=/srv/hardarch/logs
CMD="root=LABEL=sysroot rw vga=0x318 console=tty0 console=ttyS0,115200 ${EXTRA_CMDLINE:-smoke=1 } $(sed 's/ quiet / /' /srv/hardarch/overlay/rootfs/usr/lib/hardarch/cmdline)"
rm -f $L/sysimg-screen.ppm /tmp/sysimg-mon.sock
timeout ${TIMEOUT:-600} qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot \
  -kernel $D/sysimg-vmlinuz -initrd $D/sysimg-initramfs.img -append "$CMD" \
  -drive file=$D/sysimg.img,if=none,id=d0,format=raw -device nvme,serial=sys,drive=d0 \
  -device qemu-xhci -device usb-net,netdev=n0 -netdev user,id=n0,restrict=off \
  -drive file=$D/updrepo.img,if=none,id=d1,format=raw -device nvme,serial=rcrepo,drive=d1 -vga std -display none -monitor unix:/tmp/sysimg-mon.sock,server,nowait \
  -serial file:$L/sysimg-smoke-serial.log < /dev/null &
QPID=$!
( sleep 55; echo "screendump $L/sysimg-screen-55.ppm" | socat - UNIX-CONNECT:/tmp/sysimg-mon.sock >/dev/null 2>&1; sleep 30; echo "screendump $L/sysimg-screen-85.ppm" | socat - UNIX-CONNECT:/tmp/sysimg-mon.sock >/dev/null 2>&1 ) &
wait $QPID; echo "qemu exit $?"
