#!/bin/bash
# KVM-guest checks of an archvm ISO (KI-AV-057, KI-AV-058): clocksource, PS/2 mouse, pointer events, a small timing loop.
# Needs an ISO with the root console on ttyS0 (debug or release-test flavour). Stock QEMU, KVM, no network.
# Usage (build host): test/archvm-kvmguest.sh --setup A|B [--out DIR] [--timeout S] [--cpu MODEL] ISO
#   A  tools/archvm-run defaults: q35, -cpu host, -smp 2, 4096 MB, virtio input only.
#   B  the owner's libvirt-like setup: -machine q35,hpet=off -cpu EPYC-Rome-v4 -smp 8 -m 6144, virtio-vga, qemu-xhci + usb-tablet,
#      implicit PS/2 mouse and keyboard (no virtio input). --cpu overrides the model (a host that cannot run EPYC-Rome-v4).
# Checks (the same list is run against an old ISO as a negative control; then the expectations are reversed by reading results.txt):
#   clocksource-kvm-clock, kvm-clock-in-dmesg, ps2-mouse-bound (B), desktop-up (Xorg running, screen not black),
#   pointer-rel-events-reach-guest (B: QMP input-send-event rel, counted on the guest's evdev node), timing numbers (guest.txt).
# Output: $OUT/{results.txt,guest.txt,serial.log,qemu-cmdline.txt,screen.png}. Exit 0 only if every check passes.
set -uo pipefail
SETUP=; OUT=; TMO=420; CPU=EPYC-Rome-v4
while [ $# -gt 0 ]; do case $1 in
  --setup) SETUP=$2; shift ;; --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;; --cpu) CPU=$2; shift ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 --setup A|B [options] ISO" >&2; exit 2; }
case $SETUP in A|B) ;; *) echo "--setup A|B" >&2; exit 2 ;; esac
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/kvmguest-$SETUP-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-kvmguest.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
if [ $SETUP = A ]; then
  Q=("$HERE/tools/archvm-run" --display none --net none --qmp "$D/qmp.sock" --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO")
  "$HERE/tools/archvm-run" --print --display none --net none "$ISO" > "$OUT/qemu-cmdline.txt"
else
  Q=(qemu-system-x86_64 -enable-kvm -machine q35,hpet=off -cpu "$CPU" -smp 8 -m 6144 -nodefaults -no-reboot -rtc base=utc
     -cdrom "$ISO" -boot d -device virtio-vga -device qemu-xhci -device usb-tablet -device virtio-rng-pci -display none
     -qmp unix:"$D/qmp.sock",server=on,wait=off -chardev socket,id=s0,path="$D/ser.sock",server=on,wait=off,logfile="$OUT/serial.log" -serial chardev:s0)
  printf '%q ' "${Q[@]}" > "$OUT/qemu-cmdline.txt"; echo >> "$OUT/qemu-cmdline.txt"
fi
"${Q[@]}" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$SETUP" <<'PY'
import base64, json, os, re, socket, struct, subprocess, sys, time
D, OUT, tmo, qp, SETUP = sys.argv[1:6]; tmo = int(tmo); qp = int(qp)
t0 = time.time(); res = []
def r(name, ok, detail=""):
    res.append((name, ok, detail)); print("RESULT %s %s %s" % (name, "PASS" if ok else "FAIL", detail), flush=True)
def alive():
    try: os.kill(qp, 0); return open("/proc/%d/stat" % qp).read().split()[2] != "Z"
    except OSError: return False
def conn(path, n=60):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(n):
        try: s.connect(path); return s
        except OSError: time.sleep(0.5)
    raise SystemExit("cannot connect " + path)
qs = conn(D + "/qmp.sock"); qf = qs.makefile("rw")
def qmp(cmd, **args):
    qf.write(json.dumps({"execute": cmd, "arguments": args}) + "\n"); qf.flush()
    while True:
        l = json.loads(qf.readline())
        if "return" in l or "error" in l: return l
qf.readline(); qmp("qmp_capabilities")
ser = conn(D + "/ser.sock"); ser.settimeout(0.5); buf = b""
def pump():
    global buf
    try:
        d = ser.recv(65536)
        if d: buf += d
    except (socket.timeout, OSError): pass
def nap(s):
    end = time.time() + s
    while time.time() < end: pump(); time.sleep(0.1)
def expect(pat, timeout, consume=True):
    global buf
    end = time.time() + timeout
    while time.time() < end and alive():
        pump(); m = re.search(pat.encode(), buf)
        if m:
            if consume: buf = buf[m.end():]
            return m
    pump(); m = re.search(pat.encode(), buf)
    if m and consume: buf = buf[m.end():]
    return m
cn = [0]
def run(cmd, timeout=60):
    global buf
    cn[0] += 1; n = cn[0]
    ser.sendall(('echo "MA""RK%d-S"; %s\necho "MA""RK%d-E $?"\r' % (n, cmd, n)).encode())
    m = expect(r"MARK%d-E (\d+)" % n, timeout, consume=False)
    if not m: return None, "TIMEOUT"
    txt = buf[:m.start()].decode(errors="replace"); buf = buf[m.end():]
    i = txt.find("MARK%d-S" % n)
    txt = txt[i + len("MARK%d-S" % n):] if i >= 0 else txt
    txt = re.sub(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)", "", txt)
    txt = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", txt).replace("\r", "").strip("\n")
    txt = re.sub(r"\n?\[root@[^\n]*\]# *$", "", txt)
    return int(m.group(1)), txt
g = open(OUT + "/guest.txt", "w")
def sh(title, cmd, timeout=60):
    rc, o = run(cmd, timeout); g.write("### %s\n$ %s\n(rc %s)\n%s\n\n" % (title, cmd, rc, o)); g.flush(); return rc, o
def finish(code):
    with open(OUT + "/results.txt", "w") as f:
        for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
    alive() and os.kill(qp, 9)
    n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n))
    sys.exit(1 if n or code else 0)
