#!/bin/bash
# P13 release-image checks on the RELEASE-TEST ISO (release image + root console on ttyS0, never shipped) under stock QEMU
# (tools/archvm-run) with a QEMU user network and a pcap of every guest frame. The release properties are read from the running guest:
# flavour, no debug module or uexec, locked root, autologin user only, kernel command line, lockdown, sysctls, hardened_malloc preload,
# listening sockets, SELinux Enforcing, then the kill switch without Tor, Tor start, Tor-only traffic (tools/archvm-leakcheck) and
# a clean poweroff (amnesia: the guest has no writable disk, the host drive list is only the read-only ISO).
# Usage (build host): test/archvm-release-checks.sh [--out DIR] [--timeout S] RELEASETEST_ISO
# Output: $OUT/{results.txt,guest.txt,serial.log,guest.pcap,relays.txt,leak.txt,qemu-cmdline.txt,avc.txt}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; TMO=420
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --timeout) TMO=$2; shift ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] RELEASETEST_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/relchk-$(basename "$ISO" .iso)}
D=$(mktemp -d /tmp/archvm-relchk.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
"$HERE/tools/archvm-run" --print --display none --ram 4096 --net user --pcap "$OUT/guest.pcap" "$ISO" > "$OUT/qemu-cmdline.txt"
date +%s.%N > "$D/t0"
"$HERE/tools/archvm-run" --display none --ram 4096 --net user --pcap "$OUT/guest.pcap" \
  --qmp "$D/qmp.sock" --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$TMO" "$QP" "$HERE" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, tmo, qp, HERE = sys.argv[1:6]; tmo = int(tmo); qp = int(qp)
t0 = float(open(D + "/t0").read())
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
    """sleep s seconds but keep draining the serial socket: a guest whose console is not read blocks in printk (and at poweroff)"""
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
KEY = {" ": "spc", "-": "minus", "=": "equal", ",": "comma", ".": "dot", "/": "slash", "_": "shift-minus"}
def typ(t):
    for c in t:
        k = KEY.get(c, ("shift-" + c.lower()) if c.isupper() else c)
        hmp("sendkey " + k); time.sleep(0.08)
def shot(name):
    p = OUT + "/" + name + ".ppm"
    qmp("screendump", filename=p)
    try: subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True, check=True, stderr=subprocess.DEVNULL)
    except Exception: pass
    return p[:-4] + ".png"
cn = [0]
def run(cmd, timeout=60):
    """run a command in the root console, return (rc, output)"""
    global buf
    cn[0] += 1; n = cn[0]
    ser.sendall(('echo "MA""RK%d-S"; %s\necho "MA""RK%d-E $?"\r' % (n, cmd, n)).encode())
    m = expect(r"MARK%d-E (\d+)" % n, timeout, consume=False)
    if not m: return None, "TIMEOUT"
    txt = buf[:m.start()].decode(errors="replace"); buf = buf[m.end():]
    i = txt.find("MARK%d-S" % n)
    txt = txt[i + len("MARK%d-S" % n):] if i >= 0 else txt
    txt = re.sub(r"\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)", "", txt)   # systemd's shell integration (OSC 3008)
    txt = re.sub(r"\x1b\[[0-9;?]*[A-Za-z]", "", txt).replace("\r", "").strip("\n")
    txt = re.sub(r"\n?\[root@[^\n]*\]# *$", "", txt)
    return int(m.group(1)), txt
def finish(code):
    with open(OUT + "/results.txt", "w") as f:
        for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
    alive() and (os.kill(qp, 9))
    n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n))
    sys.exit(1 if n or code else 0)
g = open(OUT + "/guest.txt", "w")
def sh(title, cmd, timeout=60):
    rc, o = run(cmd, timeout); g.write("### %s\n$ %s\n(rc %s)\n%s\n\n" % (title, cmd, rc, o)); g.flush(); return rc, o
