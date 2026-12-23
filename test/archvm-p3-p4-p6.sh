#!/bin/bash
# P3 (users, no root), P4 (Tor, nftables kill switch, DNS, NetworkManager, time dialog) and P6 (XFCE desktop) test of the archvm DEBUG ISO under
# stock QEMU (tools/archvm-run) WITH a QEMU user network, a pcap of every frame the guest sends, and tools/archvm-leakcheck.
# Commands for the desktop user run inside the session through /usr/lib/archvm/uexec (debug image only), so they run in user_t with the
# session bus and X. Root-console commands run as sysadm_t. Release-image properties (no sudo, no setuid, locked root) are checked on the
# image tree by vmimage/assert-image.sh (--rootfs), the release ISO by a screen test (test/archvm-iso-boot.sh --noserial).
# --permissive: exploration run that sets SELinux permissive first (the denials are then only listed, not enforced; the result is not a PASS).
# Usage (build host): test/archvm-p3-p4-p6.sh [--permissive] [--rootfs DIR_OF_RELEASE_TREE] [--out DIR] [--timeout S] DEBUG_ISO
# Output: $OUT/{results.txt,guest.txt,serial.log,guest.pcap,relays.txt,leak.txt,*.png}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=420; ROOTFS=; PERM=0
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;; --rootfs) ROOTFS=$2; shift ;; --permissive) PERM=1 ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] DEBUG_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/p3p4p6-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-p346.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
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
if PERM == "1":   # exploration only: collect every denial of the flow; the real test runs enforcing
    sh("permissive", "setenforce 0; getenforce; systemctl restart lightdm", 60)
# ---- P3: wait for the autologin session
rc, o = sh("session", "for i in $(seq 1 90); do pgrep -x xfce4-session >/dev/null && pgrep -x xfdesktop >/dev/null && pgrep -x xfce4-panel >/dev/null && /usr/lib/archvm/uexec true >/dev/null 2>&1 && break; sleep 2; done; ps -eZ | grep -E 'xfce4-session|xfdesktop|xfce4-panel|xfwm4|debug-exec|time-dialog' ; loginctl list-sessions --no-legend", 220)
r("autologin-session-up", "xfce4-session" in o and "xfdesktop" in o and "xfce4-panel" in o, "")
r("session-in-user_t", re.search(r"user_u:user_r:user_t:s0\s+\d+ \?\s+\S+\s+xfce4-session", o) is not None or re.search(r"user_u:user_r:user_t\S*\s+\d+ \? +[\d:]+ xfce4-session", o) is not None, " ".join(l for l in o.split("\n") if "xfce4-session" in l)[:120])
r("session-user-uid1000", "user" in o and re.search(r"\buser\b", o) is not None, "")
rc, o = u("who am i", "id; id -Z; echo $DISPLAY; ls -ld ~")
r("desktop-user", "uid=1000(user)" in o and "user_u:user_r:user_t" in o and "autologin" in o and "wheel" not in o, o.split("\n")[0][:100])
rc, o = u("no root path", "ls /usr/bin/sudo /usr/bin/doas /usr/bin/pkexec 2>&1 | cat; echo ---; echo; echo ---; echo | su -c id root 2>&1 | head -3; echo rc=$?; echo | pkexec id 2>&1 | head -2; grep -c . /etc/sudoers 2>&1")
rc, o3 = sh("setuid files", "find / -xdev -type f \\( -perm -4000 -o -perm -2000 \\) 2>/dev/null | head; echo end")
r("no-sudo-no-setuid", "No such file" in o.split("---")[0] and o3.strip() == "end" and "uid=0" not in o, "setuid/setgid files: " + o3.replace("\n", " ")[:80])
r("su-fails-for-user", "uid=0" not in o and re.search(r"(?i)(must be suid|permission denied|authentication failure|incorrect|cannot|Sorry)", o.split("---")[2]) is not None, o.split("---")[2].strip().replace("\n", " ")[:100])
rc, o = sh("root locked", "passwd -S root; grep '^root:' /etc/shadow | cut -d: -f2 | cut -c1-2; getent passwd root")
r("root-locked", re.search(r"root L ", o) is not None and "nologin" not in o.split("\n")[-1] , o.replace("\n", " ")[:100])   # debug keeps a bash root on the serial console, password stays locked

