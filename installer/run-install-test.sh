#!/bin/bash
# End-to-end test on the build host: install from the ISO into blank virtual disks
# (NVMe + USB stick), then boot the installed system from the stick (SeaBIOS =
# Legacy, like the laptop), unlock LUKS on the serial console, log in and check.
# Usage: [ISO=/path/to.iso] run-install-test.sh [legacy|uefi]   (default ISO: newest iso/hardarch-*.iso)
set -euo pipefail
MODE=${1:-legacy}
# an ISO variable that is set but empty (a glob that matched nothing) is an error: falling back to the default tested an old
# image of /srv/hardarch/iso instead of the hybrid one (2026-12-07)
[ "${ISO-unset}" != "" ] || { echo "ISO is set but empty" >&2; exit 2; }
export D=${HVM:-/srv/hardarch/vm}/inst; L=${HLOG:-/srv/hardarch/logs}; ISO=${ISO:-$(ls -t /srv/hardarch/iso/hardarch-*.iso | head -1)}
[ -f "$ISO" ] || { echo "no ISO: $ISO" >&2; exit 2; }
mkdir -p $D $L
LUKS=${LUKS:-correct horse battery staple 2026}   # any passphrase since 22e30ec; RC4 also installs with a weak one
UPW=${UPW:-Hq7-Rw2x!m}   # any user password since d8fb564; RC4 also installs with a weak one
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
# stage 1 boots the ISO through its own boot loader (SeaBIOS = syslinux, or OVMF = GRUB for uefi) and picks the menu entry
# "TEST unattended install" (6th entry, only in ISO_TEST=1 builds: Install mode + hardarch.answers=ANSWERS)
FWI=(); [ "$MODE" = uefi ] && { cp /usr/share/OVMF/OVMF_VARS_4M.fd $D/vars1.fd; FWI=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=$D/vars1.fd); }
FW=(); [ "$MODE" = uefi ] && FW=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=$D/vars.fd) && cp /usr/share/OVMF/OVMF_VARS_4M.fd $D/vars.fd
rm -f $D/mon1.sock
echo "== stage 1: unattended install from $ISO ($MODE, boot menu)"
( sleep ${MENU_WAIT:-9}; for k in down down down down down ret; do echo "sendkey $k" | socat - UNIX-CONNECT:$D/mon1.sock >/dev/null; sleep 0.3; done ) &
timeout 2400 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot "${FWI[@]}" \
  -drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd -device ide-cd,drive=cd,bootindex=0 \
  -drive file=$D/nvme.img,if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
  -device qemu-xhci -drive file=$D/stick.img,if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK \
  -drive file=$D/answers.img,if=none,id=an,format=raw -device usb-storage,drive=an,serial=ANSWERS \
  -vga std -monitor unix:$D/mon1.sock,server,nowait -display none -serial file:$L/install-stage1.log < /dev/null || true
grep -aE "hardarch-install finished|FATAL" $L/install-stage1.log | tail -3
echo "== stage 2: boot the installed system from the stick ($MODE)"
rm -f ${D}/s2.sock
timeout 900 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot "${FW[@]}" \
  -drive file=$D/nvme.img,if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
  -device qemu-xhci -drive file=$D/stick.img,if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK,bootindex=0 \
  -device usb-net,netdev=n0 -netdev user,id=n0 -vga std -display none \
  -monitor unix:${D}/s2mon.sock,server,nowait \
  -chardev socket,id=s0,path=${D}/s2.sock,server=on,wait=off,logfile=$L/install-stage2.log -serial chardev:s0 < /dev/null &
QP=$!
python3 -I - "$LUKS" "$UPW" <<'PY'
import shlex, socket, sys, time, re
luks, upw = sys.argv[1], sys.argv[2]
SU = "echo %s | sudo -S -p ''" % shlex.quote(upw)   # plain sudo: stays in staff_u:staff_r:staff_t (KI-ST-004), shown once
SA = SU + " -r sysadm_r -t sysadm_t"                # admin role: the checks below need it (staff_t cannot read the audit log,
                                                      # most of /usr for pacman -Qkk, unit states or the podman store)
