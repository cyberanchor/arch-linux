#!/bin/bash
# VM control for the hardarch stress/perf tests (server side, capped).
#   vmctl.sh start hard|stock [extra qemu args]   boot the installed RC1 system (LUKS) or the stock-userland comparison VM
#   vmctl.sh stop hard|stock                       power off (monitor "quit" after 60 s) / kill OUR qemu only
# Serial console = unix socket $D/<kind>.sock (log: $D/<kind>-serial.log); use vmsh.py to talk to it.
# Identical settings for both kinds: 4 vCPU, 6 GiB, NVMe system disk, NVMe data disk (label STRESS), 4 GiB NVMe "bench" disk, no network.
set -u
D=${D:-/srv/hardarch/vm/st}; kind=${2:-hard}; QCAP=${QCAP:-"systemd-run --scope -q -p CPUQuota=400% -p MemoryMax=9G nice -n 10"}
CMDLINE="$(sed 's/ quiet / /' /srv/hardarch/overlay/rootfs/usr/lib/hardarch/cmdline) console=ttyS0,115200"
need_mem() { local a; a=$(free -g | awk '/^Mem:/{print $7}'); while [ "$a" -lt 10 ]; do echo "waiting for RAM (available ${a} GB)"; sleep 300; a=$(free -g | awk '/^Mem:/{print $7}'); done; }
case "$1" in
start)
  need_mem
  rm -f $D/$kind.sock $D/$kind-mon.sock
  [ -f $D/bench.img ] || truncate -s 4G $D/bench.img
  COMMON=(-enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot -name st-$kind
    -drive file=$D/data-$kind.img,if=none,id=dd,format=raw -device nvme,serial=data,drive=dd
    -drive file=$D/bench-$kind.img,if=none,id=bd,format=raw -device nvme,serial=bench,drive=bd
    -device qemu-xhci -device usb-net,netdev=n0 -netdev user,id=n0,restrict=on -vga std -display none
    -monitor unix:$D/$kind-mon.sock,server,nowait
    -chardev socket,id=s0,path=$D/$kind.sock,server=on,wait=off,logfile=$D/$kind-serial.log -serial chardev:s0)
  [ -f $D/bench-$kind.img ] || truncate -s 4G $D/bench-$kind.img
  if [ "$kind" = hard ]; then
    nohup $QCAP qemu-system-x86_64 "${COMMON[@]}" "${@:3}" \
      -drive file=$D/inst/nvme.img,if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
      -drive file=$D/inst/stick.img,if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK,bootindex=0 \
      < /dev/null > $D/$kind-qemu.out 2>&1 &
  else
    nohup $QCAP qemu-system-x86_64 "${COMMON[@]}" "${@:3}" -kernel $D/stock-vmlinuz -initrd $D/stock-initramfs.img \
      -append "root=LABEL=sysroot rw $CMDLINE" \
      -drive file=$D/stock.img,if=none,id=nv,format=raw -device nvme,serial=sysnvme,drive=nv \
      < /dev/null > $D/$kind-qemu.out 2>&1 &
  fi
  echo $! > $D/$kind.pid; echo "started $kind (wrapper pid $(cat $D/$kind.pid))";;
stop)
  [ -S $D/$kind-mon.sock ] && echo quit | socat - UNIX-CONNECT:$D/$kind-mon.sock >/dev/null 2>&1
  sleep 3; echo stopped;;
esac
