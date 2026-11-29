#!/bin/bash
# Boot the live ISO in QEMU through its real boot loader (BIOS = syslinux, UEFI = GRUB), pick a menu entry, set the live password
# at the prompt, log in on the LightDM greeter, then check the system on the serial console (login as live).
# Usage: ISO=/path/x.iso run-live-test.sh bios|uefi [live|liveram]   (needs an ISO built with ISO_TEST=1: console=ttyS0 + tty0)
# Output: $OUT/<mode>-<entry>/{serial.log,*.png,report.txt}.  Own state dir; one VM at a time.
set -uo pipefail
FW=${1:-bios}; ENTRY=${2:-live}
ISO=${ISO:?}; OUT=${OUT:-/srv/hardarch/live/vm/results}/$FW-$ENTRY; D=/srv/hardarch/live/vm/$FW-$ENTRY
RAM=${RAM:-6144}; PW='Live-pass-2026!x'
mkdir -p $OUT $D; rm -f $OUT/* /tmp/live-mon.sock /tmp/live-ser.sock
FWA=(); [ $FW = uefi ] && { cp /usr/share/OVMF/OVMF_VARS_4M.fd $D/vars.fd; FWA=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file=$D/vars.fd); }
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m $RAM -no-reboot "${FWA[@]}" \
  -drive file="$ISO",media=cdrom,readonly=on,if=none,id=cd -device ide-cd,drive=cd,id=cdrom0,bootindex=0 \
  -device virtio-net-pci,netdev=n0 -netdev user,id=n0 -vga std -display none \
  -monitor unix:/tmp/live-mon.sock,server,nowait \
  -chardev socket,id=s0,path=/tmp/live-ser.sock,server=on,wait=off,logfile=$OUT/serial.log -serial chardev:s0 < /dev/null &
QP=$!
echo $QP > $D/qemu.pid
python3 -I - "$FW" "$ENTRY" "$PW" "$OUT" <<'PY'
import socket, sys, time, re, subprocess
fw, entry, pw, out = sys.argv[1:5]
mon = socket.socket(socket.AF_UNIX); time.sleep(3); mon.connect("/tmp/live-mon.sock"); mon.settimeout(2)
def m(c):
    mon.sendall(c.encode() + b"\n"); time.sleep(0.25)
    try: mon.recv(65536)
    except Exception: pass
def key(*ks, d=0.8):
    for k in ks: m("sendkey " + k); time.sleep(0.12)
    time.sleep(d)
CH = {' ': 'spc', '-': 'minus', '!': 'shift-1', '_': 'shift-minus'}
def typ(t):
    for c in t:
        k = CH.get(c, ('shift-' + c.lower()) if c.isupper() else c)
        m("sendkey " + k); time.sleep(0.1)
def shot(n): m("screendump %s/%s.ppm" % (out, n))
ser = socket.socket(socket.AF_UNIX)
for _ in range(20):
    try: ser.connect("/tmp/live-ser.sock"); break
    except Exception: time.sleep(1)
ser.settimeout(1); buf = b""
def expect(pat, timeout):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        try:
            d = ser.recv(65536)
            if d: buf += d
        except socket.timeout: pass
        mm = re.search(pat.encode(), buf)
        if mm: buf = buf[mm.end():]; return True
    return False
def send(x): ser.sendall(x.encode() + b"\r")
order = ["live", "liveram", "liveshstk", "install", "installram", "testinstall"]
time.sleep(12); shot("menu")
down = order.index(entry)
for _ in range(down): key("down", d=0.3)
shot("menu-selected"); key("ret")
# the password prompt is on the VGA console (tty0 is the last console=)
time.sleep(60 if entry != "liveram" else 150); shot("prompt-wait")
t0 = time.time()
for _ in range(60):
    time.sleep(5)
    shot("p");
    r = subprocess.run(["pnmtopng", out + "/p.ppm"], capture_output=True)
    if time.time() - t0 > 60: break
typ(pw); key("ret", d=1); typ(pw); key("ret", d=3); shot("after-password")
time.sleep(50); shot("greeter")
typ(pw); key("ret", d=1); shot("greeter-typed")
time.sleep(60); shot("desktop")
# serial: login as live
send(""); ok = expect(r"login:", 30); print("serial login prompt:", ok)
send("live"); expect(r"(?i)password:", 15); send(pw); okk = expect(r"\$ ", 40); print("serial shell:", okk)
cmds = open(out + "/../cmds.sh").read().strip().split("\n") if False else []
send("bash -c 'echo ==MARK==' ; echo done")
time.sleep(2)
open(out + "/serial-ready", "w").write("ok" if okk else "fail")
# hand over: the test harness runs commands through this serial session
for line in open(out + "/../../checks.txt").read().strip().split("\n"):
    send(line); time.sleep(float(2.5))
send("echo ==END=="); expect(r"==END==", 120); time.sleep(2)
shot("final")
PY
echo "monitor still up; run eject/final steps via the harness; killing qemu $QP"
kill $QP 2>/dev/null; wait $QP 2>/dev/null
for f in $OUT/*.ppm; do pnmtopng "$f" > "${f%.ppm}.png" 2>/dev/null && rm -f "$f"; done
ls $OUT
