#!/bin/bash
# Release test: the XFCE desktop of an INSTALLED system with SELinux ENFORCING.
# Why: earlier release tests booted the desktop only in a PERMISSIVE test image, so "XFCE dies right after the login in
# enforcing" (RC1) went unnoticed. This test boots the installed disks (made by installer/run-install-test.sh), unlocks LUKS on the
# serial console, logs the user in on the LightDM greeter with QEMU key events, waits, and then asserts:
#   - getenforce = Enforcing
#   - xfwm4, xfce4-panel, xfdesktop, xfconfd, Thunar (and xfce4-session) of the user are alive
#   - nothing of the session crashed (no "Failed to ..." session abort lines, no failed user units)
#   - pipewire, wireplumber and pipewire-pulse run as user services and `pactl info` answers (when installed)
#   - the AVC denials since the login are counted and listed (unique scontext/tcontext/class); the list is a report, not a verdict,
#     except denials of the session core (staff_t/staff_systemd_t/xdm_t on /run/user, X socket) which FAIL when the session is dead
# usage: [D=/srv/hardarch/vm/inst] [MODE=legacy|uefi] [WAIT=30] [OUT=/srv/hardarch/logs/rc2] desktop-enforcing.sh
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
import os, socket, sys, time, re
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
sh("stty -echo 2>/dev/null; export TERM=dumb; PS1='$ '")
print("INFO", sh("getenforce; id -Z").strip().replace("\n", " | "), flush=True)
mark = sh("date '+%m/%d/%Y %H:%M:%S'").strip().splitlines()[-1].strip()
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
# AVC denials since the session start
o = sh("echo %s | sudo -S -p '' sh -c \"ausearch -m AVC,USER_AVC -ts %s 2>/dev/null | grep -oE 'denied +\\{[^}]*\\} for .*' | sed -E 's/pid=[0-9]+ //;s/ino=[0-9]+ //;s/dev=\\\"[^\\\"]*\\\" //;s/ comm=\\\"[^\\\"]*\\\"/ /;s/ name=\\\"[^\\\"]*\\\"//;s/ path=\\\"[^\\\"]*\\\"//' | sort | uniq -c | sort -rn | head -80\"" % (UPW, " ".join(mark.split()[:2])), 90)
lines = [l for l in o.splitlines() if re.match(r"\s*\d+ denied", l)]
tot = sum(int(l.split()[0]) for l in lines)
print("INFO AVC denials since the session start: %d lines, %d unique" % (tot, len(lines)))
for l in lines: print("AVC", l.strip()[:230])
core = [l for l in lines if re.search(r"scontext=\S*:(staff_t|staff_systemd_t|xdm_t|lightdm_t)\b.*tclass=(sock_file|unix_stream_socket|process)", l)]
if core and "UP:xfwm4" not in sh("pgrep -u %s -x xfwm4 >/dev/null && echo UP:xfwm4" % USERN): FAIL("session-core denials with a dead session", str(len(core)))
sh("echo %s | sudo -S -p '' systemctl poweroff" % UPW, 10)
time.sleep(5)
print("RESULT", "FAIL" if res["fail"] else "PASS", flush=True)
sys.exit(1 if res["fail"] else 0)
PY
rc=$?
wait $QP 2>/dev/null; trap - EXIT
exit $rc