m = expect(r"\[root@\S+[^\]]*\]# ", tmo)
r("reaches-root-console", bool(m), "%.0f s after QEMU start" % (time.time() - t0))
if not m: open(OUT + "/serial-tail.txt", "wb").write(buf[-6000:]); finish(1)
time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
run("stty -echo 2>/dev/null; export TERM=dumb")

rc, o = sh("flavour", "cat /etc/archvm-release; getenforce; cat /sys/fs/selinux/enforce; id -Z; cat /proc/cmdline")
r("flavour-release-with-test-console", "ARCHVM_FLAVOUR=release" in o and "ARCHVM_TEST_CONSOLE=1" in o and "ARCHVM_FLAVOUR=debug" not in o, o.split("\n")[0:3].__repr__())
r("selinux-enforcing", "\nEnforcing\n" in "\n" + o and "Enforcing\n1" in o and " enforcing=1" in o, "getenforce + /sys/fs/selinux/enforce + cmdline; shell context " + o.split("Enforcing\n1")[-1].split("\n")[0])
rc, o = sh("debug parts absent", "semodule -l | grep -c archvm_debug; ls /usr/lib/archvm/uexec /usr/lib/archvm/*debug* /etc/archvm-debug* 2>&1 | head; systemctl list-unit-files --no-legend | grep -i -E 'debug|uexec' | head")
r("no-debug-module-no-uexec", o.split("\n")[0].strip() == "0" and o.count("No such file") >= 1 and "uexec" not in o.replace("/usr/lib/archvm/uexec: No such", "").replace("cannot access '/usr/lib/archvm/uexec'", ""), o.replace("\n", " | ")[:300])
rc, o = sh("accounts", "getent passwd | awk -F: '$7!~/(nologin|false)$/{print $1\":\"$3\":\"$7}'; echo ---; passwd -S root; echo ---; for u in $(getent passwd | cut -d: -f1); do passwd -S $u 2>&1; done | awk '$2!=\"L\" && $2!=\"LK\"{print $1\" NOT-LOCKED \"$2}'; echo ---; grep -rh -i 'autologin' /etc/lightdm /usr/share/lightdm 2>/dev/null | grep -v '^#' | head; getent group autologin; ls /etc/sudoers /etc/doas.conf 2>&1 | head -3")
shells = o.split("---")[0]
r("login-shell-accounts-root-and-user-only", set(l.split(":")[0] for l in shells.split() if ":" in l) <= {"root", "user"} and "user:1000" in shells, shells.replace("\n", " "))
r("root-password-locked", re.search(r"^root\s+L", o.split("---")[1].strip()) is not None, o.split("---")[1].strip())
r("all-account-passwords-locked", "NOT-LOCKED" not in o.split("---")[2], o.split("---")[2].strip().replace("\n", " | ")[:200] or "every account L")
r("lightdm-autologin-user", re.search(r"autologin-user\s*=\s*user", o.split("---")[3]) is not None, o.split("---")[3].strip().replace("\n", " ")[:120])
r("no-sudo-no-doas", "No such file" in o.split("---")[3] and "/etc/sudoers\n" not in o.split("---")[3].split("autologin:")[-1], "")
rc, o = sh("setuid", "find / -xdev \\( -perm -4000 -o -perm -2000 \\) -type f 2>/dev/null | head; echo done; mount | grep -c ' / type overlay'")
r("no-setuid-setgid-files", o.split("done")[0].strip() == "", o.split("done")[0].strip().replace("\n", " "))
rc, o = sh("kernel hardening", "cat /sys/kernel/security/lockdown; cat /proc/cmdline; sysctl kernel.modules_disabled kernel.unprivileged_userns_clone kernel.kptr_restrict kernel.dmesg_restrict kernel.randomize_va_space vm.max_map_count kernel.yama.ptrace_scope kernel.kexec_load_disabled kernel.unprivileged_bpf_disabled net.ipv4.ip_forward net.ipv6.conf.all.disable_ipv6 2>&1; uname -r; grep -c . /proc/modules; grep -E '^lkrg' /proc/modules | cut -c1-30")
r("lockdown-integrity", "[integrity]" in o, o.split("\n")[0])
cl = o.split("\n")[1]
want = "selinux=1 enforcing=1 ipv6.disable=1 lockdown=integrity module.sig_enforce=1 slab_nomerge init_on_alloc=1 init_on_free=1 page_alloc.shuffle=1 randomize_kstack_offset=on vsyscall=none oops=panic panic=10 hash_pointers=always proc_mem.force_override=never bdev_allow_write_mounted=0 spectre_v2=on spec_store_bypass_disable=on mitigations=auto random.trust_cpu=off random.trust_bootloader=off extra_latent_entropy transparent_hugepage=madvise zswap.enabled=0 audit=1".split()
missing = [w for w in want if w not in cl.split()]
r("kernel-cmdline-hardening-flags", not missing, "missing: %s" % missing)
r("sysctl-modules-disabled-userns-maxmap", "kernel.modules_disabled = 1" in o and "kernel.unprivileged_userns_clone = 1" in o and "vm.max_map_count = 1048576" in o, "")
r("sysctl-kptr-dmesg-aslr", re.search(r"kernel.kptr_restrict = [12]", o) is not None and "kernel.dmesg_restrict = 1" in o and "kernel.randomize_va_space = 2" in o, " ".join(l for l in o.split("\n") if "kptr" in l or "dmesg" in l or "randomize_va" in l))
r("ipv6-off-no-forwarding", "net.ipv4.ip_forward = 0" in o and ("disable_ipv6 = 1" in o or "cannot stat" in o or "No such file" in o), "")
r("lkrg-loaded", "lkrg" in o, "")
rc, o = sh("clocksource", "cat /sys/devices/system/clocksource/clocksource0/current_clocksource /sys/devices/system/clocksource/clocksource0/available_clocksource")
r("clocksource-kvm-clock", o.strip().split("\n")[0].strip() == "kvm-clock", o.strip().replace("\n", " | ")[:120])   # KI-AV-058: paravirtual KVM clock, not acpi_pm/hpet
rc, o = sh("hardened_malloc", "cat /etc/ld.so.preload; for p in 1 $(pgrep -x Xorg) $(pgrep -x tor) $(pgrep -x NetworkManager) $(pgrep -x lightdm | head -1); do echo $p $(tr '\\0' ' ' < /proc/$p/cmdline | cut -c1-40) $(grep -c libhardened_malloc /proc/$p/maps); done")
rows = [l.split() for l in o.split("\n")[1:] if l.strip()]
r("hardened-malloc-preload-and-mapped", "/usr/lib/libhardened_malloc.so" in o and rows and all(x[-1].isdigit() and int(x[-1]) > 0 for x in rows), " | ".join(" ".join(x) for x in rows)[:250])
rc, o = sh("listeners", "ss -H -lntup 2>&1; echo ---; ss -H -lxp 2>&1 | wc -l")
r("no-listening-sockets-before-tor", not o.split("---")[0].strip() or all(re.search(r"127\.0\.0\.1|\[::1\]|\*:68\b|0\.0\.0\.0:68\b", l) for l in o.split("---")[0].strip().splitlines()), o.split("---")[0].strip().replace("\n", " | ")[:300])
rc, o = sh("RAM and amnesia", "findmnt -no SOURCE,FSTYPE,TARGET /run/archvm/ram; grep -E ' / | /run/archvm' /proc/mounts; echo ---; lsblk -no NAME,TYPE,RO,MOUNTPOINT | grep -v '^loop'; echo ---; cat /proc/swaps; echo ---; grep -E '^/dev/(sr|sd|vd|hd|nvme)' /proc/mounts")
r("squashfs-in-ram-overlay-tmpfs", "/run/archvm/ram tmpfs" in o and "/dev/loop0 /run/archvm/lower squashfs ro," in o and "archvm-cow /run/archvm/cow tmpfs rw" in o and " / overlay rw," in o and "upperdir=/run/archvm/cow/upper" in o, "squashfs on loop0 inside the RAM tmpfs, overlay with tmpfs upper")
parts = o.split("---")
r("no-block-disk-but-the-readonly-cdrom", all(("rom" in l or "loop" in l) for l in parts[1].strip().splitlines()) and not parts[3].strip(), parts[1].strip().replace("\n", " | ")[:200])
r("no-swap", len(parts[2].strip().splitlines()) <= 1)

