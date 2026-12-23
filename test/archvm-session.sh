#!/bin/bash
# RC2: session lifecycle in the archvm DEBUG ISO (SELinux enforcing): Log Out of the XFCE session must not strand the user (KI-AV-063).
# Logs out with xfce4-session-logout --logout as the desktop user and checks what LightDM does next (greeter dead end, or autologin again),
# then restart and shutdown through the same tool. Every state is recorded (loginctl, lightdm logs, screenshots, AVC).
# Usage (build host): test/archvm-session.sh [--out DIR] [--timeout S] [--only logout|restart|shutdown] DEBUG_ISO
# Output: $OUT/{results.txt,guest.txt,serial.log,guest.pcap,*.png}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=420; ROOTFS=; PERM=0; ONLY=logout
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --only) ONLY=$2; shift ;; --timeout) TMO=$2; shift ;; --rootfs) ROOTFS=$2; shift ;; --permissive) PERM=1 ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] DEBUG_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/p3p4p6-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-session.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
ARCHVM_NO_SANDBOX=${ARCHVM_NO_SANDBOX:-0} "$HERE/tools/archvm-run" --display none --ram 3072 --net user --pcap "$OUT/guest.pcap" --clip-socket "$D/clip.sock" \
  --qmp "$D/qmp.sock" --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$HERE" "$ROOTFS" "$PERM" "$ONLY" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, tmo, qp, HERE, ROOTFS, PERM, ONLY = sys.argv[1:9]; tmo = int(tmo); qp = int(qp)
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
def leak(pcap, relays, title):
    p = subprocess.run([HERE + "/tools/archvm-leakcheck", pcap, "--relays", relays], capture_output=True, text=True)
    open(OUT + "/leak-" + title + ".txt", "w").write(p.stdout + p.stderr); return p.returncode, p.stdout.strip().splitlines()[:6]


m = expect(r"(?:root@\S+|\S+)\s*[#\$] ", tmo)
r("reaches-root-console", bool(m), "")
if not m: shot("screen"); finish()
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")
SESSWAIT = "for i in $(seq 1 90); do pgrep -x xfce4-session >/dev/null && pgrep -x xfce4-panel >/dev/null && /usr/lib/archvm/uexec true >/dev/null 2>&1 && break; sleep 2; done; pgrep -x xfce4-panel"
rc, o = sh("session", SESSWAIT, 200)
r("session-up", re.search(r"^\d+$", o.strip().split("\n")[-1] or "x") is not None, o.strip()[-40:])
STATE = "loginctl list-sessions --no-legend; echo --; ps -eo pid,user,label,comm | grep -E 'xfce4-(session|panel)|lightdm|greeter|Xorg|xfwm' | grep -v grep; echo --; systemctl is-system-running; systemctl list-jobs --no-legend | head -5"
rc, o = sh("state before", STATE)
pan0 = re.findall(r"^\s*(\d+)\s+user\s+\S+\s+xfce4-panel$", o, re.M)
r("one-desktop-panel-running", len(pan0) == 1, "xfce4-panel pid %s" % pan0)
rc, o = sh("avc baseline", "journalctl -b --no-pager -o cat _TRANSPORT=audit | grep -c 'avc: *denied'")
avc0 = o.strip().split("\n")[-1]
AVCNEW = "journalctl -b --no-pager -o cat _TRANSPORT=audit | grep 'avc: *denied' | grep -v 'scontext=root:sysadm_r' | grep -Ev '\{ (siginh|rlimitinh|noatsecure|net_admin|sys_admin|bpf|mknod|dyntransition) \}' | grep -Ev 'comm=.(xfdesktop|gmain).*mount_runtime_t' | sed -E 's/pid=[0-9]+//; s/ino=[0-9]+//; s/ts=[0-9.]+//' | sort | uniq -c"
sh("avc list before", AVCNEW + " > /tmp/avc.before; wc -l < /tmp/avc.before")
shot("before")
sh("greeter config", "cat /etc/lightdm/lightdm.conf.d/50-archvm.conf; ls -l /var/log/lightdm/; rpm -q lightdm 2>/dev/null || pacman -Q lightdm 2>/dev/null || true")

if ONLY == "logout":
    rc, o = u("logout", "xfce4-session-logout --logout >/tmp/lo.out 2>&1; echo lo-rc=$?; cat /tmp/lo.out", 60)
    r("logout-command-accepted", "lo-rc=0" in o, o.replace("\n", " ")[:120])
    t0 = time.time(); seen = []
    for i in range(12):
        time.sleep(10)
        rc, o = sh("state t+%ds" % int((i + 1) * 10), STATE + "; echo; tail -n 5 /var/log/lightdm/lightdm.log 2>&1", 30)
        shot("after-logout-%02d" % ((i + 1) * 10))
        p1 = re.findall(r"^\s*(\d+)\s+user\s+\S+\s+xfce4-panel$", o, re.M)
        seen.append((p1, "lightdm-gtk-gre" in o))
        if p1 and p1 != pan0: break
    sh("lightdm logs", "for f in /var/log/lightdm/*.log; do echo == $f; tail -n 60 $f; done 2>&1; journalctl -b --no-pager -u lightdm | tail -40", 60)
    sh("pam/lightdm", "cat /etc/pam.d/lightdm /etc/pam.d/lightdm-greeter /etc/pam.d/lightdm-autologin 2>&1 | head -60; passwd -S user; getent group autologin nopasswdlogin", 30)
    rc, o = sh("state final", STATE)
    p1 = re.findall(r"^\s*(\d+)\s+user\s+\S+\s+xfce4-panel$", o, re.M)
    r("autologin-again-after-logout", bool(p1) and p1 != pan0 and "lightdm-gtk-gre" not in o, "xfce4-panel before %s after %s; (panel, greeter) progression %s" % (pan0, p1, seen[-3:]))
    rc, o = u("new session usable", "echo usable; id -Z", 40)
    r("new-session-usable", "usable" in o, o.replace("\n", " ")[:80])
    shot("final")
    rc, o = sh("avc after", AVCNEW + " > /tmp/avc.after; diff /tmp/avc.before /tmp/avc.after | grep '^>' | head -20; echo end", 60)
    r("no-new-avc-denial-from-logout", o.strip() == "end", o.replace("\n", " | ")[:300])
else:   # restart / shutdown: the VM must really reboot / power off
    cmd = {"restart": "--reboot", "shutdown": "--halt"}[ONLY]
    rc, o = u(ONLY, "xfce4-session-logout %s --fast >/tmp/lo.out 2>&1; echo lo-rc=$?; cat /tmp/lo.out" % cmd, 60)
    t0 = time.time()
    if ONLY == "shutdown":
        for i in range(60):
            if not alive(): break
            time.sleep(2)
        r("shutdown-powers-off-the-vm", not alive(), "qemu exited after %ds" % int(time.time() - t0))
    else:
        # archvm-run starts QEMU with -no-reboot: a guest reboot ends the QEMU process ("reboot: Restarting system" on the serial console)
        for i in range(60):
            pump()
            if not alive(): break
            time.sleep(2)
        pump()
        r("restart-reboots-the-vm", (b"Restarting system" in buf or not alive()) and not alive(), "reboot requested after %ds, qemu exited (-no-reboot); serial: %s" % (int(time.time() - t0), "Restarting system" if b"Restarting system" in buf else "n/a"))
finish()
PY
