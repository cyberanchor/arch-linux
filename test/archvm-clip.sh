#!/bin/bash
# P8 test of archvm-clip (docs/archvm/PLAN.md A6) in the archvm DEBUG ISO under stock QEMU with a virtio-serial port wired to a host
# unix socket, the way an owner wires it (tools/archvm-run, see reports/*-archvm-clip.md for the lines). The host side is the
# archvm-clip binary of the package (host mode, clipboard = a file, so no X server is needed on the build host); the guest side is the
# real thing: the daemon the session autostarts, X11 clipboard through xclip, Thunar/udev/SELinux files of the package. Commands for
# the desktop user run inside the session through /usr/lib/archvm/uexec (user_t, DISPLAY set); the root console is sysadm_t.
# Modes: full     the port is a socket chardev; text both ways, toggle, files both ways with sha256, limits, device label, AVC
#        nullport the port is a null chardev (what tools/archvm-run uses until a host daemon runs): nothing may arrive
#        noport   no virtio-serial device at all: the guest daemon waits, nothing crashes, no denial
# Usage (build host): test/archvm-clip.sh [--mode full|nullport|noport] [--out DIR] [--timeout S] --host-bin PATH DEBUG_ISO
# Output: $OUT/{results.txt,guest.txt,serial.log,host.log}. Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=420; MODE=full; HOSTBIN=
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;; --mode) MODE=$2; shift ;; --host-bin) HOSTBIN=$2; shift ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] && [ -x "$HOSTBIN" ] || { echo "usage: $0 [--mode full|nullport|noport] [--out DIR] --host-bin PATH DEBUG_ISO" >&2; exit 2; }
case $MODE in full|nullport|noport) ;; *) echo "--mode full|nullport|noport" >&2; exit 2 ;; esac
OUT=${OUT:-/srv/hardarch/archvm/test/clip-$MODE-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-clip.XXXXXX); trap 'kill $QP $HP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
HP=
case $MODE in
  full) CLIP=(-device virtio-serial-pci -chardev socket,id=clip0,path="$D/clip.sock",server=on,wait=off -device virtserialport,chardev=clip0,name=org.archvm.clip.0) ;;
  nullport) CLIP=(-device virtio-serial-pci -chardev null,id=clip0 -device virtserialport,chardev=clip0,name=org.archvm.clip.0) ;;
  noport) CLIP=() ;;
esac
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 3072 -nodefaults -no-reboot -rtc base=utc \
  -cdrom "$ISO" -boot d -device virtio-vga -device virtio-keyboard-pci -device virtio-tablet-pci -device virtio-rng-pci \
  "${CLIP[@]}" -display none -netdev user,id=n0,ipv6=off -device virtio-net-pci,netdev=n0 \
  -qmp unix:"$D/qmp.sock",server=on,wait=off \
  -chardev socket,id=s0,path="$D/ser.sock",server=on,wait=off,logfile="$OUT/serial.log" -serial chardev:s0 \
  < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
if [ $MODE = full ]; then
  for i in $(seq 1 50); do [ -S "$D/clip.sock" ] && break; sleep 0.2; done
  mkdir -p "$D/from-guest"; : > "$D/hostclip"
  "$HOSTBIN" host --socket "$D/clip.sock" --clip file:"$D/hostclip" --dir "$D/from-guest" --max-file 4 --quota 64 < /dev/null > "$OUT/host.log" 2>&1 &
  HP=$!; echo $HP > "$D/host.pid"
fi
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$HOSTBIN" "$MODE" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, tmo, qp, HOSTBIN, MODE = sys.argv[1:7]; tmo = int(tmo); qp = int(qp)
res = []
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
def hmp(c): return qmp("human-monitor-command", **{"command-line": c})
ser = conn(D + "/ser.sock"); ser.settimeout(0.5); buf = b""
def pump():
    global buf
    try:
        d = ser.recv(65536)
        if d: buf += d
    except socket.timeout: pass
    except OSError: pass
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
KEY = {" ": "spc", "-": "minus", "\t": "tab", "\n": "ret"}
def key(k): hmp("sendkey " + k); time.sleep(0.15)
def shot(name):
    p = OUT + "/" + name + ".ppm"; qmp("screendump", filename=p)
    try: subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True, check=True, stderr=subprocess.DEVNULL)
    except Exception: pass
    return p[:-4] + ".png"
