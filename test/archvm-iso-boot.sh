#!/bin/bash
# P2 boot test of an archvm ISO under stock QEMU (docs/archvm/PLAN.md P2), the way the owner will run it: -cdrom, KVM, q35,
# virtio devices only, NO network. Everything is checked from the outside (QEMU monitor, serial log, screendump) and, on the
# debug flavour, from the root console on the serial port.
# Usage (build host): test/archvm-iso-boot.sh [--flavour debug|release] [--firmware bios|uefi] [--ram MB] [--timeout S]
#                                              [--out DIR] [--cmds FILE] [--noserial] ISO
#   debug   boots to the root console (serial-getty autologin), runs ~40 checks inside the guest, ejects the medium, powers off.
#   release has no console: BIOS only. Needs a TEST ISO of the release image (vmimage/build-iso.sh with
#           ARCHVM_ISO_APPEND='console=ttyS0,115200 ignore_loglevel systemd.show_status=1 archvm.noratelimit'); checks the
#           serial log, the greeter on the screen and the medium eject.
# Output: $OUT/{serial.log,results.txt,avc.txt,journal-warnings.txt,guest.txt,screen.png} (default OUT /srv/hardarch/archvm/test/<iso>-<fw>)
# Exit 0 only if every check passes. A boot that never reaches the console (ISO without the initrd hook, hook error) fails by timeout
# or by QEMU exit. Needs: qemu-system-x86_64 with KVM, OVMF (uefi), python3, pnmtopng.
set -uo pipefail
FLAVOUR=debug; FW=bios; RAM=4096; TMO=300; OUT=; CMDS=; NOSER=0
while [ $# -gt 0 ]; do case $1 in
  --flavour) FLAVOUR=$2; shift ;; --firmware) FW=$2; shift ;; --ram) RAM=$2; shift ;; --timeout) TMO=$2; shift ;; --out) OUT=$2; shift ;; --cmds) CMDS=$2; shift ;; --noserial) NOSER=1 ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] ISO" >&2; exit 2; }
