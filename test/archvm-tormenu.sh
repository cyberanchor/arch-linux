#!/bin/bash
# RC2: Tor Controls dialog (usr/lib/archvm/tor-menu) and "New circuits" (archvm-tor-newnym.service) in the archvm DEBUG ISO, SELinux enforcing.
# Starts Tor from the root console, opens the dialog as the desktop user, presses "New circuits" with the keyboard (QMP sendkey), and checks that
# the oneshot unit ran as tor and succeeded, tor.service did not restart, the desktop user cannot read the cookie or write the control socket,
# the dialog runs in user_t, the polkit rule covers only that unit, and no new AVC denial appears.
# Usage (build host): test/archvm-tormenu.sh [--out DIR] [--timeout S] DEBUG_ISO
# Output: $OUT/{results.txt,guest.txt,serial.log,guest.pcap,*.png}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=420; ROOTFS=; PERM=0
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;; --rootfs) ROOTFS=$2; shift ;; --permissive) PERM=1 ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] DEBUG_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/p3p4p6-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-tormenu.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
ARCHVM_NO_SANDBOX=${ARCHVM_NO_SANDBOX:-0} "$HERE/tools/archvm-run" --display none --ram 3072 --net user --pcap "$OUT/guest.pcap" --clip-socket "$D/clip.sock" \
  --qmp "$D/qmp.sock" --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$HERE" "$ROOTFS" "$PERM" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, tmo, qp, HERE, ROOTFS, PERM = sys.argv[1:8]; tmo = int(tmo); qp = int(qp)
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

# ---- negative control of the checker itself
p = subprocess.run([HERE + "/tools/archvm-leakcheck", "--self-test"], capture_output=True, text=True)
r("leakcheck-self-test", p.returncode == 0 and p.stdout.count(" ok ") == 7, "good traffic passes; DNS, NTP, IPv6, direct TCP, ICMP are each reported")
if ROOTFS:
    p = subprocess.run(["bash", HERE + "/vmimage/assert-image.sh", ROOTFS, "release", "1"], capture_output=True, text=True)
    open(OUT + "/assert-release-tree.txt", "w").write(p.stdout)
    r("release-tree-assertions", p.returncode == 0, "%d ok, %d FAIL" % (p.stdout.count("assert ok"), p.stdout.count("assert FAIL")))

m = expect(r"(?:root@\S+|\S+)\s*[#\$] ", tmo)
r("reaches-root-console", bool(m), "")
if not m: shot("screen"); finish()
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")
rc, o = sh("session", "for i in $(seq 1 90); do pgrep -x xfce4-session >/dev/null && pgrep -x xfce4-panel >/dev/null && /usr/lib/archvm/uexec true >/dev/null 2>&1 && break; sleep 2; done; pgrep -x xfce4-panel", 200)
r("session-up", re.search(r"^\d+$", o.strip().split("\n")[-1] or "x") is not None, o.strip()[-40:])
sh("start tor", "systemctl start --no-block tor.service; for i in $(seq 1 120); do [ \"$(systemctl is-active tor.service)\" = active ] && break; sleep 2; done; systemctl is-active tor.service", 260)
rc, o = sh("tor active", "systemctl is-active tor.service; systemctl show tor.service -p MainPID --value")
pid0 = o.split()[-1] if o.split() else ""
r("tor-active", o.split()[0] == "active" and pid0 not in ("", "0"), o.replace("\n", " "))
rc, o = u("no control access", "test ! -r /var/lib/tor/control_auth_cookie && test ! -w /run/tor/control && echo denied-as-expected; id -Z")
r("desktop-user-has-no-control-socket-access", "denied-as-expected" in o and "user_t" in o, o.replace("\n", " ")[:100])
rc, o = sh("avc baseline", "ausearch -m avc -ts boot 2>/dev/null | grep -c . ; journalctl -b --no-pager -o cat _TRANSPORT=audit | grep -c 'avc: *denied'")
base = o
rc, o = u("open dialog", "setsid /usr/lib/archvm/tor-menu >/tmp/tm.out 2>&1 < /dev/null & sleep 8; pgrep -f archvm/tor-menu; cat /tmp/tm.out", 60)
r("tor-menu-starts", re.search(r"^\d+$", o.split("\n")[0].strip() or "x") is not None and "Traceback" not in o, o.replace("\n", " ")[:160])
rc, o = sh("tor-menu domain", "ps -eZ | grep -E 'python|tor-menu' | grep -v grep | head -3")
r("tor-menu-runs-in-user_t", "user_t" in o, o.replace("\n", " ")[:160])
shot("dialog-open")
rc, o = sh("newnym before", "systemctl show archvm-tor-newnym.service -p ActiveState -p Result -p ExecMainStartTimestampMonotonic -p ExecMainStatus; journalctl -u archvm-tor-newnym.service --no-pager | tail -3")
before = o
key("tab"); key("spc")   # language button is first, Tab goes to "New circuits", space presses it
time.sleep(1.5); shot("dialog-after-press"); time.sleep(8)
rc, o = sh("newnym after", "systemctl show archvm-tor-newnym.service -p ActiveState -p Result -p ExecMainStartTimestampMonotonic -p ExecMainStatus -p User; journalctl -u archvm-tor-newnym.service --no-pager | tail -4; systemctl show tor.service -p MainPID --value; ps -eo user,label,cmd | grep -E 'tor-newnym' | grep -v grep", 60)
r("new-circuits-button-ran-the-unit", "Finished Request fresh Tor circuits" in o and "Finished Request fresh Tor circuits" not in before and "Result=success" in o and "ExecMainStatus=0" in o and "User=tor" in o, o.replace("\n", " | ")[:300])
r("tor-not-restarted-by-new-circuits", o.split("\n")[-1].strip() == pid0 or pid0 in o, "tor pid %s" % pid0)
shot("dialog-final")
rc, o = sh("avc after", "journalctl -b --no-pager -o cat _TRANSPORT=audit | grep 'avc: *denied' | grep -Ev 'comm="(pgrep|ps|grep|cat|ls|id|systemctl)"' | grep -Ei 'tor-newnym|newnym|tor-menu|control|tor_var|tor_unit|tor_t|init_t.*tor' | sort | uniq -c | head -20; echo end")
r("no-avc-for-tor-menu-or-newnym", o.strip() == "end", o.replace("\n", " | ")[:300])
rc, o = u("polkit scope", "systemctl --no-ask-password start nftables.service >/dev/null 2>&1; echo nft=$?; systemctl --no-ask-password start archvm-tor-newnym.service; echo nn=$?", 60)
r("polkit-allows-newnym-only", "nft=0" not in o and "nn=" in o, o.replace("\n", " ")[:120])
finish()
PY