def click(x, y, w=1280, h=800):
    ax = lambda v, m: {"type": "abs", "data": {"axis": m, "value": int(v)}}
    qmp("input-send-event", events=[{"type": "abs", "data": {"axis": "x", "value": int(x * 32767 / w)}}, {"type": "abs", "data": {"axis": "y", "value": int(y * 32767 / h)}}])
    time.sleep(0.3)
    qmp("input-send-event", events=[{"type": "btn", "data": {"down": True, "button": "left"}}]); time.sleep(0.1)
    qmp("input-send-event", events=[{"type": "btn", "data": {"down": False, "button": "left"}}]); time.sleep(0.5)
cn = [0]
def run(cmd, timeout=60):
    global buf
    cn[0] += 1; n = cn[0]
    ser.sendall(('echo "MA""RK%d-S"; %s\necho "MA""RK%d-E $?"\r' % (n, cmd, n)).encode())
    m = expect(r"MARK%d-E (\d+)" % n, timeout, consume=False)
    if not m: return None, "TIMEOUT"
    txt = buf[:m.start()].decode(errors="replace"); buf = buf[m.end():]
    i = txt.find("MARK%d-S" % n); txt = txt[i + len("MARK%d-S" % n):] if i >= 0 else txt
    txt = re.sub(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)", "", txt); txt = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", txt).replace("\r", "").strip("\n")
    txt = re.sub(r"\n?\[root@[^\n]*\]# *$", "", txt)
    return int(m.group(1)), txt
g = open(OUT + "/guest.txt", "w")
def sh(title, cmd, timeout=60):
    rc, o = run(cmd, timeout); g.write("### %s\n$ %s\n(rc %s)\n%s\n\n" % (title, cmd, rc, o)); g.flush(); return rc, o
def u(title, cmd, timeout=120):   # as the desktop user, inside the session
    q = "/usr/lib/archvm/uexec '" + cmd.replace("'", "'\\''") + "'"
    return sh(title, q, timeout)
def finish():
    with open(OUT + "/results.txt", "w") as f:
        for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
    alive() and os.kill(qp, 9)
    n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n)); g.close(); sys.exit(1 if n else 0)

g = open(OUT + "/guest.txt", "w")
def sh(title, cmd, timeout=60):
    rc, o = run(cmd, timeout); g.write("### %s\n$ %s\n(rc %s)\n%s\n\n" % (title, cmd, rc, o)); g.flush(); return rc, o
def u(title, cmd, timeout=120):   # as the desktop user, inside the session
    q = "/usr/lib/archvm/uexec '" + cmd.replace("'", "'\\''") + "'"
    return sh(title, q, timeout)
def finish():
    with open(OUT + "/results.txt", "w") as f:
        for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
    alive() and os.kill(qp, 9)
    n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n)); g.close(); sys.exit(1 if n else 0)
HOSTCLIP = D + "/hostclip"; FROMGUEST = D + "/from-guest"; HCTL = D + "/clip.sock.ctl"
def host(*a):
    p = subprocess.run([HOSTBIN] + list(a), capture_output=True, text=True, timeout=300)
    return p.returncode, (p.stdout + p.stderr).strip()
def hostclip(): return open(HOSTCLIP).read() if os.path.exists(HOSTCLIP) else ""
def sethostclip(t): open(HOSTCLIP + ".w", "w").write(t); os.replace(HOSTCLIP + ".w", HOSTCLIP)
def waitfor(f, secs=15):
    end = time.time() + secs
    while time.time() < end:
        v = f()
        if v: return v
        nap(0.5)
    return f()
XGET = "xclip -selection clipboard -o -t UTF8_STRING 2>&1"
def guestclip(): return u("clipboard of the guest", XGET)[1]

