#!/bin/bash
# P1 boot test of the archvm guest kernel (docs/archvm/PLAN.md A10) under stock QEMU, the way the owner will run it:
# no libvirt, no patched QEMU. A throwaway initramfs (static busybox + /init) checks what the kernel itself must provide:
# no modules, the virtio devices, DHCP over virtio-net, the hardening switches and the LSM list. Then it powers off.
# Usage (build host): test/archvm-kernel-boot.sh <linux-hardened-custom-*.pkg.tar.zst | vmlinuz>
# Needs: qemu-system-x86_64 with KVM, a statically linked busybox, tar with zstd. A zstd squashfs (the format of the archvm
# image) is made with mksquashfs from the host or from the hardarch-builder container and mounted in the guest; with a
# package, the kernel .config of the -headers package next to it is checked for SQUASHFS_XATTR (busybox cannot read xattrs).
set -euo pipefail
SRC=${1:?kernel package or vmlinuz}
BB=${BUSYBOX:-/bin/busybox}
file -L "$BB" | grep -q 'statically linked' || { echo "$BB is not statically linked" >&2; exit 2; }
T=$(mktemp -d /tmp/archvm-kboot.XXXXXX); trap 'rm -rf "${T:?}"' EXIT
case $SRC in
  *.pkg.tar.zst) tar --zstd -xf "$SRC" -C "$T" --wildcards 'usr/lib/modules/*/vmlinuz'; K=$(ls "$T"/usr/lib/modules/*/vmlinuz) ;;
  *) K=$SRC ;;
esac
mkdir -p "$T/ir/bin" "$T/ir/proc" "$T/ir/sys" "$T/ir/dev" "$T/ir/tmp" "$T/ir/mnt" "$T/sq"
cp "$BB" "$T/ir/bin/busybox"
echo archvm-squashfs-ok > "$T/sq/probe"
if command -v mksquashfs >/dev/null; then
  mksquashfs "$T/sq" "$T/ir/probe.sfs" -comp zstd -noappend -quiet
elif podman container exists hardarch-builder 2>/dev/null; then   # /srv/hardarch is /build in the builder
  W=$(mktemp -d /srv/hardarch/tmp-kboot.XXXXXX); cp -r "$T/sq" "$W/"
  podman exec hardarch-builder mksquashfs "/build/$(basename "$W")/sq" "/build/$(basename "$W")/probe.sfs" -comp zstd -noappend -quiet
  cp "$W/probe.sfs" "$T/ir/probe.sfs"; rm -rf "${W:?}"
else echo "no mksquashfs for the zstd probe" >&2; exit 2; fi
XATTR=unknown
case $SRC in *.pkg.tar.zst)
  HP=${SRC/linux-hardened-custom-/linux-hardened-custom-headers-}
  if [ -f "$HP" ]; then
    tar --zstd -xf "$HP" -C "$T" --wildcards 'usr/lib/modules/*/build/.config'
    grep -q '^CONFIG_SQUASHFS_XATTR=y' "$T"/usr/lib/modules/*/build/.config && XATTR=PASS || XATTR=FAIL
  fi ;;
esac
cat > "$T/ir/init" <<'INIT'
#!/bin/busybox sh
/bin/busybox --install -s /bin
mount -t proc proc /proc; mount -t sysfs sys /sys; mount -t devtmpfs dev /dev
r() { echo "RESULT $1 $2"; }
echo "=====ARCHVM-KBOOT-BEGIN====="
echo "kernel $(uname -r)"
[ "$(wc -l < /proc/modules)" = 0 ] && r modules-none PASS || r modules-none FAIL
ls /sys/class/net | grep -q '^eth0$' && r virtio-net PASS || r virtio-net FAIL
ip link set lo up; ip link set eth0 up
udhcpc -i eth0 -n -q -t 5 -s /bin/true >/tmp/dhcp 2>&1 && grep -q 'lease of' /tmp/dhcp && r dhcp PASS || r dhcp FAIL
# card*/device is the PCI function (driver virtio-pci, id 1af4:1050); the DRM driver itself reports in the kernel log
grep -qs 'PCI_ID=1AF4:1050' /sys/class/drm/card*/device/uevent && dmesg | grep -q 'Initialized virtio_gpu' && r virtio-gpu PASS || r virtio-gpu FAIL
grep -q virtio /sys/class/misc/hw_random/rng_available 2>/dev/null && r virtio-rng PASS || r virtio-rng FAIL
n=$(grep -l -i virtio /sys/class/input/input*/name 2>/dev/null | wc -l); [ "$n" -ge 2 ] && r virtio-input PASS || r virtio-input "FAIL($n)"
ls /dev/vport* >/dev/null 2>&1 && grep -q org.archvm.clip.0 /sys/class/virtio-ports/*/name && r virtio-serial PASS || r virtio-serial FAIL
for fs in squashfs overlay; do grep -qw $fs /proc/filesystems && r fs-$fs PASS || r fs-$fs FAIL; done
mount -t squashfs -o loop,ro /probe.sfs /mnt 2>/tmp/sqerr && grep -qx archvm-squashfs-ok /mnt/probe && r squashfs-zstd-mount PASS || r squashfs-zstd-mount "FAIL($(cat /tmp/sqerr))"
[ -e /sys/bus/usb ] && r no-usb FAIL || r no-usb PASS
grep -q ipe /sys/kernel/security/lsm 2>/dev/null || mount -t securityfs none /sys/kernel/security
echo "lsm $(cat /sys/kernel/security/lsm)"
grep -q selinux /sys/kernel/security/lsm && grep -q ipe /sys/kernel/security/lsm && r lsm PASS || r lsm FAIL
dmesg | grep -iE 'openpax|slab_virtual|SLAB_VIRTUAL|lockdown' | head -5
[ "$(cat /proc/sys/kernel/pax/softmode 2>/dev/null)" = 0 ] && r openpax-enforcing PASS || r openpax-enforcing "FAIL($(cat /proc/sys/kernel/pax/softmode 2>&1))"
dmesg | grep -qE 'Oops|BUG:|Kernel panic|WARNING:' && r clean-dmesg FAIL || r clean-dmesg PASS
echo "=====ARCHVM-KBOOT-END====="
poweroff -f
INIT
chmod 755 "$T/ir/init"
( cd "$T/ir" && find . | cpio -o -H newc --quiet | gzip -1 ) > "$T/initrd.gz"
timeout 180 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 1024 -nodefaults -no-reboot \
  -kernel "$K" -initrd "$T/initrd.gz" -append "console=ttyS0 panic=-1 ipv6.disable=1 quiet loglevel=4" \
  -display none -serial stdio -monitor none \
  -netdev user,id=n0 -device virtio-net-pci,netdev=n0 \
  -device virtio-vga -device virtio-keyboard-pci -device virtio-tablet-pci -device virtio-rng-pci \
  -device virtio-serial-pci -chardev null,id=c0 -device virtserialport,chardev=c0,name=org.archvm.clip.0 \
  > "$T/serial.log" 2>&1 || true
sed -n '/=====ARCHVM-KBOOT-BEGIN=====/,/=====ARCHVM-KBOOT-END=====/p' "$T/serial.log" | tr -d '\r'
echo "RESULT squashfs-xattr-config $XATTR (headers package)"
[ "$XATTR" = FAIL ] && exit 1
grep -q '=====ARCHVM-KBOOT-END=====' "$T/serial.log" || { echo "NO REPORT; serial tail:"; tail -30 "$T/serial.log"; exit 1; }
! grep -q 'RESULT .* FAIL' "$T/serial.log"
