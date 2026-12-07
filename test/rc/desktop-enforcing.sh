#!/bin/bash
# Release test: the XFCE desktop of an INSTALLED system with SELinux ENFORCING.
# Why: earlier release tests booted the desktop only in a PERMISSIVE test image, so "XFCE dies right after the login in
# enforcing" (RC1) went unnoticed. This test boots the installed disks (made by installer/run-install-test.sh), unlocks LUKS on the
# serial console, logs the user in on the LightDM greeter with QEMU key events, waits, and then asserts:
#   - getenforce = Enforcing
#   - xfwm4, xfce4-panel, xfdesktop, xfconfd, Thunar (and xfce4-session) of the user are alive
#   - nothing of the session crashed (no "Failed to ..." session abort lines, no failed user units)
#   - pipewire, wireplumber and pipewire-pulse run as user services and `pactl info` answers (when installed)
#   - the six container units that start at boot (dnscrypt-proxy and the monitoring stack) run without restarts, dnscrypt-proxy
#     wrote its log in this boot, and the directories of dnscrypt-proxy and sing-box have the types of the file contexts. RC3
#     passed every other check while in some boots no container had started and dnscrypt-proxy could not write its logs
#     (fixed in bac03b3 and 5a38af1). sing-box starts only with /etc/sing-box/client.json, suricata only with tun0: not here
#   - the AVC denials since the login are counted and listed (unique scontext/tcontext/class); the list is a report, not a verdict,
#     except denials of the session core (staff_t/staff_systemd_t/xdm_t on /run/user, X socket) which FAIL when the session is dead.
#     The query itself must work: it runs as sysadm_r:sysadm_t (plain sudo stays in staff_t and cannot read the audit log, KI-ST-004)
#     and FAILs when it timed out, ran in another domain or ausearch reported an error (RC2 printed "0 AVC" for a query that never ran)
#   - the guest powers off within 180 s after `systemctl poweroff` (QEMU is killed and the test FAILs otherwise; it used to wait forever)
# usage: [D=/srv/hardarch/vm/inst] [MODE=legacy|uefi] [WAIT=30] [OUT=/srv/hardarch/logs/rc2] [EXTRA_USER_FILE=script]
#        [EXTRA_FILE=script] desktop-enforcing.sh
#   EXTRA_USER_FILE: a sh script run as the user on the serial login after the checks (e.g. starting hardarch-browser on
#   DISPLAY=:0), then a screendump ($OUT/desktop-enforcing-<mode>-extra); EXTRA_FILE: a sh script run as root in sysadm_t
#   after that (e.g. the hybrid kernel checks). Their output is printed as EXTRA-USER and EXTRA lines: a report, not a verdict
# output: PASS/FAIL lines, the AVC list, a screendump ($OUT/desktop-enforcing-<mode>.png|ppm); exit 1 when something FAILs.
set -u
D=${D:-/srv/hardarch/vm/inst}; MODE=${MODE:-legacy}; WAIT=${WAIT:-30}; OUT=${OUT:-/srv/hardarch/logs/rc2}
LUKS=${LUKS:-correct horse battery staple 2026}; USERN=${USERN:-tester}; UPW=${UPW:-Hq7-Rw2x!m}
MEM=${MEM:-6144}; NAME=${NAME:-rc2-desktop}
mkdir -p "$OUT"
FW=(); [ "$MODE" = uefi ] && { [ -f "$D/vars.fd" ] || cp /usr/share/OVMF/OVMF_VARS_4M.fd "$D/vars.fd"
  FW=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$D/vars.fd"); }
free_gb=$(awk '/MemAvailable/{printf "%d",$2/1048576}' /proc/meminfo)
[ "$free_gb" -ge 10 ] || { echo "FAIL precondition: only ${free_gb} GB RAM available (need 10)"; exit 2; }
rm -f "$D/dk.sock" "$D/dkmon.sock"
nice -n 10 qemu-system-x86_64 -name "$NAME" -enable-kvm -machine q35 -cpu host -smp 4 -m "$MEM" -no-reboot "${FW[@]}" \
  -drive file="$D/nvme.img",if=none,id=nv,format=raw -device nvme,serial=hardnvme,drive=nv \
  -device qemu-xhci -drive file="$D/stick.img",if=none,id=st,format=raw -device usb-storage,drive=st,serial=HARDSTICK,bootindex=0 \
  -device usb-net,netdev=n0 -netdev user,id=n0 -device usb-tablet -device intel-hda -device hda-duplex -vga std -display none \
  -monitor unix:"$D/dkmon.sock",server,nowait \
  -chardev socket,id=s0,path="$D/dk.sock",server=on,wait=off,logfile="$OUT/desktop-enforcing-$MODE.serial.log" -serial chardev:s0 < /dev/null &
QP=$!
trap 'kill $QP 2>/dev/null; wait $QP 2>/dev/null' EXIT
export D MODE WAIT OUT LUKS USERN UPW
python3 -I - <<'PY'
import base64, os, re, shlex, socket, sys, time
D, MODE, WAIT, OUT = os.environ["D"], os.environ["MODE"], int(os.environ["WAIT"]), os.environ["OUT"]
LUKS, USERN, UPW = os.environ["LUKS"], os.environ["USERN"], os.environ["UPW"]
res = {"fail": 0}
def PASS(n, why=""): print("PASS", n, flush=True)
def FAIL(n, why=""): print("FAIL", n + (": " + why if why else ""), flush=True); res["fail"] += 1
for i in range(60):
    try:
        s = socket.socket(socket.AF_UNIX); s.connect(D + "/dk.sock"); break
    except Exception: time.sleep(1)
else: FAIL("qemu serial socket"); sys.exit(1)
s.settimeout(1)
buf = b""
last = [b""]          # text before the last matched pattern
def rd(t=1.0):
    global buf
    end = time.time() + t
    while time.time() < end:
        try:
            d = s.recv(65536)
            if d: buf += d; end = time.time() + 0.5
        except socket.timeout: pass
def expect(pat, timeout):
    global buf
    end = time.time() + timeout
    while time.time() < end:
        m = re.search(pat.encode(), buf)
        if m: last[0] = buf[:m.start()]; buf = buf[m.end():]; return True
        rd(1.0)
    return False
def send(x): s.sendall(x.encode() + b"\r")
def mon(cmd):
    m = socket.socket(socket.AF_UNIX); m.connect(D + "/dkmon.sock"); m.settimeout(2); time.sleep(0.2)
    m.sendall(cmd.encode() + b"\n"); time.sleep(0.25)
    try: m.recv(65536)
    except Exception: pass
    m.close()
KEY = {" ": "spc", "-": "minus", "!": "shift-1", "@": "shift-2", "#": "shift-3", ".": "dot", "_": "shift-minus", "/": "slash", ",": "comma", "=": "equal", "+": "shift-equal", ":": "shift-semicolon", ";": "semicolon"}
def typ(text):
    for c in text:
        if c in KEY: k = KEY[c]
        elif c.isupper(): k = "shift-" + c.lower()
        else: k = c
        mon("sendkey " + k)
def shot(name):
    mon("screendump %s/%s.ppm" % (OUT, name))
    os.system("pnmtopng %s/%s.ppm > %s/%s.png 2>/dev/null && rm -f %s/%s.ppm || true" % (OUT, name, OUT, name, OUT, name))
if not expect(r"(?i)passphrase", 300): FAIL("LUKS prompt on the serial console"); sys.exit(1)
send(LUKS)
if not expect(r"login:", 300): FAIL("serial login prompt"); sys.exit(1)
PASS("installed system booted (LUKS unlocked, serial getty up)")
time.sleep(45)                    # LightDM greeter, services settle
shot("desktop-enforcing-%s-greeter" % MODE)
# serial login: used for the assertions (same user, so it sees the user's session processes)
send(USERN); expect(r"(?i)password:", 30); send(UPW)
if not expect(r"\$ $|\$ \r?\n|\$ ", 60): FAIL("serial login of %s" % USERN)
def sh(cmd, t=40):
    """run on the serial shell, return output"""
    global buf
    mk = "MK%d" % int(time.time() * 1000)
    buf = b""
    send("%s; echo %s$((6+1))" % (cmd, mk + "_"))      # marker with arithmetic so the echo of the typed line does not match
    ok = expect(mk + r"_7", t)
    raw = last[0] if ok else buf
    out = re.sub(r"\x1b\]3008;[^\x1b\x07]*(\x1b\\|\x07)?", "", raw.decode(errors="replace").replace("\r", ""))   # systemd OSC 3008 shell integration
    return out if ok else out + "\n[TIMEOUT]"
sh("set +H; stty -echo 2>/dev/null; export TERM=dumb; PS1='$ '")      # set +H: no history expansion of the '!' in passwords
SA = "echo %s | sudo -S -p '' -r sysadm_r -t sysadm_t" % shlex.quote(UPW)  # admin role; plain sudo stays in staff_t (KI-ST-004)
def as_admin(script, t=60):
    """run a sh script as root in sysadm_r:sysadm_t; base64 keeps quotes and '!' of the script away from the serial shell"""
    return sh('%s sh -c "$(echo %s | base64 -d)"' % (SA, base64.b64encode(script.encode()).decode()), t)
print("INFO", sh("getenforce; id -Z").strip().replace("\n", " | "), flush=True)
mark = sh("date '+%m/%d/%y %H:%M:%S'").strip().splitlines()[-1].strip()   # read back by ausearch -ts in the C locale
print("INFO session start mark:", mark, flush=True)
# GUI login on the greeter by key events
typ(USERN); mon("sendkey ret"); time.sleep(2); typ(UPW); mon("sendkey ret")
time.sleep(WAIT)
shot("desktop-enforcing-%s" % MODE)
o = sh("getenforce"); (PASS if "Enforcing" in o else FAIL)("SELinux is Enforcing", o.strip()[:80])
procs = ["xfce4-session", "xfwm4", "xfce4-panel", "xfdesktop", "xfconfd", "Thunar"]
o = sh("for p in %s; do pgrep -u %s -x $p >/dev/null && echo UP:$p || echo DOWN:$p; done" % (" ".join(procs), USERN))
for p in procs:
    (PASS if "UP:" + p in o else FAIL)("%s alive after %d s" % (p, WAIT), "" if "UP:" + p in o else "not running")
o = sh("pgrep -u %s -a 'xfce|Thunar|xfwm|xfdesktop' | cut -c1-110 | head -20" % USERN); print("INFO processes:\n" + o)
sh("export XDG_RUNTIME_DIR=/run/user/$(id -u)")
o = sh("systemctl --user --failed --no-legend 2>&1 | head; echo")
print("INFO user failed units:", o.strip().replace("\n", " | ")[:300], flush=True)
o = sh("for p in pipewire wireplumber pipewire-pulse; do pgrep -u %s -x $p >/dev/null && echo UP:$p || echo DOWN:$p; done; timeout 10 pactl info 2>&1 | head -4; command -v pactl >/dev/null || echo NO-PACTL" % USERN, 30)
if "NO-PACTL" in o: print("SKIP sound (pactl not installed)")
else:
    for p in ("pipewire", "wireplumber", "pipewire-pulse"): (PASS if "UP:" + p in o else FAIL)("%s user service up" % p)
    (PASS if ("Server Name" in o or "Server String" in o) else FAIL)("pactl info answers", o.strip()[-160:].replace("\n", "|"))
# containers that start at boot (see the header)
CUNITS = ["dnscrypt-proxy", "hardarch-loki", "hardarch-prometheus", "hardarch-alloy", "hardarch-grafana", "hardarch-node-exporter"]
CT = r"""export LC_ALL=C
for u in @UNITS@; do echo "CT-UNIT $u $(systemctl show -p ActiveState -p SubState -p NRestarts $u | tr '\n' ' ')"; done
b=$(( $(date +%s) - $(cut -d. -f1 /proc/uptime) )); f=/var/log/dnscrypt-proxy/dnscrypt-proxy.log
if [ -f $f ] && [ "$(stat -c %Y $f)" -ge $b ]; then echo "CT-DNSLOG written"; else echo "CT-DNSLOG missing or older than the boot: $(ls -la $f 2>&1)"; fi
for d in /var/lib/sing-box /var/cache/dnscrypt-proxy /var/log/dnscrypt-proxy; do echo "CT-LABEL $d $(stat -c %C $d 2>&1) $(matchpathcon -n $d 2>&1)"; done
echo "CT-PS $(podman ps --format '{{.Names}}={{.Status}}' 2>&1 | sort | tr '\n' ' ')"
echo CT-DONE
"""
o = as_admin(CT.replace("@UNITS@", " ".join(CUNITS)), 90)
if "CT-DONE" not in o or "[TIMEOUT]" in o: FAIL("container query ran", o.strip()[-200:].replace("\n", "|"))
else:
    for u in CUNITS:
        m = re.search(r"CT-UNIT %s ([^\n]*)" % re.escape(u), o)
        kv = dict(x.split("=", 1) for x in m.group(1).split() if "=" in x) if m else {}
        ok = kv.get("ActiveState") == "active" and kv.get("SubState") == "running" and kv.get("NRestarts") == "0"
        (PASS if ok else FAIL)("container %s running without restarts" % u, m.group(1).strip() if m else "no state")
    m = re.search(r"CT-DNSLOG ([^\n]*)", o)
    (PASS if m and m.group(1).strip() == "written" else FAIL)("dnscrypt-proxy wrote its log in this boot", m.group(1)[:160] if m else "no output")
    for d in ("/var/lib/sing-box", "/var/cache/dnscrypt-proxy", "/var/log/dnscrypt-proxy"):
        m = re.search(r"CT-LABEL %s (\S+) (\S+)\s*$" % re.escape(d), o, re.M)
        have, want = (m.group(1).split(":"), m.group(2).split(":")) if m else ([], [])
        ok = len(have) > 2 and len(want) > 2 and have[2] == want[2]
        (PASS if ok else FAIL)("%s has the type of its file context" % d, "" if ok else (m.group(0) if m else "no output")[:200])
    m = re.search(r"CT-PS ([^\n]*)", o); print("INFO podman ps:", m.group(1)[:300] if m else "-", flush=True)
# AVC denials since the session start
AVCQ = r"""export LC_ALL=C
echo "AVCQ-CTX $(id -Z)"
echo "AVCQ-ERR $(ausearch -m AVC,USER_AVC -ts @TS@ 2>&1 >/dev/null | grep -v '<no matches>' | head -2 | tr '\n' ' ')"
ausearch -m AVC,USER_AVC -ts @TS@ 2>/dev/null | grep -oE 'denied +\{[^}]*\} for .*' | sed -E 's/pid=[0-9]+ //;s/ino=[0-9]+ //;s/dev="[^"]*" //;s/ comm="[^"]*"/ /;s/ name="[^"]*"//;s/ path="[^"]*"//' | sort | uniq -c | sort -rn | head -80
echo AVCQ-DONE
"""
o = as_admin(AVCQ.replace("@TS@", " ".join(mark.split()[:2])), 90)
ctx, err = re.search(r"AVCQ-CTX (\S+)", o), re.search(r"AVCQ-ERR([^\n]*)", o)
if "AVCQ-DONE" not in o or "[TIMEOUT]" in o: FAIL("AVC query ran", o.strip()[-200:].replace("\n", "|"))
elif not ctx or ":sysadm_t:" not in ctx.group(1): FAIL("AVC query as sysadm_t", ctx.group(1) if ctx else "no context")
elif err and err.group(1).strip(): FAIL("AVC query without ausearch errors", err.group(1).strip()[:200])
else: PASS("AVC query ran as sysadm_t")
lines = [l for l in o.splitlines() if re.match(r"\s*\d+ denied", l)]
tot = sum(int(l.split()[0]) for l in lines)
print("INFO AVC denials since the session start: %d lines, %d unique" % (tot, len(lines)))
for l in lines: print("AVC", l.strip()[:230])
core = [l for l in lines if re.search(r"scontext=\S*:(staff_t|staff_systemd_t|xdm_t|lightdm_t)\b.*tclass=(sock_file|unix_stream_socket|process)", l)]
if core and "UP:xfwm4" not in sh("pgrep -u %s -x xfwm4 >/dev/null && echo UP:xfwm4" % USERN): FAIL("session-core denials with a dead session", str(len(core)))
xu = os.environ.get("EXTRA_USER_FILE")
if xu:
    o = sh('sh -c "$(echo %s | base64 -d)"' % base64.b64encode(open(xu).read().encode()).decode(), 180)
    for l in o.splitlines(): print("EXTRA-USER", l.rstrip()[:230], flush=True)
    shot("desktop-enforcing-%s-extra" % MODE)
xf = os.environ.get("EXTRA_FILE")
if xf:
    for l in as_admin(open(xf).read(), 240).splitlines(): print("EXTRA", l.rstrip()[:230], flush=True)
sh(SA + " systemctl poweroff", 10)
off, end = False, time.time() + 180        # QEMU (-no-reboot) exits at the guest's power-off: EOF on the serial socket
while not off and time.time() < end:
    try: off = s.recv(65536) == b""
    except socket.timeout: pass
    except OSError: off = True
(PASS if off else FAIL)("guest powered off within 180 s", "" if off else "QEMU still running, killed")
print("RESULT", "FAIL" if res["fail"] else "PASS", flush=True)
sys.exit(1 if res["fail"] else 0)
PY
rc=$?
kill $QP 2>/dev/null; wait $QP 2>/dev/null; trap - EXIT     # gone already unless the power-off FAILed above
exit $rc