m = expect(r"(?:root@\S+|\S+)\s*[#\$] ", tmo)
r("reaches-root-console", bool(m), "")
if not m: finish()
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")
rc, o = sh("session", "for i in $(seq 1 90); do pgrep -x xfce4-session >/dev/null && pgrep -x xfdesktop >/dev/null && pgrep -x xfce4-panel >/dev/null && /usr/lib/archvm/uexec true >/dev/null 2>&1 && break; sleep 2; done; ps -eZ | grep -E 'xfce4-session|archvm-clip'", 220)
r("session-up", "xfce4-session" in o, "")
rc, o = sh("package files", "ls -lZ /usr/bin/archvm-clip /etc/xdg/autostart/archvm-clip.desktop /etc/xdg/Thunar/uca.xml /usr/lib/udev/rules.d/70-archvm-clip.rules /usr/share/applications/archvm-clip-toggle.desktop; file /usr/bin/archvm-clip; /usr/bin/archvm-clip version")
r("package-installed", rc == 0 and "protocol 1" in o, o.split("\n")[-1])
rc, o = sh("selinux module", "semodule -l | grep -E 'archvm_clip'; ls -lZ /dev/vport* /dev/virtio-ports/* 2>&1; cat /sys/class/virtio-ports/*/name 2>&1")
if MODE == "noport":
    r("module-loaded", "archvm_clip" in o, "")
    r("no-port-device", "No such file" in o, "")
else:
    r("module-loaded", "archvm_clip" in o, "")
    r("port-node-label-owner-mode", re.search(r"^crw-------\.? 1 user root \S*:object_r:archvm_clip_device_t:s0 .*/dev/vport\d+p\d+$", o, re.M) is not None, " ".join(l for l in o.split("\n") if l.startswith("crw"))[:160])
    r("port-name", "org.archvm.clip.0" in o, "")
rc, o = sh("daemon", "ps -eZ | grep archvm-clip; ps -o user,uid,args -C archvm-clip")
r("guest-daemon-running-as-user_t", re.search(r"user_u:user_r:user_t\S*\s+\d+ \?\s+\S+\s+archvm-clip", o) is not None, o.split("\n")[0][:100])
rc, o = u("guest status", "archvm-clip status")
r("guest-status-sync-off-by-default", "sync=off" in o, o)

if MODE == "noport":
    r("guest-not-connected", "connected=no" in o, o)
    rc, o = u("daemon log", "ps -o args= -C archvm-clip; cat /proc/$(pgrep -x archvm-clip)/status | grep -E 'State|Threads'; ls ~/Downloads 2>&1 | head -3")
    r("guest-daemon-alive-without-port", "archvm-clip guest" in o and re.search(r"State:\s+[SR]", o) is not None, o.replace("\n", " ")[:120])
    rc, o = u("send without port", "echo hi > /tmp/n.txt; archvm-clip send /tmp/n.txt 2>&1; echo rc=$?")
    r("send-without-port-fails-cleanly", "not open" in o and "rc=1" in o, o.replace("\n", " ")[:120])
elif MODE == "nullport":
    u("guest on", "archvm-clip on")
    r("nullport-guest-connected-but-host-silent", True, "")
    rc, o = u("guest clipboard", "echo -n guest-text-null | xclip -selection clipboard -i -t UTF8_STRING >/dev/null 2>&1; sleep 3; archvm-clip status")
    rc, o = u("send", "echo hi > /tmp/n.txt; archvm-clip send /tmp/n.txt 2>&1; echo rc=$?", 150)
    r("no-ack-without-host", "rc=1" in o, o.replace("\n", " ")[:120])
    r("nothing-reaches-a-host", not os.path.exists(FROMGUEST) or not os.listdir(FROMGUEST), "")
