#!/bin/bash
# P7 test of the applications (docs/archvm/PLAN.md P7) in the archvm DEBUG ISO under stock QEMU (tools/archvm-run), with a QEMU user
# network, a pcap of every frame the guest sends, and tools/archvm-leakcheck. Same method as test/archvm-p3-p4-p6.sh: commands for the
# desktop user run inside the session through /usr/lib/archvm/uexec (user_t, session bus, X), root console commands run as sysadm_t.
# SELinux stays ENFORCING; every application is started the way its menu entry does, and for each one the test checks that it runs
# as user_t, has hardened_malloc mapped, does not crash, produces no AVC denial, and reaches the network only through its own Tor
# SocksPort (connections of its PID to 127.0.0.1:915x, nft drop counter unchanged, pcap shows only Tor traffic).
# Usage (build host): test/archvm-p7-apps.sh [--onion HOST.onion] [--out DIR] [--timeout S] [--only app,app] DEBUG_ISO
#   --onion   a hidden SSH service (test/archvm-onion-sshd.sh) for the ssh-over-Tor check
# Output: $OUT/{results.txt,guest.txt,serial.log,guest.pcap,leak-*.txt,avc-*.txt,*.png}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=480; ONION=; ONLY=
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;; --onion) ONION=$2; shift ;; --only) ONLY=$2; shift ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] DEBUG_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/p7-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-p7.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
ARCHVM_NO_SANDBOX=${ARCHVM_NO_SANDBOX:-0} "$HERE/tools/archvm-run" --display none --ram 4096 --net user --pcap "$OUT/guest.pcap" \
  --qmp "$D/qmp.sock" --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$HERE" "$ONION" "$ONLY" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, tmo, qp, HERE, ONION, ONLY = sys.argv[1:8]; tmo = int(tmo); qp = int(qp)
only = set(x for x in ONLY.split(",") if x)
def want(n): return not only or n in only
res = []
def r(name, ok, detail=""):
    detail = " | ".join(str(detail).splitlines())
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
def shot(name):
    # the guest blanks its display after some idle minutes (power manager): a screendump of a blank display is a 436-byte black PNG
    try: u("wake display", "xset dpms force on; xset s reset; echo woke", 20)
    except NameError: pass
    time.sleep(1)
    p = OUT + "/" + name + ".ppm"; qmp("screendump", filename=p)
    try: subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True, check=True, stderr=subprocess.DEVNULL)
    except Exception: pass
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
def script(title, text, timeout=120, user=True):
    """multi-line script into the guest in base64 chunks, then run it (as the desktop user inside the session, or as root)"""
    import base64
    b = base64.b64encode(text.encode()).decode(); run(": > /tmp/.t.b64")
    for i in range(0, len(b), 1000): run("printf %%s '%s' >> /tmp/.t.b64" % b[i:i + 1000])
    run("base64 -d /tmp/.t.b64 > /tmp/.t.sh; chmod 755 /tmp/.t.sh; rm -f /tmp/.t.b64")
    return sh(title, "/usr/lib/archvm/uexec 'bash /tmp/.t.sh'" if user else "bash /tmp/.t.sh", timeout)
def u(title, cmd, timeout=120): return script(title, cmd, timeout, True)
def rt(title, cmd, timeout=120): return script(title, cmd, timeout, False)
def finish():
    with open(OUT + "/results.txt", "w") as f:
        for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
    alive() and os.kill(qp, 9)
    n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n)); g.close(); sys.exit(1 if n else 0)

