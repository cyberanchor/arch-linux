#!/bin/bash
# Interactive TUI test: boots the installer ISO in QEMU WITHOUT answers, drives the dialog
# screens with QEMU monitor "sendkey" and takes PNG screenshots of every screen.
# Usage: run-tui-test.sh ru|en [full]   (full = confirm YES and run the install; default stops at the summary)
# TUI_LUKS=passphrase (default: a strong one); TUI_WEAK=1 when it is weak: the installer warns and Enter (yes) accepts it;
# TUI_UPW=user password (default: Hq7-Rw2x!m; any non-empty one is accepted since d8fb564)
set -euo pipefail
LANGSEL=${1:-en}; FULL=${2:-}   # FULL=isousb: the ISO sits on a USB disk, booted with copytoram, offered as the boot stick
D=${HVM:-/srv/hardarch/vm}/tui; L=${HLOG:-/srv/hardarch/logs}/tui-$LANGSEL${FULL:+-$FULL}; ISO=${ISO:-$(ls -t /srv/hardarch/iso/hardarch-*.iso | head -1)}
mkdir -p $D $L; rm -f $L/*.png $L/*.ppm /tmp/hardarch-tui.sock
qemu-img create -q -f raw $D/nvme.img 40G; qemu-img create -q -f raw $D/stick.img 4G
mkdir -p $D/live; bsdtar -xf "$ISO" -C $D/live arch/boot/x86_64/vmlinuz-linux-hardened-custom arch/boot/x86_64/initramfs-linux-hardened-custom.img
LABEL=$(isoinfo -d -i "$ISO" 2>/dev/null | awk -F': ' '/Volume id/{print $2}')
if [ "$FULL" = isousb ]; then
  ISODEV=(-drive file="$ISO",format=raw,readonly=on,if=none,id=cd -device usb-storage,drive=cd,serial=ISOSTICK); EXTRA=copytoram; STICK=()
else
  ISODEV=(-drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd -device ide-cd,drive=cd); EXTRA=""
  STICK=(-drive file=$D/stick.img,if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK)
fi
timeout 1500 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6144 -no-reboot \
  -kernel $D/live/arch/boot/x86_64/vmlinuz-linux-hardened-custom -initrd $D/live/arch/boot/x86_64/initramfs-linux-hardened-custom.img \
  -append "$(cat /srv/hardarch/live/work/rootfs-hardarch/usr/lib/hardarch/cmdline) archisobasedir=arch archisolabel=$LABEL hardarch.mode=install systemd.unit=hardarch-install.target selinux=0 ${EXTRA:+copytoram=y} console=tty0 console=ttyS0,115200" \
  -device qemu-xhci "${ISODEV[@]}" \
  -drive file=$D/nvme.img,if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
  "${STICK[@]}" \
  -vga std -display none -monitor unix:/tmp/hardarch-tui.sock,server,nowait -serial file:$L/serial.log < /dev/null &
QP=$!
python3 -I - "$LANGSEL" "$L" "$FULL" <<'PY'
import os, socket, sys, time
lang, L, full = sys.argv[1:4]
s = socket.socket(socket.AF_UNIX); time.sleep(3); s.connect("/tmp/hardarch-tui.sock"); s.settimeout(2)
def mon(c):
    s.sendall(c.encode() + b"\n"); time.sleep(0.3)
    try: s.recv(65536)
    except Exception: pass
n = [0]
def shot(name):
    n[0] += 1; mon("screendump %s/%02d-%s.ppm" % (L, n[0], name)); time.sleep(1)
def key(*ks, d=1.5):
    for k in ks: mon("sendkey " + k); time.sleep(0.15)
    time.sleep(d)
CH = {' ': 'spc', '-': 'minus', '!': 'shift-1'}
def typ(t):
    for c in t:
        if c in CH: k = CH[c]
        elif c.isupper(): k = 'shift-' + c.lower()
        else: k = c
        mon("sendkey " + k); time.sleep(0.12)
    time.sleep(0.5)
time.sleep(150)  # boot + autologin + installer start
shot("language")
if lang == "en": key("down")
key("ret"); shot("system-disk")
if full == "isousb":
    key("ret"); shot("usb-list-with-iso"); key("ret"); shot("iso-usb-warning")
    key("ret"); shot("after-no-warning-back-to-list"); key("ret"); shot("iso-usb-warning-again")
    key("y"); shot("boot-mode-after-yes"); key("esc"); sys.exit(0)
key("down"); shot("system-disk-nvme-selected"); key("ret"); shot("usb")
key("ret"); shot("boot-mode")
key("down", "down"); key("ret"); shot("cipher")
key("ret"); shot("integrity")
key("ret"); shot("random-fill")
key("tab"); key("ret"); shot("passphrase")
luks = os.environ.get("TUI_LUKS", "correct horse battery staple 2026")
typ(luks); key("ret"); shot("passphrase-again")
typ(luks); key("ret")
if os.environ.get("TUI_WEAK") == "1": shot("weak-warning"); key("ret")    # "use this passphrase?" Enter = yes
shot("username")
key("ret"); shot("user-password")
upw = os.environ.get("TUI_UPW", "Hq7-Rw2x!m")
typ(upw); key("ret"); shot("user-password-again")
typ(upw); key("ret"); shot("hostname")
typ("tuibox"); key("ret"); shot("language-choice")
if lang == "en": key("down")
key("ret"); shot("tz-region")
key("ret"); shot("tz-city")
key("ret"); shot("summary")
key("ret"); shot("type-yes")
if full == "full":
    typ("YES"); key("ret"); time.sleep(20); shot("install-gauge")
    time.sleep(240); shot("install-late")
    time.sleep(120); shot("finish")
else:
    key("esc"); shot("after-cancel")
PY
mon() { echo "$1" | socat - UNIX-CONNECT:/tmp/hardarch-tui.sock >/dev/null 2>&1 || true; }
[ "$FULL" = full ] && { echo "== TUI install finished; boot the result is NOT part of this test"; }
mon quit; wait $QP || true
for f in $L/*.ppm; do pnmtopng "$f" > "${f%.ppm}.png" 2>/dev/null && rm "$f"; done; ls $L