def shot(name):
    p = OUT + "/" + name + ".ppm"; qmp("screendump", filename=p)
    try: subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True, check=True, stderr=subprocess.DEVNULL)
    except Exception: pass
    return p[:-4] + ".png"

m = expect(r"\[root@\S+[^\]]*\]# ", tmo)
r("reaches-root-console", bool(m), "%.0f s after QEMU start" % (time.time() - t0))
if not m: open(OUT + "/serial-tail.txt", "wb").write(buf[-6000:]); finish(1)
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")

rc, o = sh("kernel", "uname -r; nproc; cat /proc/cmdline; grep -m1 'model name' /proc/cpuinfo")
rc, o = sh("clocksource", "cat /sys/devices/system/clocksource/clocksource0/current_clocksource; cat /sys/devices/system/clocksource/clocksource0/available_clocksource")
cs = o.strip().split("\n")[0].strip()
r("clocksource-kvm-clock", cs == "kvm-clock", "current_clocksource=%s; available: %s" % (cs, o.strip().split("\n")[-1].strip()))
rc, o = sh("dmesg clock", "dmesg | grep -iE 'kvm-clock|clocksource|kvm-guest|tsc:|hpet|PV spinlock|steal' | head -30")
r("kvm-clock-in-dmesg", "kvm-clock" in o, o.replace("\n", " | ")[:200])
rc, o = sh("input devices", "cat /proc/bus/input/devices; dmesg | grep -iE 'psmouse|i8042|ps/2|input:' | head -20")
ps2 = re.search(r"N: Name=\"([^\"]*(?:PS/2|ImPS)[^\"]*[Mm]ouse[^\"]*)\"[^\n]*\n(?:[^\n]+\n)*?H: Handlers=([^\n]*)", o)
mouse_ev = None
if ps2:
    mm = re.search(r"event(\d+)", ps2.group(2)); mouse_ev = mm.group(1) if mm else None
if SETUP == "B":
    r("ps2-mouse-bound", ps2 is not None and mouse_ev is not None, "name=%s handlers=%s" % ((ps2.group(1), ps2.group(2)) if ps2 else (None, None)))
else:
    g.write("(setup A: no PS/2 mouse expected; PS/2 mouse bound: %s)\n" % bool(ps2))
rc, o = sh("desktop", "pgrep -a Xorg | cut -c1-80; pgrep -x xfce4-session; pgrep -x lightdm | head -1; getenforce")
xorg = "Xorg" in o
# the desktop needs a while on a slow or busy host: poll the screen for up to 120 s (a black screen is a ~200 byte PNG)
tw = time.time(); size = 0
while True:
    time.sleep(5); png = shot("screen"); size = os.path.getsize(png) if os.path.exists(png) else 0
    if size > 20000 or time.time() - tw > 120: break