NOISE = r'comm="(pgrep|pkill|ps|ss|cat|ls|grep|sed|awk|id|sh|bash|find|python3?|uexec|xset|sleep|head|tail|wc|kill|timeout|nft|journalctl|date|nohup|tr|cut|sort|uniq|stat|readlink|base64|chmod|rm|mkdir|printf|echo|true)"'
# Denials that the debug image shows (it runs semodule -DB, which switches every dontaudit rule off) and the release hides on purpose.
# Each one is a request that SELinux refuses and the program survives; see KI-AV-041 (archvm_apps.te has the dontaudit rules).
EXPECTED = [
    r"\{ execmem \}.*scontext=user_u:user_r:user_t:s0 tcontext=user_u:user_r:user_t:s0 tclass=process",   # Qt/QML/PCRE JIT probes
    r"\{ execute \}.*comm=\"electrum\".*tclass=file",                                                  # libffi memfd trampolines
    r"\{ map \}.*comm=\"monero-wallet-c\".*hugetlbfs_t",                                               # transparent huge page probe
    r"\{ node_bind \}.*comm=\"psi-plus\"",                                                           # a local listener Psi+ does not need
    r"comm=\"(pipe-connection|gpg-agent|scdaemon)\".*(udev_runtime_t|sysfs_t|netlink_kobject_uevent_socket)",   # smartcard probing
    r"comm=\"conmon\".*capability=12|\{ net_admin \}.*conmon",                                          # conmon socket buffer probe
    r"scontext=root:sysadm_r:(sysadm_t|podman_t|sysadm_systemd_t|setfiles_t)",                            # the debug root console itself
    r"comm=\"podman\".*/dev/ttyS0",                                                                    # KI-AV-044
    r"tcontext=root:sysadm_r:(podman_t|setfiles_t)",
    r"scontext=system_u:system_r:(policykit_t|systemd_\w+_t|systemd_logind_t)",                          # not ours
    r"comm=\"xfdesktop\".*scontext=user_u:user_r:user_t:s0 tcontext=system_u:object_r:mount_runtime_t:s0",   # KI-AV-062: desktop icons probe /run/mount
    r"\{ getattr \}.*comm=\"gmain\" path=\"/home/user/\.Xauthority-[cl]\".*user_home_dir_t",             # KI-AV-062: home directory monitor sees the xauth lock files
    # LibreWolf (archvm_browser.te dontaudit rules, KI-AV-051): GPU probe child, cgroup/PSI/selinux-config probes, inotify watches, glycin's bwrap, p11-kit map
    r"gfxtest.*scontext=user_u:user_r:mozilla_t:s0",
    r"\{ watch \}.*scontext=user_u:user_r:mozilla_t:s0",
    r"\{ setattr \}.*scontext=user_u:user_r:mozilla_t:s0.*fonts_cache_t",
    r"\{ map \}.*scontext=user_u:user_r:mozilla_t:s0.*etc_t:s0 tclass=file",
    r"scontext=user_u:user_r:mozilla_t:s0 .*tcontext=system_u:object_r:(cgroup_t|proc_psi_t|selinux_config_t|bubblewrap_exec_t):",
]
def avc_since(mark, name):
    rc, o = sh("AVC " + name, "journalctl -b --no-pager -o cat _TRANSPORT=audit --since '%s' 2>/dev/null | grep -E 'avc: +denied' | sed -E 's/ pid=[0-9]+//; s/ ino=[0-9]+//; s/ dev=\"[^\"]*\"//; s/ permissive=[01]//' | sort | uniq -c | sort -rn | cut -c1-360" % mark)
    allv = [l for l in o.splitlines() if "denied" in l and not re.search(NOISE, l)]
    keep = [l for l in allv if not any(re.search(x, l) for x in EXPECTED)]
    open(OUT + "/avc-%s.txt" % name, "w").write("\n".join(keep) + "\n")
    open(OUT + "/avc-%s-expected.txt" % name, "w").write("\n".join(l for l in allv if l not in keep) + "\n")
    return keep
def mark():
    rc, o = sh("mark", "date -u +'%Y-%m-%d %H:%M:%S'"); time.sleep(1.2); return o.strip().split("\n")[-1]
def ks_since(mk):
    """kill-switch drops of this phase from the kernel log, without the kernel's own RSTs for connections that Tor has already closed
    (no socket, no uid: they are dropped and logged as well; recorded as a finding for the kill switch, not caused by an application),
    and without pure ACK segments (flags: ACK only) of such an orphaned connection (KI-AV-055; a direct connection of an application
    always starts with a SYN, which is still reported)"""
    rc, o = sh("kill switch log since " + mk, "journalctl -k --no-pager --since '%s' | grep 'ARCHVM-KS-OUT' | grep -v ' RST ' | grep -v 'RES=0x00 ACK URGP' | cut -c1-220" % mk)
    return [l for l in o.splitlines() if "ARCHVM-KS-OUT" in l]
def drops():
    rc, o = sh("drop counter", "nft list chain inet archvm output | grep -E 'counter packets' | tail -1")
    m = re.search(r"packets (\d+)", o); return int(m.group(1)) if m else -1
def pids(pattern):
    rc, o = sh("pids " + pattern, "pgrep -f '%s' | head -20" % pattern); return [int(x) for x in o.split() if x.isdigit()]
def procinfo(name, pid):
    rc, o = sh("proc %s" % name, "ps -o label= -p %d; grep -c libhardened_malloc /proc/%d/maps; grep -E '^(PaX|Name|State)' /proc/%d/status | tr '\\n' ' '; echo; ls -l /proc/%d/exe | sed 's/.*-> //'" % (pid, pid, pid, pid))
    return o