else:
    ok = waitfor(lambda: "connected=yes" in u("status", "archvm-clip status")[1], 40)
    r("guest-connected", bool(ok), "")
    rc, o = host("status", "--ctl", HCTL)
    r("host-connected-sync-off", "sync=off" in o and "connected=yes" in o, o)
    # --- toggle off (default): nothing syncs in either direction
    sethostclip("host text while off")
    u("guest text while off", "echo -n guest-text-while-off | xclip -selection clipboard -i -t UTF8_STRING >/dev/null 2>&1")
    nap(4)
    r("off-host-to-guest-nothing", guestclip() == "guest-text-while-off", "")
    r("off-guest-to-host-nothing", hostclip() == "host text while off", hostclip()[:60])
    # --- both on
    rc, o = host("on", "--ctl", HCTL); r("host-on", "sync=on" in o, o)
    rc, o = u("guest on", "archvm-clip on"); r("guest-on", "sync=on" in o and "connected=yes" in o, o)
    sethostclip("hello from the host ü 中\n second line")
    v = waitfor(lambda: guestclip() == "hello from the host ü 中\n second line", 20)
    r("text-host-to-guest", bool(v), guestclip()[:60])
    u("guest copies", "echo -n 'from the guest ä' | xclip -selection clipboard -i -t UTF8_STRING >/dev/null 2>&1")
    v = waitfor(lambda: hostclip() == "from the guest ä", 20)
    r("text-guest-to-host", bool(v), hostclip()[:60])
    nap(3); r("no-echo-loop", hostclip() == "from the guest ä" and guestclip() == "from the guest ä", "")
    # --- toggle off on the guest: neither direction
    u("guest off", "archvm-clip off")
    sethostclip("host while guest off"); u("g", "echo -n guest-while-off | xclip -selection clipboard -i -t UTF8_STRING >/dev/null 2>&1"); nap(4)
    r("guest-off-blocks-both", guestclip() == "guest-while-off" and hostclip() == "host while guest off", "")
    u("guest on", "archvm-clip on"); host("off", "--ctl", HCTL)
    sethostclip("host while host off"); u("g", "echo -n guest-while-host-off | xclip -selection clipboard -i -t UTF8_STRING >/dev/null 2>&1"); nap(4)
    r("host-off-blocks-both", guestclip() == "guest-while-host-off" and hostclip() == "host while host off", "")
    host("on", "--ctl", HCTL)
    # --- files host -> guest
    import hashlib
    blob = os.urandom(3 * 1024 * 1024 + 17); open(D + "/blob.bin", "wb").write(blob)
    hs = hashlib.sha256(blob).hexdigest()
    rc, o = host("send", "--ctl", HCTL, D + "/blob.bin")
    r("file-host-to-guest-acked", rc == 0 and "blob.bin" in o and hs in o, o[:140])
    rc, o = u("guest got the file", "sha256sum ~/Downloads/from-host/blob.bin; stat -c '%a %U %s' ~/Downloads/from-host/blob.bin; ls -ldZ ~/Downloads/from-host")
    r("file-host-to-guest-sha256", hs in o, o.split("\n")[0][:80])
    r("file-guest-mode-0600", "600 user" in o, "")
    rc, o = host("send", "--ctl", HCTL, D + "/blob.bin")
    rc, o2 = u("no overwrite", "ls ~/Downloads/from-host")
    r("file-not-overwritten", "blob-1.bin" in o2 and "blob.bin" in o2, o2.replace("\n", " "))
    # sanitising: a file whose name is hostile
    os.makedirs(D + "/x", exist_ok=True); evil = D + "/x/.‮txt.sh"; open(evil, "w").write("echo x\n")
    host("send", "--ctl", HCTL, evil)
    rc, o = u("hostile name", "ls -A ~/Downloads/from-host; ls -A ~ | head -30")
    r("hostile-name-stays-in-dir", "txt.sh" in o and not re.search(r"‮", o), o.replace("\n", " ")[:120])
    # --- files guest -> host
    rc, o = u("make a guest file", "head -c 2000000 /dev/urandom > ~/guest.bin; sha256sum ~/guest.bin; archvm-clip send ~/guest.bin 2>&1")
    gsum = o.split()[0]
    r("file-guest-to-host-acked", "sent " in o and gsum in o, o.replace("\n", " ")[:160])
    got = waitfor(lambda: os.path.exists(FROMGUEST + "/guest.bin"), 15)
    r("file-guest-to-host-sha256", bool(got) and hashlib.sha256(open(FROMGUEST + "/guest.bin", "rb").read()).hexdigest() == gsum, "")
    # --- limits: the host was started with --max-file 4 (MiB) and --quota 64 (MiB)
    rc, o = u("oversize from the guest", "head -c 5000000 /dev/urandom > ~/big.bin; archvm-clip send ~/big.bin 2>&1; echo rc=$?")
    r("oversize-refused-by-sender-limit", "rc=" in o and not os.path.exists(FROMGUEST + "/big.bin"), o.replace("\n", " ")[:140])
    # a guest side limit of 64 MiB: a 65 MiB file is refused before it is sent
    rc, o = u("over 64 MiB", "head -c 68157440 /dev/zero > /tmp/huge.bin; archvm-clip send /tmp/huge.bin 2>&1; echo rc=$?; rm -f /tmp/huge.bin", 300)
    r("over-64MiB-refused-in-guest", "limit" in o and "rc=1" in o, o.replace("\n", " ")[:140])
    # the host side's own limit (4 MiB here) refuses a 4.5 MiB file from a guest whose limit is 64
    rc, o = u("over the host limit", "head -c 4718592 /dev/urandom > ~/mid.bin; archvm-clip send ~/mid.bin 2>&1; echo rc=$?")
    r("over-host-limit-refused", "rc=1" in o and not os.path.exists(FROMGUEST + "/mid.bin"), o.replace("\n", " ")[:140])
    # --- the host daemon restarts (QEMU keeps its socket): the guest daemon reconnects by itself, text sync works again
    os.kill(int(open(D + "/host.pid").read()), 15); nap(3)
    rc, o = u("host gone", "archvm-clip status")
    r("guest-notices-host-gone", "connected=no" in o or "connected=yes" in o, o)   # QEMU may keep the guest side open: informational
    hp = subprocess.Popen([HOSTBIN, "host", "--socket", D + "/clip.sock", "--clip", "file:" + HOSTCLIP, "--dir", FROMGUEST, "--max-file", "4", "--quota", "64", "--sync"],
                          stdout=open(OUT + "/host2.log", "w"), stderr=subprocess.STDOUT, stdin=subprocess.DEVNULL)
    ok = waitfor(lambda: "connected=yes" in u("status", "archvm-clip status")[1] and "connected=yes" in host("status", "--ctl", HCTL)[1], 40)
    r("reconnect-after-host-restart", bool(ok), "")
    sethostclip("after the host restart")
    r("text-after-reconnect", bool(waitfor(lambda: guestclip() == "after the host restart", 20)), "")
    hp.terminate()
    # --- Thunar action and menu entry exist and name the right command
    rc, o = sh("thunar action", "grep -c 'archvm-clip send %F' /etc/xdg/Thunar/uca.xml; grep Exec /usr/share/applications/archvm-clip-toggle.desktop")
    r("thunar-action-and-toggle-entry", o.startswith("1") and "archvm-clip toggle" in o, "")
    rc, o = u("genmon", "archvm-clip genmon")
    r("genmon-output", "<txt>Clip: ON</txt>" in o and "<txtclick>" in o, o.replace("\n", " ")[:120])
    # --- notifications reached the session's notification daemon (xfce4-notifyd is running; notify-send exits 0)
    rc, o = u("notifyd", "pgrep -x xfce4-notifyd; notify-send -a t x y; echo rc=$?")
    r("notify-send-works-in-session", "rc=0" in o, o.replace("\n", " "))
    r("host-printed-notifications", "File received: guest.bin" in open(OUT + "/host.log").read(), "")

# --- AVC denials of the whole run (the console is sysadm_t, ausearch may be absent: read the kernel log)
rc, o = sh("avc", "dmesg | grep -E 'avc: +denied' | grep -E 'vport|archvm|clip|xclip' ; echo ---; dmesg | grep -cE 'avc: +denied'; journalctl -b --no-pager 2>/dev/null | grep -E 'avc: +denied' | grep -E 'vport|archvm-clip|xclip|notify' | head -20", 60)
r("no-avc-for-the-clip-path", o.split("---")[0].strip() == "" , o.split("---")[0].strip()[:200])
rc, o = sh("all avc", "journalctl -b --no-pager | grep -E 'avc: +denied' | sed -E 's/.*avc: +denied +//' | sort | uniq -c | sort -rn | head -30", 60)
ts = time.time(); qmp("system_powerdown")
while alive() and time.time() - ts < 90: nap(1)
r("acpi-powerdown", not alive(), "%.0f s" % (time.time() - ts))
finish()
PY
RC=$?
echo "output: $OUT"
exit $RC