time.sleep(2)
s = socket.socket(socket.AF_UNIX); s.connect(__import__("os").environ["D"] + "/s2.sock"); s.settimeout(1)
buf = b""
def expect(pat, timeout):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        try:
            d = s.recv(4096)
            if d: buf += d
        except socket.timeout:
            pass
        if re.search(pat.encode(), buf):
            m = re.search(pat.encode(), buf); buf = buf[m.end():]; return True
    return False
def send(x): s.sendall(x.encode() + b"\r")
ok = expect(r"(?i)passphrase", 240); print("luks prompt:", ok); send(luks)
ok = expect(r"login:", 240); print("login prompt:", ok)
time.sleep(30)          # let the desktop and services settle
send("tester"); expect(r"(?i)password:", 30); send(upw); expect(r"\$ ", 60)
cmds = ["echo ==MARK==; getenforce; id -Z", SA + " systemctl --failed --no-legend",   # staff_t: systemd silently skips units it may not see
        "echo ==SUDO-PLAIN==; " + SU + " id -Z",
        SA + " hardarch-status 2>&1 | head -60",
        SA + " sh -c 'echo ==AVC== $(id -Z); echo ausearch-stderr: $(ausearch -m AVC,USER_AVC -ts boot 2>&1 >/dev/null | head -2); echo avc-lines: $(ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep -c avc:)'",
        SA + " sh -c 'ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep -oE \"denied +\\{[^}]*\\} for .*tclass=[a-z_]+\" | sed -E \"s/pid=[0-9]+ //;s/ino=[0-9]+ //\" | sort | uniq -c | sort -rn | head -80'",
        "lsblk -o NAME,SIZE,TYPE,FSTYPE,MOUNTPOINTS", "findmnt -no OPTIONS /usr; findmnt -no OPTIONS /boot",
        "echo lockdown: $(cat /sys/kernel/security/lockdown); echo lkrg-module: $(grep -c '^lkrg ' /proc/modules)",
        SA + " sh -c 'echo failed-units: $(systemctl --failed --no-legend | wc -l); echo mmap-min: $(cat /proc/sys/vm/mmap_min_addr)'",
        SA + " sh -c 'echo ==PACMAN-CONF==; grep -vE \"^(#|$)\" /etc/pacman.conf; echo ==QKK==; pacman -Qkk 2>&1 | grep -vE \" 0 altered files$\" | head -60; echo ==QKK-RC==${PIPESTATUS[0]}; echo ==QKK-END=='",
        "echo ==LIVE-LEFT""OVERS==; getent passwd live; ls -d /usr/lib/hardarch/live /etc/systemd/system/hardarch-live* /etc/systemd/system/hardarch-install* /etc/systemd/journald.conf.d/99-hardarch-live.conf /usr/local/bin/hardarch-install /etc/lightdm/lightdm.conf.d/95-hardarch-live.conf 2>&1 | head; grep -c live /etc/selinux/hardarch/seusers; echo ==LIVE-E""ND==",
        SA + " sh -c 'echo ==IM""G==; ls -la /usr/share/hardarch/containers.sfs; findmnt /var/lib/hardarch/imagestore; podman images --format \"{{.Repository}}:{{.Tag}}\"; systemctl is-active hardarch-images var-lib-hardarch-imagestore.mount; journalctl -b -u hardarch-images --no-pager | tail -3; echo ==IMG-E""ND=='",
        "echo ==EN\"\"D=="]   # the typed line must not contain the marker itself (tty echo arrives before the output of slow commands)
for c in cmds:
    send(c); time.sleep(4)
expect(r"==END==\r?\n", 420); time.sleep(3)
send(SA + " systemctl poweroff")
time.sleep(5)
PY
echo "screendump $L/install-stage2.ppm" | socat - UNIX-CONNECT:${D}/s2mon.sock >/dev/null 2>&1 || true
wait $QP || true
cp $L/install-stage2.log $L/install-stage2-$MODE.log 2>/dev/null || true
sed -n '/==MARK==/,/==END==/p' $L/install-stage2.log | tr -d '\r' | tail -200