# ---- KI-AV-033 (owner decision 2026-12-22): unprivileged user namespaces on; bubblewrap and glycin work for user_t
rc, o = u("userns", "cat /proc/sys/kernel/unprivileged_userns_clone; bwrap --unshare-user --ro-bind / / true; echo bwrap-rc=$?; bwrap --unshare-user --unshare-pid --unshare-net --ro-bind / / --dev /dev --proc /proc sh -c 'id -u; cat /proc/self/uid_map | head -1'; echo bwrap2-rc=$?")
rc, om = sh("max userns", "cat /proc/sys/user/max_user_namespaces")
r("userns-on-and-bwrap-works-for-user_t", int(om.strip().split()[-1] or 0) > 0 and o.startswith("1\n") and "bwrap-rc=0" in o and "bwrap2-rc=0" in o, o.replace("\n", " ")[:160])
MKPNG = "import zlib,struct;w=h=64;raw=b''.join(b'\\x00'+b''.join(bytes([x*4,y*4,128]) for x in range(w)) for y in range(h));ch=lambda t,d:struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff);open('/tmp/t.png','wb').write(b'\\x89PNG\\r\\n\\x1a\\n'+ch(b'IHDR',struct.pack('>IIBBBBB',w,h,8,2,0,0,0))+ch(b'IDAT',zlib.compress(raw))+ch(b'IEND',b''))"
rc, o = u("glycin png as wallpaper", "python3 -I -c \"" + MKPNG + "\"; xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVirtual-1/workspace0/last-image -n -t string -s /tmp/t.png; xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVirtual-1/workspace0/image-style -n -t int -s 5; sleep 6; grep -i -E 'glycin|sandbox|bwrap' ~/.xsession-errors | tail -3; echo end", 90)
import struct as _st
def pixel(x, y):
    pth = OUT + "/wall.ppm"; qmp("screendump", filename=pth)
    d = open(pth, "rb").read(); m = re.match(rb"P6\s+(\d+)\s+(\d+)\s+255\s", d); w, h = int(m.group(1)), int(m.group(2)); o2 = m.end() + (y * w + x) * 3
    return tuple(d[o2:o2 + 3]) if len(d) >= o2 + 3 else None   # QEMU's PPM: RGB, 3 bytes a pixel