# ---- kill switch and Tor -------------------------------------------------------------------------------------------------------
rc, o = sh("kill switch without tor", "systemctl is-active tor; nft list ruleset | grep -c ARCHVM-KS; timeout 8 curl -sS -m 6 https://1.1.1.1/ 2>&1 | head -2; echo rc=$?; timeout 8 bash -c 'echo x > /dev/udp/9.9.9.9/53' 2>&1; nft list counter inet archvm drops 2>&1 | head -4; nft list ruleset | grep -i -E 'drop' | head -12")
r("tor-not-running-at-boot", o.startswith("inactive") or o.startswith("failed"), o.split("\n")[0])
r("direct-connection-fails-kill-switch", "curl:" in o or "rc=" in o and "<html" not in o.lower(), o.replace("\n", " | ")[:200])
rc, o = sh("DNS and tor start", "date -u; systemctl start tor --no-block; echo started", 30)
t1 = time.time(); ok = False
while time.time() - t1 < 240:
    rc, o = run("systemctl is-active tor; systemctl show tor -p StatusText -p NRestarts --value", 20)
    if rc == 0 and o.startswith("active"): ok = True; break
    time.sleep(5)
g.write("### tor wait\n%s (%.0f s)\n\n" % (o, time.time() - t1))
r("tor-bootstraps-from-root-console", ok, "%.0f s: %s" % (time.time() - t1, o.replace("\n", " ")))
rc, o = sh("onion-free tor use", "curl -s -m 60 --socks5-hostname 127.0.0.1:9050 https://check.torproject.org/api/ip; echo; curl -s -m 60 https://check.torproject.org/api/ip; echo", 150)
r("check-torproject-is-tor-both-paths", o.count('"IsTor":true') == 2, o.replace("\n", " ")[:200])
rc, o = sh("listeners with tor", "ss -H -lntup 2>&1")
bad = [l for l in o.splitlines() if l.strip() and not re.search(r"127\.0\.0\.1:|\[::1\]:|:68\b", l)]
tor_ports = sorted(set(re.findall(r"127\.0\.0\.1:(\d+)", o)))
r("only-local-listeners-with-tor", not bad, "ports %s; non-local: %s" % (tor_ports, bad[:3]))
rc, o = sh("tor NRestarts", "systemctl show tor -p NRestarts --value; systemctl --failed --no-legend --plain | cat")
r("tor-no-restarts-no-failed-units", o.split("\n")[0].strip() == "0" and not "\n".join(o.split("\n")[1:]).strip(), o.replace("\n", " ")[:200])
# ---- DNSPort short datagrams (KI-AV-046, libevent 2.1.13-4.1): length drop in place, then removed -------------------------------
SEND = "for n in 0 1 5 12 0 3; do python3 -I -c \"import socket,os;s=socket.socket(socket.AF_INET,socket.SOCK_DGRAM);s.sendto(os.urandom($n),('9.9.9.9',53));s.sendto(os.urandom($n),('127.0.0.1',9053))\"; done; sleep 3; systemctl show tor.service -p ActiveState -p NRestarts"
rc, o = sh("short datagrams, nft length drop in place", SEND, 90)
r("tor-survives-short-dns-datagrams-rule-in-place", "ActiveState=active" in o and "NRestarts=0" in o, o.replace("\n", " ")[-100:])
rc, o = sh("remove the length drop", "nft -a list chain inet archvm output | grep 'udp length' ; for h in $(nft -a list chain inet archvm output | awk '/udp length/{print $NF}'); do nft delete rule inet archvm output handle $h; done; nft list chain inet archvm output | grep -c 'udp length'")
gone = o.strip().endswith("0")
rc, o = sh("short datagrams, drop removed", SEND, 90)
r("tor-survives-short-dns-datagrams-without-nft-drop-libevent-fix", gone and "ActiveState=active" in o and "NRestarts=0" in o, "drop removed=%s; %s" % (gone, o.replace("\n", " ")[-100:]))
sh("put the length drop back", "nft insert rule inet archvm output meta nfproto ipv4 ip daddr 127.0.0.0/8 udp dport 9053 udp length '<' 25 counter drop; nft list chain inet archvm output | grep -c 'udp length'")
# ---- kill switch with Tor stopped: nothing may leave the guest, DNS included ------------------------------------------------------
rc, o = sh("kill switch with tor stopped", "nft list counter inet archvm drops 2>/dev/null | grep -o 'packets [0-9]*'; systemctl stop tor.service; systemctl is-active tor.service; timeout 12 curl -sS -m 8 https://check.torproject.org/api/ip 2>&1 | head -2; timeout 12 curl -sS -m 8 --socks5-hostname 127.0.0.1:9050 https://check.torproject.org/api/ip 2>&1 | head -2; timeout 8 curl -sS -m 5 http://93.184.216.34/ 2>&1 | head -1; getent hosts example.org; echo getent-rc=$?; ss -H -lntup | wc -l", 120)
r("kill-switch-tor-stopped-nothing-gets-out", '"IsTor"' not in o and "<html" not in o.lower() and "inactive" in o, o.replace("\n", " | ")[:300])
sh("start tor again", "systemctl start tor.service --no-block", 20)
rc, o = sh("relay list", "{ awk '$1==\"r\"{print $6}' /var/lib/tor/cached-microdesc-consensus; grep -aoE '[0-9]{1,3}(\\.[0-9]{1,3}){3} orport=[0-9]+' /usr/bin/tor | cut -d' ' -f1; } | sort -u > /tmp/relays.txt; wc -l < /tmp/relays.txt; cat /tmp/relays.txt", 60)
lines = o.strip().split("\n"); open(OUT + "/relays.txt", "w").write("\n".join(lines[1:]) + "\n")
r("guest-consensus-has-relays", len(lines) > 1000, "%s relays" % lines[0])
rc, o = sh("AVC", "{ journalctl -b --no-pager -o short-monotonic _TRANSPORT=audit; journalctl -b -k --no-pager -o short-monotonic; } 2>/dev/null | grep -E 'avc: +denied' | sed -E 's/^.*avc: +denied/avc: denied/' | sort | uniq -c | sort -rn | head -40; journalctl -b -k --no-pager | grep -c ARCHVM-KS", 60)
open(OUT + "/avc.txt", "w").write(o + "\n")
r("avc-listed", rc is not None, "%d line(s)" % len(o.strip().splitlines()))
sh("sync", "sync", 10)
time.sleep(3); ts = time.time(); qmp("system_powerdown")
while alive() and time.time() - ts < 90: nap(1)
r("acpi-powerdown-clean", not alive(), "%.0f s" % (time.time() - ts))
nap(1)
p = subprocess.run([HERE + "/tools/archvm-leakcheck", OUT + "/guest.pcap", "--relays", OUT + "/relays.txt"], capture_output=True, text=True)
open(OUT + "/leak.txt", "w").write(p.stdout + p.stderr)
r("pcap-only-dhcp-arp-and-tcp-to-relays", p.returncode == 0, " | ".join((p.stdout + p.stderr).strip().splitlines()[-3:])[:300])
qc = open(OUT + "/qemu-cmdline.txt").read()
r("host-qemu-has-no-writable-drive", "-drive" not in qc and "-cdrom" in qc and "-snapshot" not in qc, "only -cdrom (a read-only medium) on the QEMU command line")
finish(0)
PY