case $FLAVOUR in debug|release) ;; *) echo "--flavour debug|release" >&2; exit 2 ;; esac
case $FW in bios|uefi) ;; *) echo "--firmware bios|uefi" >&2; exit 2 ;; esac
[ "$FLAVOUR" = release ] && [ "$FW" = uefi ] && { echo "release is tested with BIOS only (GRUB edit is not scripted)" >&2; exit 2; }
[ "$RAM" -le 4096 ] || { echo "guest RAM is capped at 4096 MB while the browser build runs" >&2; exit 2; }
OUT=${OUT:-/srv/hardarch/archvm/test/$(basename "$ISO" .iso)-$FW}
D=$(mktemp -d /tmp/archvm-isoboot.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
FWA=()
if [ $FW = uefi ]; then
  cp /usr/share/OVMF/OVMF_VARS_4M.fd "$D/vars.fd"
  FWA=(-drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd -drive if=pflash,format=raw,file="$D/vars.fd")
fi
date +%s.%N > "$D/t0"
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m "$RAM" -nodefaults -no-reboot "${FWA[@]}" \
  -cdrom "$ISO" -boot d \
  -display none -device virtio-vga -device virtio-keyboard-pci -device virtio-tablet-pci -device virtio-rng-pci \
  -device virtio-serial-pci -chardev null,id=c0 -device virtserialport,chardev=c0,name=org.archvm.clip.0 \
  -qmp unix:"$D/qmp.sock",server=on,wait=off \
  -chardev socket,id=s0,path="$D/ser.sock",server=on,wait=off,logfile="$OUT/serial.log" -serial chardev:s0 \
  < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$FLAVOUR" "$FW" "$D" "$OUT" "$TMO" "$QP" "$CMDS" "$NOSER" <<'PY'
import json, os, re, socket, subprocess, sys, time
flavour, fw, D, OUT, tmo, qp = sys.argv[1:7]; cmdfile = sys.argv[7] if len(sys.argv) > 7 else ""; noser = len(sys.argv) > 8 and sys.argv[8] == "1"; tmo = int(tmo); qp = int(qp)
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

# ---- BIOS release: edit the syslinux command line (Tab), add the serial console -------------------------------------------------
if flavour == "release":
    pass   # the ISO under test is built with ARCHVM_ISO_APPEND="console=ttyS0,115200 ignore_loglevel systemd.show_status=1 archvm.noratelimit" (same image, other menu text)
elif fw == "bios":
    pass   # the debug entry already has console=ttyS0 on its command line; syslinux boots by itself after its timeout

if flavour == "debug":
    m = expect(r"(?:root@\S+|\S+)\s*[#\$] ", tmo)
    boot = time.time() - t0
    r("reaches-root-console", bool(m), "%.0f s after QEMU start" % boot)
    if not m:
        open(OUT + "/serial-tail.txt", "wb").write(buf[-6000:])
        shot("screen"); finish(1)
    time.sleep(1); ser.sendall(b"\r"); time.sleep(1); pump(); buf = b""
    rc, o = run("stty -echo 2>/dev/null; export TERM=dumb; cat /etc/archvm-release; id -Z; getenforce")
    g = open(OUT + "/guest.txt", "w")
    def sh(title, cmd, timeout=60):
        rc, o = run(cmd, timeout); g.write("### %s\n$ %s\n(rc %s)\n%s\n\n" % (title, cmd, rc, o)); g.flush(); return rc, o
    rc, o = sh("flavour, context, enforce", "cat /etc/archvm-release; id -Z; getenforce; cat /sys/fs/selinux/enforce; cat /proc/cmdline")
    r("flavour-debug", "ARCHVM_FLAVOUR=debug" in o)
    L = o.split("\n")
    r("selinux-enforcing", len(L) > 3 and L[2] == "Enforcing" and L[3].startswith("1") and " enforcing=1" in L[3], "context " + (L[1] if len(L) > 1 else "?"))
    rc, o = sh("target", "systemctl get-default; systemctl is-system-running; systemctl is-active multi-user.target graphical.target lightdm.service")
    r("graphical-target-reached", "graphical.target" in o and o.count("\nactive") + (1 if o.startswith("active") else 0) >= 3 or o.count("active") >= 4, o.replace("\n", " "))
    rc, o = sh("failed units", "systemctl --failed --no-legend --plain | cat")
    r("no-failed-units", rc == 0 and not o.strip(), o.strip().replace("\n", "; ")[:300])
    rc, o = sh("boot time", "systemd-analyze 2>&1 | head -3")
    rc, o = sh("RAM image", "findmnt -no SOURCE,FSTYPE,TARGET /run/archvm/ram; losetup -a; stat -f -c '%T' /run/archvm/ram; ls -l /run/archvm/ram")
    r("squashfs-in-ram", "tmpfs" in o and "/run/archvm/ram/archvm.sfs" in o, o.replace("\n", " ")[:200])
    rc, o = sh("root", "grep -E ' / | /run/archvm' /proc/mounts")
    r("root-overlay", " / overlay rw," in o and "upperdir=/run/archvm/cow/upper" in o and "lowerdir=/run/archvm/lower" in o and " squashfs ro," in o and " tmpfs " in o.split(" / overlay")[0], "overlay + squashfs lower + tmpfs upper")
    rc, o = sh("no disk in use", "grep -E '^/dev/(sr|sd|vd|hd|nvme)' /proc/mounts; echo ---; cat /proc/swaps; echo ---; lsblk -no NAME,TYPE,MOUNTPOINT | grep -v '^loop' ; findmnt -rn -t ext2,ext3,ext4,xfs,btrfs,vfat,iso9660 || true")
    dev, rest = o.split("---", 1)
    r("medium-not-mounted", not dev.strip() and "iso9660" not in o, dev.strip())
    r("no-swap", len(rest.split("---")[0].strip().splitlines()) <= 1)
    rc, o = sh("kernel", "uname -r; cat /proc/modules; sysctl kernel.modules_disabled kernel.modprobe lkrg.block_modules")
    r("kernel-archvm", "-archvm" in o.split("\n")[0], o.split("\n")[0])
    r("lkrg-loaded", "lkrg" in o and "kernel.modules_disabled = 1" in o, "")
    rc, o = sh("module load refused", "insmod /usr/bin/true 2>&1; echo rc=$?; sysctl kernel.modules_disabled")   # a file that is no module: EPERM with modules_disabled, ENOEXEC without
    r("modules-locked", "not permitted" in o and "kernel.modules_disabled = 1" in o, o.replace("\n", " ")[:160])
    rc, o = sh("hardened_malloc", "cat /etc/ld.so.preload; sysctl vm.max_map_count; grep -c hardened_malloc /proc/1/maps; for p in $(pgrep -x systemd-journal) $(pgrep -x lightdm) $(pgrep -x Xorg); do echo $p $(tr '\\0' ' ' < /proc/$p/cmdline | cut -c1-30) $(grep -c hardened_malloc /proc/$p/maps); done")
    r("hardened-malloc-pid1", rc == 0 and re.search(r"libhardened_malloc", o) is not None and re.search(r"(?m)^[1-9]\d*$", o) is not None, o.replace("\n", " ")[:200])
    r("max-map-count", "vm.max_map_count = 1048576" in o)
    rc, o = sh("lightdm and X", "systemctl status lightdm.service --no-pager -n 5 | cat; pgrep -a Xorg | cut -c1-120; ls /tmp/.X11-unix 2>&1")
    r("lightdm-xorg", "active (running)" in o and "Xorg" in o, "")
    rc, o = sh("AVC denials", "{ journalctl -b --no-pager -o short-monotonic _TRANSPORT=audit; journalctl -b -k --no-pager -o short-monotonic; } 2>/dev/null | grep -E 'avc: +denied' | sed -E 's/^.*avc: +denied/avc: denied/; s/ pid=[0-9]+//; s/ ino=[0-9]+//' | sort | uniq -c | sort -rn | cut -c1-420")
    open(OUT + "/avc.txt", "w").write(o + "\n")
    r("avc-denials-listed", rc is not None, "%d distinct denial(s), see avc.txt" % (len(o.strip().splitlines()) if o.strip() else 0))
    rc, o = sh("journal warnings", "journalctl -b -p warning --no-pager -o short-monotonic 2>/dev/null | grep -v 'avc:' | cut -c1-300 | head -80")
    open(OUT + "/journal-warnings.txt", "w").write(o + "\n")
    rc, o = sh("memory", "free -m; grep -E 'Shmem:|MemAvailable|MemTotal' /proc/meminfo; df -h / /run /tmp /run/archvm/ram /run/archvm/cow | cat")
    if cmdfile:   # extra commands of the caller (exploration, one line each), output in extra.txt
        ex = open(OUT + "/extra.txt", "w")
        for line in open(cmdfile).read().splitlines():
            if line.startswith("!block"):   # QEMU's view of the drive: locked / tray_open / inserted
                b = next((b for b in qmp("query-block")["return"] if b.get("removable")), {})
                ex.write("!block locked=%s tray_open=%s inserted=%s\n\n" % (b.get("locked"), b.get("tray_open"), "inserted" in b)); continue
            if line.strip() and not line.startswith("#"):
                rc, o = run(line, 120); ex.write("$ %s\n(rc %s)\n%s\n\n" % (line, rc, o)); ex.flush()
        ex.close()
    # ---- eject the medium (QMP, no force): fails with 'locked' if the guest still holds the tray ----------------------------
    bl = qmp("query-block")["return"]
    dev = next((b["device"] or b.get("qdev") for b in bl if b.get("removable")), None)
    e = qmp("eject", device=dev) if dev else {"error": {"desc": "no removable drive"}}
    r("medium-eject-no-force", "error" not in e, "%s %s" % (dev, e.get("error", {}).get("desc", "")))
    time.sleep(2)
    rc, o = sh("after eject", "systemctl is-system-running; ls -l /dev/sr0 2>&1 | head -2; dmesg | tail -5; /usr/bin/lightdm --version 2>&1 | head -1; pgrep -c Xorg; echo alive")
    r("alive-after-eject", rc == 0 and "alive" in o and "Xorg" not in o.replace("pgrep", ""), o.split("\n")[0])
    # ---- the desktop is on the screen
    png = shot("screen")
    try:
        ppm = open(png[:-4] + ".ppm", "rb") if os.path.exists(png[:-4] + ".ppm") else None
    except Exception: ppm = None
    r("screenshot-taken", os.path.exists(png), png)
    rc, o = sh("poweroff", "sync", 10)
    # the power button of the QEMU window / `system_powerdown` (ACPI) must shut the guest down by itself
    ts = time.time(); qmp("system_powerdown")
    while alive() and time.time() - ts < 60: nap(1)
    r("acpi-powerdown-button", not alive(), "%.0f s" % (time.time() - ts))
    if not alive(): g.close(); finish(0)
    rc, o = sh("why no ACPI poweroff", "journalctl -b -u systemd-logind --no-pager | tail -8 | cut -c1-200; ls -l /dev/input/ | head; cat /proc/bus/input/devices | grep -E 'Name|Handlers' | head -12; udevadm info -q property -n /dev/input/event0 2>&1 | head -12", 30)
    ts = time.time(); ser.sendall(b"systemctl poweroff\r")
    while alive() and time.time() - ts < 180: nap(1)
    dt = time.time() - ts
    r("poweroff-under-180s", not alive(), "%.0f s" % dt)
    g.close(); finish(0)

# ---- release flavour: evidence from the serial log, the screen and the monitor -----------------------------------------------------
if noser:   # the ISO as shipped: no serial console, so only the screen, the monitor and the power button can be checked
    nap(40)
    png = shot("screen"); r("screenshot-taken", os.path.exists(png), png)
    ppm = open(png[:-4] + ".png", "rb").read() if os.path.exists(png) else b""
    r("screen-has-content", len(ppm) > 8000, "%d bytes of PNG (a black or empty screen is about 1 kB)" % len(ppm))
    bl = qmp("query-block")["return"]
    dev = next((b["device"] or b.get("qdev") for b in bl if b.get("removable")), None)
    e = qmp("eject", device=dev) if dev else {"error": {"desc": "no removable drive"}}
    r("medium-eject-no-force", "error" not in e, "%s %s" % (dev, e.get("error", {}).get("desc", "")))
    nap(3); r("alive-after-eject", alive() and qmp("query-status")["return"]["status"] == "running", "")
    qmp("system_powerdown"); ts = time.time()
    while alive() and time.time() - ts < 120: nap(1)
    r("acpi-poweroff", not alive(), "%.0f s" % (time.time() - ts)); finish(0)
m = expect(r"Reached target.*Graphical Interface", tmo, consume=False)
r("release-reaches-graphical-target", bool(m), "%.0f s after QEMU start" % (time.time() - t0))
nap(25)
pump(); log = buf.decode(errors="replace")
buf0 = open(OUT + "/serial.log", errors="replace").read()
r("release-initrd-ran", all(re.search(x, buf0) for x in (r"loop0: detected capacity change", r"enforcing=0 old_enforcing=1", r"overlayfs: .xino. feature", r"enforcing=1 old_enforcing=0")), "squashfs loop device, policy loaded and set permissive, overlay mounted, enforcing again (all before systemd)")
r("release-selinux-policy-loaded", re.search(r"type=1403|policy loaded|SELinux: +policy capability", buf0) is not None, "")
r("release-no-login-prompt-on-serial", not re.search(r"\blogin: ", buf0), "")
r("release-no-root-shell-on-serial", not re.search(r"(?m)^root@|^# $", buf0), "")
ok = re.search(r"Started .*Display Manager|LightDM", buf0) is not None
r("release-lightdm-started", ok, "")
avc = [l for l in buf0.splitlines() if "avc:  denied" in l or "avc: denied" in l]
open(OUT + "/avc.txt", "w").write("\n".join(avc) + "\n"); r("avc-denials-listed", True, "%d line(s), see avc.txt" % len(avc))
png = shot("screen"); r("screenshot-taken", os.path.exists(png), png)
bl = qmp("query-block")["return"]
dev = next((b["device"] or b.get("qdev") for b in bl if b.get("removable")), None)
e = qmp("eject", device=dev) if dev else {"error": {"desc": "no removable drive"}}
r("medium-eject-no-force", "error" not in e, "%s %s" % (dev, e.get("error", {}).get("desc", "")))
nap(3); shot("screen-after-eject")
r("alive-after-eject", alive(), "")
qmp("system_powerdown"); ts = time.time()
while alive() and time.time() - ts < 120: nap(1)
r("acpi-poweroff", not alive(), "%.0f s" % (time.time() - ts))
finish(0)
PY
RC=$?
echo "output: $OUT"
exit $RC