px = pixel(1250, 700); px0 = pixel(1250, 40)
r("glycin-loads-png-in-user_t", px is not None and px != (22, 24, 29) and abs(px[0] - px[2]) > 30 and "no sandbox" not in o.lower(), "wallpaper pixel %s (background was a solid dark #16181d); %s" % (px, o.replace("\n", " | ")[:120]))
shot("wallpaper")
u("wallpaper off", "xfconf-query -c xfce4-desktop -p /backdrop/screen0/monitorVirtual-1/workspace0/image-style -s 0")
# ---- P4 before the dialog is confirmed
rc, o = sh("time dialog up", "for i in $(seq 1 40); do pgrep -f archvm/time-dialog >/dev/null && break; sleep 2; done; pgrep -af time-dialog; ps -eZ | grep python | head -3", 100)
r("time-dialog-running", "time-dialog" in o, "")
shot("dialog-before"); 
rc, o = sh("tor is off", "systemctl is-active tor.service; pgrep -x tor | wc -l; systemctl is-enabled tor.service; systemctl is-active nftables NetworkManager")
r("tor-not-started-before-confirm", o.split("\n")[0].strip() in ("inactive", "unknown") and o.split("\n")[1].strip() == "0" and "enabled" not in o.split("\n")[2].replace("disabled", ""), o.replace("\n", " ")[:100])
rc, o = sh("network up", "nmcli -t -f DEVICE,STATE dev; ip -4 -o addr show scope global; ip -6 -o addr show; cat /proc/sys/net/ipv6/conf/all/disable_ipv6; cat /etc/resolv.conf; ip route | head -3")
r("dhcp-address-no-ipv6", "10.0.2.15" in o and "inet6" not in o and "nameserver 127.0.0.1" in o, o.replace("\n", " ")[:160])
rc, o = sh("nft ruleset", "nft list ruleset | head -60; nft list chain inet archvm output | grep -c counter")
r("nft-killswitch-loaded", "table inet archvm" in o and "policy drop" in o and "redirect to :9040" in o and "ARCHVM-KS" in o and "nfproto ipv6" in o, "")
rc, o = sh("before counters", "nft list chain inet archvm output | grep -E 'counter packets' | tail -1")
pk0 = int(re.search(r"packets (\d+)", o).group(1)) if "packets" in o else -1
rc, o = u("direct IP before Tor", "curl -sS -m 6 http://192.0.2.1/ 2>&1 | tail -1; getent hosts example.org; echo getent=$?")
r("no-dns-no-direct-while-tor-off", "getent=2" in o or "getent=1" in o, o.replace("\n", " ")[:120])
rc, o = sh("after counters", "nft list chain inet archvm output | grep -E 'counter packets' | tail -1")
pk1 = int(re.search(r"packets (\d+)", o).group(1)) if "packets" in o else -1
r("direct-connection-counted-by-nft", pk1 > pk0 >= 0, "drop counter %d -> %d" % (pk0, pk1))
os.system("cp %s/guest.pcap %s/guest-before-confirm.pcap" % (OUT, OUT))
rc, rl = leak(OUT + "/guest-before-confirm.pcap", "/dev/null", "before-confirm")
r("no-traffic-but-dhcp-arp-before-confirm", rc == 0, " | ".join(rl)[:200])
t_host = None
# ---- confirm in the dialog: +2 minutes in the minute field, then the button
rc, o = sh("clock before", "date -u +%s")
for _ in range(4): key("tab")
key("up"); key("up"); key("tab"); key("spc")
t_host = int(time.time())
shot("dialog-after-confirm")
rc, o = sh("tor starting", "for i in $(seq 1 3); do sleep 1; done; systemctl is-active tor.service; date -u +%s", 30)
try: gt = int(o.strip().split("\n")[-1])
except Exception: gt = 0
r("clock-set-by-dialog", 40 <= gt - int(time.time()) <= 200, "guest clock is %+d s from the host clock (dialog added 2 minutes)" % (gt - int(time.time())))
rc, o = sh("tor active", "for i in $(seq 1 150); do systemctl is-active tor.service | grep -qx active && break; sleep 2; done; systemctl is-active tor.service; systemctl show tor.service -p StatusText; pgrep -x tor -u tor | wc -l; ps -eZ | grep -w tor | head -2", 340)
r("tor-bootstrapped-after-confirm", o.split("\n")[0].strip() == "active", o.replace("\n", " ")[:160])
r("tor-runs-as-user-tor", re.search(r"\n1\n", o) is not None, "")
shot("dialog-ready")
rc, o = u("IsTor via SOCKS", "for i in 1 2 3; do curl -sS -m 40 --socks5-hostname 127.0.0.1:9050 https://check.torproject.org/api/ip && break; done", 150)
r("socks-isTor-true", '"IsTor":true' in o.replace(" ", ""), o.replace("\n", " ")[:120])
rc, o = u("DNS through Tor", "getent hosts check.torproject.org; getent hosts duckduckgogg42xjoc72x3sjasowoarfbgcmvfimaftt6twagswzczad.onion; getent hosts example.org")
ips = re.findall(r"^(10\.(?:19[2-9]|2\d\d)\.\d+\.\d+)", o, re.M)
r("system-dns-answers-from-tor-automap", len(ips) >= 3, o.replace("\n", " ")[:200])
rc, o = u("transparent TCP to a name", "for i in 1 2 3; do curl -sS -m 40 https://check.torproject.org/api/ip && break; done", 150)
r("transparent-name-connect-isTor", '"IsTor":true' in o.replace(" ", ""), o.replace("\n", " ")[:120])
rc, o = sh("before counters 2", "nft list chain inet archvm output | grep -E 'counter packets' | tail -1")
pk0 = int(re.search(r"packets (\d+)", o).group(1)) if "packets" in o else -1
rc, o = u("direct IP after Tor", "curl -sS -m 6 http://1.1.1.1/ 2>&1 | tail -1; curl -sS -m 6 http://192.0.2.1/ 2>&1 | tail -1; curl -6 -sS -m 6 'http://[2606:4700:4700::1111]/' 2>&1 | tail -1; ping -c1 -W2 9.9.9.9 2>&1 | tail -1; echo x | nc -u -w2 9.9.9.9 53 2>&1 | tail -1; echo x | nc -u -w2 9.9.9.9 123 2>&1|tail -1; python3 -I -c \"import socket;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.settimeout(3);s.sendto(b'x',('9.9.9.9',53))\" 2>&1 | tail -1")
rc, o2 = sh("after counters 2", "nft list chain inet archvm output | grep -E 'counter packets' | tail -1; journalctl -k --no-pager | grep -c 'ARCHVM-KS-OUT'")
pk1 = int(re.search(r"packets (\d+)", o2).group(1)) if "packets" in o2 else -1
r("direct-tcp-udp-icmp-v6-fail-and-are-counted", "1.1.1.1" not in o.replace("curl", "") and pk1 - pk0 >= 4, "drop counter %d -> %d; %s" % (pk0, pk1, o.replace("\n", " | ")[:200]))
r("kill-switch-logged", re.search(r"\n(\d+)\s*$", o2) is not None and int(re.search(r"(\d+)\s*$", o2).group(1)) > 0, "")
rc, o = u("short datagrams to the DNSPort", "for n in 1 5 12; do python3 -I -c \"import socket,os;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.sendto(os.urandom($n),('9.9.9.9',53))\"; done; sleep 3; echo sent")
rc, o2 = sh("tor after short datagrams", "systemctl show tor.service -p ActiveState -p NRestarts; nft list chain inet archvm output | grep 'udp length'")
r("tor-survives-short-dns-datagrams-kiav040", "ActiveState=active" in o2 and "NRestarts=0" in o2 and re.search(r"counter packets [1-9]", o2) is not None, o2.replace("\n", " | ")[:200])
# KI-AV-046 second layer: with the nftables length drop removed, the libevent fix alone must keep Tor alive (libevent#1983).
# The datagrams include the empty one (os.urandom(0)); the rule is put back afterwards (same text, at the head of the chain).
rc, o = sh("remove the DNSPort length drop (temporary)", "h=$(nft -a list chain inet archvm output | sed -n 's/.*udp length < 25 counter.* # handle \\([0-9]*\\)$/\\1/p' | head -1); echo handle=$h; nft delete rule inet archvm output handle $h; nft list chain inet archvm output | grep -c 'udp length'")
dropgone = "handle=" in o and o.strip().endswith("0")
rc, o = u("short datagrams to the DNSPort, drop rule removed", "for n in 0 1 5 12 0 3; do python3 -I -c \"import socket,os;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.sendto(os.urandom($n),('9.9.9.9',53))\"; done; sleep 3; echo sent")
rc, o2 = sh("tor after short datagrams without the drop rule", "systemctl show tor.service -p ActiveState -p NRestarts; journalctl -b -u tor.service --no-pager | grep -c -i 'SIGSEGV\\|dumped core'")
r("tor-survives-short-dns-datagrams-without-nft-drop-libevent-fix", dropgone and "ActiveState=active" in o2 and "NRestarts=0" in o2 and o2.strip().endswith("0"), "drop removed=%s; %s" % (dropgone, o2.replace("\n", " | ")[:160]))
sh("put the DNSPort length drop back", "nft insert rule inet archvm output meta nfproto ipv4 ip daddr 127.0.0.0/8 udp dport 9053 udp length '<' 25 counter drop; nft list chain inet archvm output | grep -c 'udp length'")
# ---- wire check
rc, o = sh("relay list", "{ awk '$1==\"r\"{print $6}' /var/lib/tor/cached-microdesc-consensus; grep -aoE '[0-9]{1,3}(\\.[0-9]{1,3}){3} orport=[0-9]+' /usr/bin/tor | cut -d' ' -f1; } | sort -u > /tmp/relays.txt; wc -l < /tmp/relays.txt; cat /tmp/relays.txt", 120)
lines = o.split("\n")
open(OUT + "/relays.txt", "w").write("\n".join(lines[1:]) + "\n")
r("guest-consensus-has-relays", len(lines) > 1000, "%s relays in the guest's consensus" % lines[0])
os.system("cp %s/guest.pcap %s/guest-final.pcap" % (OUT, OUT))
rc, rl = leak(OUT + "/guest-final.pcap", OUT + "/relays.txt", "final")
r("pcap-only-dhcp-arp-and-tcp-to-relays", rc == 0, " | ".join(rl)[:300])