# ---- boot, session, Tor
m = expect(r"(?:root@\S+|\S+)\s*[#\$] ", tmo); r("reaches-root-console", bool(m), "")
if not m: shot("screen"); finish()
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")
rc, o = sh("session", "for i in $(seq 1 90); do pgrep -x xfce4-session >/dev/null && pgrep -x xfdesktop >/dev/null && /usr/lib/archvm/uexec true >/dev/null 2>&1 && break; sleep 2; done; getenforce; id -Z", 220)
r("session-up-enforcing", "Enforcing" in o, o.replace("\n", " ")[:80])
rc, o = sh("tor start", "systemctl start tor.service; for i in $(seq 1 150); do systemctl is-active tor.service | grep -qx active && break; sleep 2; done; systemctl is-active tor.service; ls -l /run/tor/", 340)
r("tor-running", o.split("\n")[0].strip() == "active", "")
rc, o = sh("relays", "for i in $(seq 1 30); do [ -s /var/lib/tor/cached-microdesc-consensus ] && break; sleep 2; done; { awk '$1==\"r\"{print $6}' /var/lib/tor/cached-microdesc-consensus; grep -aoE '[0-9]{1,3}(\\.[0-9]{1,3}){3} orport=[0-9]+' /usr/bin/tor | cut -d' ' -f1; } | sort -u > /tmp/relays.txt; wc -l < /tmp/relays.txt; cat /tmp/relays.txt", 120)
lines = o.split("\n"); open(OUT + "/relays.txt", "w").write("\n".join(lines[1:]) + "\n")
t_all = mark()
d_all = drops()

def app_checks(name, procpat, extra_ports=(), settle=0):
    """the common checks for a running GUI application"""
    ps = pids(procpat)
    r("%s-running" % name, len(ps) > 0, "pids %s" % ps)
    if not ps: return None
    info = procinfo(name, ps[0])
    r("%s-in-user_t" % name, "user_u:user_r:user_t" in info, info.split("\n")[0][:60])
    # hardened_malloc must be mapped in every process of the app that we can see
    bad = []
    for p in ps[:6]:
        rc, o = sh("maps %d" % p, "grep -c libhardened_malloc /proc/%d/maps" % p)
        if o.strip().split("\n")[-1] != "1" and not o.strip().split("\n")[-1].isdigit(): continue
        if int(o.strip().split("\n")[-1] or 0) == 0: bad.append(p)
    r("%s-hardened-malloc" % name, not bad, "pids without: %s" % bad)
    return ps

def start_gui(name, cmd, settle=25):
    u("start " + name, "cd /tmp; nohup %s > /tmp/%s.log 2>&1 < /dev/null & echo started" % (cmd, name))
    time.sleep(settle)

def stop(pattern): u("stop " + pattern, "pkill -f '%s'; sleep 2; pkill -9 -f '%s'; true" % (pattern, pattern), 30)