g.write("screen: %d bytes after %.0f s of polling\n" % (size, time.time() - tw))
sh("full dmesg", "dmesg > /tmp/dmesg.txt; wc -l /tmp/dmesg.txt; grep -iE 'kvm|pv |watchdog|tsc|clocksource|psmouse|input:' /tmp/dmesg.txt | head -40", 30)
r("desktop-up", xorg and size > 20000, "Xorg=%s, screenshot %d bytes" % (xorg, size))
if SETUP == "B":
    # guest side: count EV_REL events on the PS/2 mouse's evdev node for 12 s while the host injects 30 relative moves via QMP
    reader = ("import struct,sys,time\n"
              "f=open('/dev/input/event%s','rb',buffering=0);end=time.time()+14;n=0;sx=0;sy=0\n"
              "import os,select\n"
              "while time.time()<end:\n"
              " if select.select([f],[],[],0.5)[0]:\n"
              "  d=os.read(f.fileno(),24)\n"
              "  if len(d)==24:\n"
              "   t,c,v=struct.unpack('HHi',d[16:])\n"
              "   if t==2:\n"
              "    n+=1\n"
              "    if c==0: sx+=v\n"
              "    if c==1: sy+=v\n"
              "print('REL events',n,'sumx',sx,'sumy',sy)\n") % mouse_ev
    if mouse_ev:
        b = base64.b64encode(reader.encode()).decode()
        sh("start reader", "echo %s | base64 -d > /tmp/ev.py; (python3 -I /tmp/ev.py > /tmp/ev.out 2>&1 &); sleep 1; echo started" % b)
        for i in range(30):
            qmp("input-send-event", events=[{"type": "rel", "data": {"axis": "x", "value": 5}}, {"type": "rel", "data": {"axis": "y", "value": 3}}])
            time.sleep(0.1)
        time.sleep(1)
        rc, o = sh("reader result", "for i in $(seq 1 20); do [ -s /tmp/ev.out ] && break; sleep 1; done; cat /tmp/ev.out", 40)
        mm = re.search(r"REL events (\d+) sumx (-?\d+) sumy (-?\d+)", o)
        ok = bool(mm) and int(mm.group(1)) >= 30 and int(mm.group(2)) == 150 and int(mm.group(3)) == 90
        r("pointer-rel-events-reach-guest", ok, o.strip()[:150] + " (sent 30 x (+5,+3) with QMP input-send-event)")
        rc, o = sh("xdotool", "which xdotool; ls /usr/bin/xdotool 2>&1 | head -1")
    else:
        r("pointer-rel-events-reach-guest", False, "no PS/2 mouse event node")
# timing numbers (informational, no pass/fail): a clock_gettime loop and a syscall-heavy workload
timing = ("import time\n"
          "t=time.perf_counter();n=300000\n"
          "for _ in range(n): time.clock_gettime(time.CLOCK_MONOTONIC)\n"
          "a=time.perf_counter()-t\n"
          "t=time.perf_counter()\n"
          "for _ in range(n): time.time()\n"
          "b=time.perf_counter()-t\n"
          "print('clock_gettime MONOTONIC %.0f ns/call, time.time %.0f ns/call' % (a/n*1e9, b/n*1e9))\n")
b = base64.b64encode(timing.encode()).decode()
for i in range(2):
    rc, o = sh("timing run %d" % (i + 1), "echo %s | base64 -d > /tmp/t.py; python3 -I /tmp/t.py; s=$(date +%%s.%%N); dd if=/dev/zero of=/dev/null bs=1 count=300000 2>&1 | tail -1; e=$(date +%%s.%%N); echo workload dd-bs1 wall $(echo \"$e $s\" | awk '{printf \"%%.3f\", $1-$2}') s; grep -E '^(ctxt|intr)' /proc/stat | cut -c1-40" % b, 180)
    r("timing-run-%d" % (i + 1), "ns/call" in o, o.replace("\n", " | ")[:260])
sh("sync", "sync", 10)
time.sleep(2); ts = time.time(); qmp("system_powerdown")
while alive() and time.time() - ts < 90: nap(1)
r("acpi-powerdown-clean", not alive(), "%.0f s" % (time.time() - ts))
finish(0)
PY