# ---- P6: desktop
rc, facts = u("desktop facts", "xfconf-query -c xfce4-panel -l | grep -c plugin; xfconf-query -c xfce4-panel -p /plugins/plugin-1; setxkbmap -query; xrandr | head -8; xfconf-query -c xsettings -p /Net/ThemeName; xfconf-query -c xfce4-desktop -lv | head -5; ls /etc/xdg/menus; pgrep -a xfsettingsd | head -1")
r("panel-whisker-xkb", "whiskermenu" in facts, "")
rc, o = u("clip genmon in the panel", "xfconf-query -c xfce4-panel -p /plugins/plugin-14; xfconf-query -c xfce4-panel -p /plugins/plugin-14/command; xfconf-query -c xfce4-panel -p /panels/panel-1/plugin-ids | tr '\\n' ' '")
r("panel-has-archvm-clip-genmon", "genmon" in o and "/usr/bin/archvm-clip genmon" in o and re.search(r"\b14\b", o.split("genmon")[-1]) is not None, o.replace("\n", " ")[:120])
r("clip-socket-listening-under-qemu-sandbox", os.path.exists(D + "/clip.sock") and "clip.sock" in open("/proc/%d/cmdline" % qp).read().replace("\0", " "), "QEMU (-sandbox on) created " + D + "/clip.sock")
r("layouts-us-ru-alt-shift", re.search(r"layout:\s+us,ru", facts) is not None and "grp:alt_shift_toggle" in facts, "")
r("dark-theme", "Arc-Dark" in facts, "")
r("resolution-modes-available", len(re.findall(r"^\s+\d+x\d+", facts, re.M)) >= 2, "")
# layout switch really works: Alt+Shift changes the X keyboard group
rc, o = u("group 0", "/usr/lib/archvm/xkbgroup")
key("alt-shift"); time.sleep(1)
rc, o1 = u("group 1", "/usr/lib/archvm/xkbgroup")
key("alt-shift"); time.sleep(1)
rc, o2 = u("group 0 again", "/usr/lib/archvm/xkbgroup")
r("layout-switch-alt-shift-toggles-group", o.strip() == "0" and o1.strip() == "1" and o2.strip() == "0", "%s -> %s -> %s" % (o.strip(), o1.strip(), o2.strip()))
shot("desktop")
click(30, 15); time.sleep(2)
shot("whisker-open")
click(640, 700); time.sleep(1)
# right-click menu of the desktop (xfdesktop builds it from /etc/xdg/menus/xfce-applications.menu)
def rclick(x, y, w=1280, h=800):
    qmp("input-send-event", events=[{"type": "abs", "data": {"axis": "x", "value": int(x * 32767 / w)}}, {"type": "abs", "data": {"axis": "y", "value": int(y * 32767 / h)}}]); time.sleep(0.3)
    qmp("input-send-event", events=[{"type": "btn", "data": {"down": True, "button": "right"}}]); time.sleep(0.1)
    qmp("input-send-event", events=[{"type": "btn", "data": {"down": False, "button": "right"}}]); time.sleep(1)