# ---------------------------------------------------------------------------------------------------------------- Electrum
if want("electrum"):
    mk = mark(); d0 = drops()
    rc, o = u("electrum config", "cat ~/.electrum/config; stat -c '%a %U' ~/.electrum")
    r("electrum-skel-config", '"socks5:127.0.0.1:9152"' in o and '"enable_proxy": true' in o, "")
    start_gui("electrum", "electrum", 40)
    ps = app_checks("electrum", "/usr/bin/electrum", ())
    shot("electrum")
    stop("/usr/bin/electrum"); time.sleep(2)
    # the GUI's daemon answers only minimal JSON-RPC, so the network is checked with the same config in daemon mode
    rc, o = u("electrum daemon", "rm -f ~/.electrum/daemon ~/.electrum/daemon_rpc_socket; electrum daemon -d >/tmp/el-daemon.log 2>&1; for i in $(seq 1 60); do electrum getinfo 2>&1 | grep -q '\"connected\": true' && break; sleep 3; done; electrum getinfo 2>&1 | head -20; electrum getconfig proxy", 260)
    r("electrum-connected-through-tor", '"connected": true' in o and "socks5:127.0.0.1:9152" in o, re.sub(r"\s+", " ", o)[:140])
    rc, o = sh("electrum sockets", "ss -tnp 2>/dev/null | grep -E 'python|electrum' | awk '{print $4, $5}' | sort | uniq -c | head -20")
    r("electrum-only-9152", "127.0.0.1:9152" in o and not re.search(r"(?m)^\s*\d+ \S+ (?!127\.0\.0\.1:9152)\S+$", o), o.replace("\n", " | ")[:200])
    rc, o = u("electrum stop", "electrum stop 2>&1 | head -2; sleep 3; pgrep -f /usr/bin/electrum | wc -l")
    r("electrum-stops", o.strip().split("\n")[-1] == "0", "")
    stop("/usr/bin/electrum")
    r("electrum-no-direct-traffic", not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
    kept = avc_since(mk, "electrum"); r("electrum-no-avc-denials", not kept, "%d record(s)" % len(kept))

# ---------------------------------------------------------------------------------------------------------------- Monero
if want("monero"):
    mk = mark(); d0 = drops()
    rc, o = sh("monero no local node", "ls /usr/share/doc/archvm/monero.txt; echo units=$(systemctl list-unit-files --no-legend | grep -ci monero); echo running=$(pgrep -c monerod); systemctl is-enabled monerod.service 2>&1 | head -1")
    r("monero-no-local-daemon", "running=0" in o and o.strip().split("\n")[-1].strip() in ("disabled", "masked", "static", "not-found", "Failed to get unit file state for monerod.service: No such file or directory"), o.replace("\n", " | ")[:140])
    start_gui("monero-gui", "/usr/local/bin/archvm-monero-gui", 40)
    ps = app_checks("monero-gui", "monero-wallet-gui", ())
    shot("monero-gui")
    if ps: r("monero-gui-flags", True, procinfo("monero-gui", ps[0]).replace("\n", " ")[:160])
    rc, o = sh("monero cmdline", "tr '\\0' ' ' < /proc/%d/cmdline" % (ps[0] if ps else 1))
    r("monero-gui-socks-9153", "--socks5-proxy 127.0.0.1:9153" in o and "--disable-check-updates" in o, o[:140])
    stop("monero-wallet-gui")
    # CLI: a wallet created and synced through the proxy against a public node
    rc, o = u("monero cli", "cd /tmp; rm -f /tmp/w1*; printf 'status\\nexit\\n' | timeout 240 /usr/local/bin/archvm-monero-wallet-cli node.sethforprivacy.com:18089 --generate-new-wallet /tmp/w1 --password x --mnemonic-language English --use-english-language-names 2>&1 | tail -8 | cut -c1-160", 300)
    r("monero-cli-synced-through-tor", re.search(r"Refreshed \d+/\d+, synced", o) is not None, re.sub(r"\s+", " ", o)[-120:])
    rc, o = u("monero cli no node", "/usr/local/bin/archvm-monero-wallet-cli 2>&1 | head -2; echo rc=$?")
    r("monero-cli-needs-a-node", "usage:" in o, "")
    r("monero-no-direct-traffic", not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
    kept = avc_since(mk, "monero"); r("monero-no-avc-denials", not kept, "%d record(s)" % len(kept))

# ---------------------------------------------------------------------------------------------------------------- Psi+
if want("psi"):
    mk = mark(); d0 = drops()
    rc, o = sh("psi installed", "pacman -Q psi-plus qt6-multimedia; ls -l /usr/share/psi-plus/options-default.xml; ls /usr/lib/libQt6Multimedia.so* | head -1; ls /usr/lib/qt6/plugins/multimedia 2>&1 | head -2")
    r("psi-package-installed", "psi-plus 2.0.17" in o, o.replace("\n", " | ")[:140])
    start_gui("psi", "psi-plus", 30)
    ps = app_checks("psi", "psi-plus", ())
    shot("psi")
    rc, o = u("psi options", "find ~/.config ~/.local/share -name options.xml | head -3; cat $(find ~/.config -name options.xml | head -1) 2>/dev/null | grep -E -A12 '<proxies>' | head -20")
    r("psi-proxy-preconfigured", "archvm-tor" in o and "9154" in o, re.sub(r"\s+", " ", o)[:200])
    stop("psi-plus")
    r("psi-no-direct-traffic", not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
    kept = avc_since(mk, "psi"); r("psi-no-avc-denials", not kept, "%d record(s)" % len(kept))
    # the 9154 SocksPort is reachable and its stream class is separate
    rc, o = u("psi socks 9154", "curl -sS -m 60 --socks5-hostname 127.0.0.1:9154 https://check.torproject.org/api/ip")
    r("psi-socksport-9154-isTor", '"IsTor":true' in o.replace(" ", ""), o[:80])

# ---------------------------------------------------------------------------------------------------------------- qTox
if want("tox"):
    mk = mark(); d0 = drops()
    rc, o = sh("tox image", "{ podman images --format '{{.Repository}}:{{.Tag}} {{.Size}}'; } > /tmp/o.txt 2>&1; cat /tmp/o.txt; ls /usr/lib/containers/storage | head; tail -2 /etc/containers/storage.conf.d/50-archvm.conf; du -sh /usr/lib/containers/storage", 60)
    r("tox-image-in-readonly-store", "localhost/archvm-qtox:latest" in o, o.replace("\n", " | ")[:160])
    rc, o = sh("tox seccomp merge", "python3 -I /usr/lib/archvm/tox-prepare --merge /usr/share/containers/seccomp.json /tmp/seccomp-merged.json && python3 -I - <<'E'\nimport json\nd=json.load(open('/tmp/seccomp-merged.json'))\nm={}\nfor s in d['syscalls']:\n    for n in s['names']: m.setdefault(n,[]).append((s['action'],bool(s.get('args'))))\nfor n in ('io_uring_setup','io_uring_enter','userfaultfd','unshare','setns','clone3','clone','read'): print(n, m.get(n))\nE")
    r("tox-seccomp-extra-denials", "io_uring_setup [('SCMP_ACT_ERRNO', False)]" in o and "clone3 [('SCMP_ACT_ERRNO', False)]" in o and "unshare [('SCMP_ACT_ERRNO', False)]" in o and "clone [('SCMP_ACT_ALLOW', True)]" in o and "read [('SCMP_ACT_ALLOW', False)]" in o, o.replace("\n", " | ")[:300])
    rc, o = u("tox start", "/usr/local/bin/archvm-tox start; echo rc=$?; sleep 25; systemctl is-active archvm-tox.service", 120)
    r("tox-unit-started-by-desktop-user", "rc=0" in o and o.strip().split("\n")[-1] == "active", o.replace("\n", " | ")[:160])
    shot("tox")
    rc, o = sh("tox container", "{ podman ps --format '{{.Names}} {{.Image}}'; podman inspect archvm-tox --format '{{.HostConfig.NetworkMode}} {{.HostConfig.CapDrop}} {{.HostConfig.ReadonlyRootfs}} {{.HostConfig.SecurityOpt}}'; } > /tmp/o.txt 2>&1; cat /tmp/o.txt; ps -eZ | grep -E 'qtox|socat' | head -5", 60)
    r("tox-container-running-container_t", "archvm-tox localhost/archvm-qtox" in o and "container_t" in o, re.sub(r"\s+", " ", o)[:260])
    r("tox-container-hardened", re.search(r"(^| )none \[", o, re.M) is not None and "CAP_SETUID" in o and re.search(r"\] true \[", o) is not None and "no-new-privileges" in o and "seccomp=/run/archvm/tox-seccomp.json" in o, re.sub(r"\s+", " ", o)[100:330])
    rc, o = sh("tox network", "{ podman exec archvm-tox ip -o addr; podman exec archvm-tox sh -c 'nc -w3 -z 1.1.1.1 443; echo direct-rc=$?'; podman exec archvm-tox sh -c 'printf \"\\005\\001\\000\" | nc -w3 127.0.0.1 9050 | od -An -tx1'; podman exec archvm-tox sh -c 'grep -E \"^(Seccomp|NoNewPrivs|CapEff)\" /proc/1/status'; podman exec archvm-tox sh -c 'unshare -U true; echo unshare-rc=$?'; podman exec archvm-tox id -u; } > /tmp/o.txt 2>&1; cat /tmp/o.txt", 90)
    r("tox-container-no-network-only-socks-bridge", "direct-rc=0" not in o and "direct-rc=" in o and "05 00" in o and len(re.findall(r"^\d+: ", o, re.M)) == 1 and "1: lo" in o, re.sub(r"\s+", " ", o)[:260])
    r("tox-container-seccomp-caps-nonewprivs", re.search(r"Seccomp:\s+2", o) is not None and re.search(r"NoNewPrivs:\s+1", o) is not None and re.search(r"CapEff:\s+0000000000000000", o) is not None, re.sub(r"\s+", " ", o)[-140:])
    r("tox-container-unshare-denied", "unshare-rc=0" not in o and "unshare-rc=" in o, "")
    r("tox-container-runs-as-uid-1000", o.strip().split("\n")[-1].strip() == "1000", "")
    # the whole path: qTox's 127.0.0.1:9050 -> socat -> unix SocksPort of Tor -> Tor opens the connection (SOCKS4a CONNECT to a name)
    rc, o = sh("tox connect through tor", "{ timeout 80 podman exec archvm-tox sh -c ': > /tmp/req; socat -d -d -t 40 FILE:/tmp/req,ignoreeof SOCKS4A:127.0.0.1:check.torproject.org:80,socksport=9050 2>&1 | head -12'; } > /tmp/o.txt 2>&1; cat /tmp/o.txt", 120)
    r("tox-bridge-connects-to-the-internet-through-tor", "successfully connected via socks4" in o and "successfully connected to check.torproject.org:80" in o, re.sub(r"\s+", " ", o)[-160:])
    rc, o2 = sh("tox profile dir", "ls -ldZ /home/user/.config/tox")
    r("tox-profile-dir-labelled-for-container-and-user-owned", "container_file_t" in o2 and " user user " in o2, o2.replace("\n", " ")[:140])
    rc, o = u("tox stop", "/usr/local/bin/archvm-tox stop; sleep 3; systemctl is-active archvm-tox.service", 60)
    rc, o2 = sh("tox containers left", "{ podman ps -q | wc -l; } > /tmp/o.txt 2>&1; cat /tmp/o.txt")
    r("tox-unit-stopped-by-desktop-user", "inactive" in o and o2.strip().split("\n")[-1] == "0", (o + o2).replace("\n", " ")[:100])
    r("tox-no-direct-traffic", not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
    kept = avc_since(mk, "tox"); r("tox-no-avc-denials", not kept, "%d record(s)" % len(kept))
    # backups (owner's format)
    rc, o = u("tox backup roundtrip", "export ARCHVM_TOX_DOWNLOADS=/tmp/dl; rm -rf /tmp/dl; mkdir -p ~/.config/tox; printf 'x' > ~/.config/tox/qtox.ini; printf 'secret' > ~/.config/tox/alice.tox; archvm-tox-backup --backup; ls /tmp/dl; f=$(ls /tmp/dl/tox_*.7z | head -1); (cd /tmp/dl && sha256sum -c $(basename $f).sha256); base64 -d < $f.b64 | cmp - $f && echo b64-matches; rm -rf ~/.config/tox; archvm-tox-backup --restore; cat ~/.config/tox/alice.tox; echo; ls -d ~/.config/tox*")
    r("tox-backup-7z-sha256-b64-and-restore", "b64-matches" in o and "OK" in o and "secret" in o and "restored into" in o, re.sub(r"\s+", " ", o)[-160:])
    rc, o = u("tox restore from b64 only", "export ARCHVM_TOX_DOWNLOADS=/tmp/dl; rm -f /tmp/dl/*.7z /tmp/dl/*.7z.sha256; rm -rf ~/.config/tox; archvm-tox-backup --restore; cat ~/.config/tox/alice.tox; echo; echo corrupt >> $(ls /tmp/dl/*.b64 | head -1); archvm-tox-backup --restore 2>&1 | tail -2")
    r("tox-restore-from-b64-and-corruption-detected", "secret" in o and re.search(r"(?i)(7z test failed|mismatch|error|Can not|invalid input)", o) is not None, re.sub(r"\s+", " ", o)[-160:])

# ---------------------------------------------------------------------------------------------------------------- terminal, ssh, gpg, editor
if want("basics"):
    mk = mark(); d0 = drops()
    start_gui("terminal", "xfce4-terminal", 12)
    ps = app_checks("terminal", "xfce4-terminal", ()); shot("terminal"); stop("xfce4-terminal")
    start_gui("mousepad", "mousepad /tmp/p7-edit.txt", 15)
    ps = app_checks("editor", "mousepad", ()); shot("mousepad"); stop("mousepad")
    rc, o = u("ssh hostname", "timeout 120 ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=100 -T git@github.com 2>&1 | tail -2", 150)
    r("ssh-to-hostname-through-tor", "Permission denied (publickey)" in o, o.replace("\n", " ")[:120])
    if ONION:
        rc, o = u("ssh onion", "timeout 200 ssh -v -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=180 -T nobody@%s 2>&1 | grep -E 'Remote protocol|Permission denied|Executing proxy|Authentications that can continue' | head -6" % ONION, 240)
        r("ssh-to-onion-through-tor", "Remote protocol version 2.0" in o and "9155" in o and "Permission denied" in o, o.replace("\n", " ")[:200])
    rc, o = u("ssh uses 9155", "ssh -G example.org | grep -i proxycommand")
    r("ssh-proxycommand-own-socksport", "127.0.0.1:9155" in o, o.strip()[:100])
    rc, o = u("gpg", "gpg --batch --passphrase '' --quick-gen-key p7@example.invalid default default never 2>&1 | tail -1; echo hello > /tmp/m.txt; gpg --batch --yes -a --sign --local-user p7@example.invalid -o /tmp/m.asc /tmp/m.txt && gpg --verify /tmp/m.asc 2>&1 | grep -c 'Good signature'; gpg --batch -e -r p7@example.invalid -o /tmp/m.gpg /tmp/m.txt && gpg --batch -d /tmp/m.gpg 2>/dev/null; true", 120)
    r("gnupg-sign-encrypt-decrypt-as-user", "1\n" in o and "hello" in o, re.sub(r"\s+", " ", o)[:160])
    rc, o = u("gpg keyserver hkps over tor", "gpgconf --kill dirmngr; timeout 150 gpg --keyserver hkps://keys.openpgp.org --recv-keys 6DAA6E64A76D2840571B4902528897B826403ADA 2>&1 | tail -3", 200)
    r("gnupg-hkps-keyserver-lookup-through-tor", "Total number processed: 1" in o, o.replace("\n", " ")[:160])
    rc, o = u("gpg keyserver onion", "timeout 150 gpg --keyserver hkp://zkaan2xfbuxia2wpf7ofnkbz6r5zdbbvxbunvp5g2iebopbfc4iqmbad.onion --recv-keys 6DAA6E64A76D2840571B4902528897B826403ADA 2>&1 | tail -3", 200)
    r("gnupg-onion-keyserver-lookup-through-tor", "Total number processed: 1" in o, o.replace("\n", " ")[:160])
    rc, o = u("pinentry", "printf 'GETINFO version\\nBYE\\n' | pinentry-gtk 2>&1 | head -3; ls -l /usr/bin/pinentry*; grep -r pinentry ~/.gnupg/gpg-agent.conf 2>/dev/null")
    r("pinentry-runs-as-user", "OK" in o and "D " in o, o.replace("\n", " ")[:160])
    if os.path.exists("/usr/bin/gpa") or True:
        start_gui("gpa", "gpa", 15)
        ps = app_checks("gpa", "gpa", ()); shot("gpa"); stop("gpa")
    r("basics-no-direct-traffic", not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
    kept = avc_since(mk, "basics"); r("basics-no-avc-denials", not kept, "%d record(s)" % len(kept))

# ---------------------------------------------------------------------------------------------------------------- LibreWolf
if want("librewolf"):
    # the menu entries start /usr/local/bin/librewolf-mode MODE URL; the browser runs in its own domain mozilla_t (archvm_browser.te),
    # with OpenPaX MPROTECT off for its two binaries (user.pax.flags=m) and hardened_malloc preloaded; it must reach the page through Tor's SocksPort 9150
    for mode in ("hardened", "hardened-wasm", "strict"):
        mk = mark(); d0 = drops()
        u("start librewolf " + mode, "(setsid /usr/local/bin/librewolf-mode %s https://check.torproject.org/api/ip > /tmp/lw-%s.log 2>&1 < /dev/null &); echo started" % (mode, mode))
        time.sleep(45)
        ps = pids("^/usr/lib/librewolf/librewolf --no-remote")
        r("librewolf-%s-running" % mode, len(ps) == 1, "parent pids %s" % ps)
        if ps:
            info = procinfo("librewolf", ps[0])
            r("librewolf-%s-in-mozilla_t" % mode, "user_u:user_r:mozilla_t" in info, info.split("\n")[0][:60])
            r("librewolf-%s-hardened-malloc" % mode, info.split("\n")[1].strip().isdigit() and int(info.split("\n")[1]) >= 1, "%s mapping(s)" % info.split("\n")[1].strip()[:20])
            for _ in range(12):   # the page needs a Tor circuit: wait up to a minute for the first connection to the SocksPort
                rc, o = u("librewolf sockets", "ss -tn state established '( dport = :9150 )' 2>/dev/null | tail -n +2 | wc -l; pgrep -f -- '-contentproc' | wc -l")
                n = o.split()
                if len(n) >= 2 and n[0].isdigit() and int(n[0]) >= 1: break
                time.sleep(5)
            r("librewolf-%s-connects-to-tor-socksport-and-has-content-processes" % mode, len(n) >= 2 and n[0].isdigit() and n[1].isdigit() and int(n[0]) >= 1 and int(n[1]) >= 1, o.replace("\n", " ")[:80])
        shot("librewolf-" + mode)
        u("stop librewolf", "pkill -x librewolf; for i in $(seq 1 15); do pgrep -x librewolf >/dev/null || break; sleep 1; done; pkill -9 -x librewolf; true", 60)
        r("librewolf-%s-no-direct-traffic" % mode, not (k := ks_since(mk)), "%d kill-switch drop(s) not caused by a RST: %s" % (len(k), (k[:1] or [""])[0][:120]))
        kept = avc_since(mk, "librewolf-" + mode); r("librewolf-%s-no-avc-denials" % mode, not kept, "%d record(s): %s" % (len(kept), (kept[:1] or [""])[0][:160]))

    # Onion error note (librewolf-onion.patch, KI-AV-049): a v3 address with a wrong checksum makes Tor reply at once with the
    # extended SOCKS error F6 (invalid address; a well-formed unknown address only times out in the browser first); the error page must carry the "Tor 0xF6" note. The page text cannot be read
    # from outside the guest, so this step stores a screenshot (librewolf-onion-error.png) for the reviewer and only checks that
    # the browser stays up, talks to Tor only and raises no AVC.
    import base64, hashlib, os as _os
    pub = _os.urandom(32); chk = bytes(x ^ 0xFF for x in hashlib.sha3_256(b".onion checksum" + pub + b"\x03").digest()[:2])
    onion = base64.b32encode(pub + chk + b"\x03").decode().lower() + ".onion"
    mk = mark()
    u("start librewolf onion", "(setsid /usr/local/bin/librewolf-mode hardened http://%s/ > /tmp/lw-onion.log 2>&1 < /dev/null &); echo started" % onion)
    time.sleep(60)
    ps = pids("^/usr/lib/librewolf/librewolf --no-remote")
    r("librewolf-onion-error-page-browser-running", len(ps) == 1, "parent pids %s, address %s" % (ps, onion))
    shot("librewolf-onion-error")
    u("stop librewolf", "pkill -x librewolf; for i in $(seq 1 15); do pgrep -x librewolf >/dev/null || break; sleep 1; done; pkill -9 -x librewolf; true", 60)
    kept = avc_since(mk, "librewolf-onion"); r("librewolf-onion-error-no-avc-denials", not kept, "%d record(s): %s" % (len(kept), (kept[:1] or [""])[0][:160]))

# ---------------------------------------------------------------------------------------------------------------- menu
if want("menu"):
    rc, o = u("desktop entries", "for f in electrum org.getmonero.Monero archvm-monero-cli psi-plus archvm-qtox archvm-tox-backup gpa org.xfce.mousepad xfce4-terminal-emulator; do p=$(ls /usr/local/share/applications/$f.desktop /usr/share/applications/$f.desktop 2>/dev/null | head -1); echo \"$f: $(grep -m1 '^Name=' $p) | $(grep -m1 '^Name\\[ru\\]=' $p) | $(grep -m1 '^Categories=' $p) | $(grep -m1 '^Exec=' $p | cut -c1-60)\"; done; desktop-file-validate /usr/local/share/applications/*.desktop 2>&1 | head -5")
    open(OUT + "/menu.txt", "w").write(o + "\n")
    names = ["electrum", "org.getmonero.Monero", "archvm-monero-cli", "psi-plus", "archvm-qtox", "archvm-tox-backup", "gpa", "org.xfce.mousepad", "xfce4-terminal-emulator"]
    ok = all(re.search(r"^%s: Name=\S.*\| Name\[ru\]=\S" % re.escape(n), o, re.M) for n in names)
    r("menu-entries-have-english-and-russian-names", ok, "see menu.txt")
    rc, o = u("desktop-file-validate", "desktop-file-validate /usr/local/share/applications/*.desktop 2>&1 | grep -E ' error: ' | head -5; echo end")
    r("our-desktop-files-validate", o.strip() == "end", o.replace("\n", " ")[:200])
    rc, o = u("RC1 menu entries", "for f in librewolf archvm-wasm archvm-strict archvm-tor-restart; do echo \"$f: $(grep -h -m1 '^Name=' /usr/local/share/applications/$f.desktop) | $(grep -h -m1 '^Exec=' /usr/local/share/applications/$f.desktop)\"; done; desktop-file-validate /usr/local/share/applications/librewolf.desktop /usr/local/share/applications/archvm-wasm.desktop /usr/local/share/applications/archvm-strict.desktop /usr/local/share/applications/archvm-tor-restart.desktop 2>&1 | grep ' error: '; echo end")
    open(OUT + "/menu.txt", "a").write(o + "\n")
    r("librewolf-menu-entries-present", all(re.search(r"^%s: Name=LibreWolf.*librewolf-mode" % n, o, re.M) for n in ("librewolf", "archvm-wasm", "archvm-strict")) and o.strip().endswith("end") and " error: " not in o, o.replace("\n", " ")[:240])
    shot("desktop-before-menu")

# ---------------------------------------------------------------------------------------------------------------- wire check
os.system("cp %s/guest.pcap %s/guest-final.pcap" % (OUT, OUT))
p = subprocess.run([HERE + "/tools/archvm-leakcheck", OUT + "/guest-final.pcap", "--relays", OUT + "/relays.txt"], capture_output=True, text=True)
open(OUT + "/leak-final.txt", "w").write(p.stdout + p.stderr)
r("pcap-only-dhcp-arp-and-tcp-to-relays", p.returncode == 0, " | ".join(p.stdout.strip().splitlines()[:4])[:300])
rc, o = sh("kill switch log", "journalctl -k --no-pager | grep ARCHVM-KS | tail -20 | cut -c1-300")
rc, o = sh("failed units", "systemctl --failed --no-legend --plain | cat")
r("no-failed-units", rc == 0 and not o.strip(), o.strip().replace("\n", "; ")[:200])
ts = time.time(); qmp("system_powerdown")
while alive() and time.time() - ts < 90: nap(1)
r("acpi-powerdown", not alive(), "%.0f s" % (time.time() - ts))
finish()
PY
RC=$?
echo "output: $OUT"
exit $RC