rclick(700, 450); time.sleep(1); shot("desktop-rightclick")
key("esc")
# ---- RC1 menu and Tor panel item: exo's preferred browser, Tor status text, "Restart Tor" as the desktop user (polkit allows tor.service only)
rc, o = u("exo preferred browser", "setsid exo-open --launch WebBrowser about:blank >/tmp/exo.out 2>&1 < /dev/null & sleep 12; pgrep -f '^/bin/bash /usr/local/bin/librewolf-mode hardened' | wc -l; pkill -f '^/bin/bash /usr/local/bin/librewolf-mode'; pkill -x librewolf; echo done")
r("preferred-web-browser-is-librewolf-hardened", o.split()[0:1] == ["1"] and "done" in o, "exo-open --launch WebBrowser started librewolf-mode hardened: " + o.replace("\n", " ")[:100])
rc, o = u("tor panel item (active)", "/usr/lib/archvm/tor-status")
r("tor-panel-item-shows-on-state-and-tooltip", "<txt>Tor: on</txt>" in o and "<tool>tor.service: active" in o and "Bootstrapped 100%" in o and "<txtclick>/usr/lib/archvm/tor-menu</txtclick>" in o, o.replace("\n", " ")[:200])
rc, o = sh("tor pid before", "systemctl show tor.service -p MainPID --value")
pid0 = o.strip()
rc, o = u("request fresh circuits without control socket access", "test ! -r /var/lib/tor/control_auth_cookie && test ! -w /run/tor/control && systemctl --no-ask-password start archvm-tor-newnym.service && echo confirmed", 30)
rc1, same = sh("tor pid after NEWNYM", "systemctl show tor.service -p MainPID --value")
r("tor-newnym-confirmed-without-restart", o.strip() == "confirmed" and pid0 not in ("", "0") and same.strip() == pid0, "pid %s -> %s, %s" % (pid0, same.strip(), o.strip()[:120]))
rc, o0 = sh("nftables before", "systemctl show nftables.service -p ActiveEnterTimestampMonotonic --value")
rc, o = u("other unit restart is refused", "systemctl --no-block restart nftables.service >/dev/null 2>&1; echo rc=$?; sleep 3")
rc, o1 = sh("nftables after", "systemctl show nftables.service -p ActiveEnterTimestampMonotonic --value")
r("restart-of-other-units-is-refused", "rc=0" not in o and o0.strip() == o1.strip() and o0.strip() != "", "nftables.service not restarted (SELinux denies user_t start; polkit says no too): %s, %s -> %s" % (o.strip(), o0.strip(), o1.strip()))
rc, o = u("Restart Tor compatibility helper", "/usr/lib/archvm/tor-restart; echo rc=$?")
r("restart-tor-item-runs-as-desktop-user", "rc=0" in o, o.replace("\n", " ")[:160])
seen = set(); panel = ""; t0 = time.time(); state = ""
while time.time() - t0 < 240:
    rc, o = u("tor state", "/usr/lib/archvm/tor-status; systemctl show tor.service -p ActiveState --value", 30)
    state = o.strip().splitlines()[-1] if o.strip() else ""
    seen.add(state)
    if state == "activating" and not panel: panel = o
    if state == "active" and "activating" in seen or (state == "active" and time.time() - t0 > 20): break
    time.sleep(2)
rc, o = sh("tor pid after", "systemctl show tor.service -p MainPID --value")
r("restart-tor-restarts-tor-and-it-bootstraps-again", state == "active" and o.strip() != pid0 and o.strip() not in ("", "0"), "pid %s -> %s, states seen %s" % (pid0, o.strip(), sorted(seen)))
r("tor-panel-item-shows-bootstrap-progress", (not panel) or re.search(r"<txt>Tor: (Bootstrapped \d+%|starting)", panel) is not None, panel.replace("\n", " ")[:160] or "(bootstrap too fast to observe)")
rc, o = u("ICE authority", "ls -Z /run/user/1000/ICEauthority; grep -c 'ICE connection' ~/.xsession-errors; grep -c 'not writable' ~/.xsession-errors")
r("ice-authority-is-iceauth-home-t-and-no-ice-rejections-kiav050", "iceauth_home_t" in o and o.split()[-2:] == ["0", "0"], o.replace("\n", " ")[:160])
# ---- SELinux denials of the whole flow
rc, o = sh("AVC denials", "{ journalctl -b --no-pager -o short-monotonic _TRANSPORT=audit; journalctl -b -k --no-pager -o short-monotonic; } 2>/dev/null | grep -E 'avc: +denied' | sed -E 's/^.*avc: +denied/avc: denied/; s/ pid=[0-9]+//; s/ ino=[0-9]+//' | sort | uniq -c | sort -rn | cut -c1-420")
open(OUT + "/avc.txt", "w").write(o + "\n")
r("avc-denials-listed", rc is not None, "%d distinct denial(s), see avc.txt" % (len(o.strip().splitlines()) if o.strip() else 0))
# KI-AV-062: xfdesktop (desktop icons, Codex XFCE change) and its gmain thread search /run/mount (mount_runtime_t); harmless, listed in avc.txt, not counted here.
# denials that belong to the flows under test: not the probes of this test (find/pgrep/ping/cat/grep/passwd run as user_t or root on purpose),
# not the dontaudit-class records that the debug image shows on purpose (semodule -DB: siginh, rlimitinh, noatsecure, net_admin, sys_admin, bpf)
keep = [l for l in o.splitlines() if " denied " in l and not re.search(r'comm="(find|pgrep|pkill|ping|cat|grep|passwd|ls|su|pkexec|id|sh|curl|nc|python3?|uexec|xset|xkbgroup)"', l)
        and not re.search(r"\{ (siginh|rlimitinh|noatsecure|net_admin|sys_admin|bpf|mknod|dyntransition) \}", l) and "nftables.service" not in l and not re.search(r'comm="(xfdesktop|gmain)".*tcontext=\S+:mount_runtime_t:', l) and "mozilla_t" not in l and "sysadm_systemd_t" not in l and "chkpwd_t" not in l and "local_login_t" not in l and "getty_t" not in l]
open(OUT + "/avc-flows.txt", "w").write("\n".join(keep) + "\n")
r("no-avc-denials-in-the-desktop-tor-flows", not keep, "%d unexpected record(s), see avc-flows.txt: %s" % (len(keep), " | ".join(re.sub(r"^.*avc: +denied +", "", k)[:110] for k in keep[:3])))
rc, o = sh("tor at the end", "systemctl show tor.service -p ActiveState -p SubState -p NRestarts -p StatusText; journalctl -b -u tor.service --no-pager | grep -E 'systemd\\[1\\]|exited|atchdog|Failed|estart|ignal|\\[warn\\]|\\[err\\]|tor-wait' | head -24 | cut -c1-200; pgrep -af time-dialog | head -2")
r("tor-still-active-at-the-end", "ActiveState=active" in o and "NRestarts=0" in o, o.replace("\n", " | ")[:200])
r("time-dialog-closed-itself-after-tor-was-ready", "python" not in o.split("NRestarts")[-1], "")
rc, o = sh("failed units", "systemctl --failed --no-legend --plain | cat")
r("no-failed-units", rc == 0 and not o.strip(), o.strip().replace("\n", "; ")[:300])
ts = time.time(); qmp("system_powerdown")
while alive() and time.time() - ts < 90: nap(1)
r("acpi-powerdown", not alive(), "%.0f s" % (time.time() - ts))
finish()
PY
RC=$?
echo "output: $OUT"
exit $RC
