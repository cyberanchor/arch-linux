#!/bin/bash
# RC2: guest-side SELinux denials of the PLAIN release ISO (no root console in that image). The ISO stays the unchanged -cdrom; kernel and
# initrd are read out of the ISO (bsdtar, read only) and booted directly with the ISO's own command line (vmimage/cmdline) plus
# "console=ttyS0,115200 ignore_loglevel archvm.noratelimit", so the kernel log with the audit records goes to the serial port (the syslinux editor cannot take
# that long a line). The desktop session starts by autologin; the test waits, takes a screenshot (must not be black) and lists every
# "avc: denied" record. It is the same squashfs, overlay and policy as shipped; only the command line differs.
# Usage (build host): test/archvm-release-avc.sh [--out DIR] [--wait S] RELEASE_ISO
# Output: $OUT/{results.txt,serial.log,avc.txt,screen.png}   Exit 0 only if every check passes.
set -uo pipefail
OUT=; WAIT=150
while [ $# -gt 0 ]; do case $1 in
  --out) OUT=$2; shift ;; --wait) WAIT=$2; shift ;;
  -*) echo "unknown option $1" >&2; exit 2 ;; *) ISO=$1 ;; esac; shift; done
[ -f "${ISO:-}" ] || { echo "usage: $0 [options] RELEASE_ISO" >&2; exit 2; }
HERE=$(cd "$(dirname "$0")/.." && pwd)
OUT=${OUT:-/srv/hardarch/archvm/test/release-avc}
D=$(mktemp -d /tmp/archvm-ravc.XXXXXX); trap 'kill $QP 2>/dev/null; rm -rf "${D:?}"' EXIT
rm -rf "${OUT:?}"; mkdir -p "$OUT"
bsdtar -xf "$ISO" -C "$D" arch/boot/x86_64/vmlinuz-linux-hardened-custom arch/boot/x86_64/initramfs-linux-hardened-custom.img || { echo "cannot read kernel/initrd from the ISO" >&2; exit 2; }
CL="$(cat "$HERE/vmimage/cmdline") console=ttyS0,115200 ignore_loglevel archvm.noratelimit"
ARCHVM_NO_SANDBOX=${ARCHVM_NO_SANDBOX:-0} "$HERE/tools/archvm-run" --kernel "$D/arch/boot/x86_64/vmlinuz-linux-hardened-custom" --initrd "$D/arch/boot/x86_64/initramfs-linux-hardened-custom.img" --append "$CL" --display none --ram 3072 --net user --qmp "$D/qmp.sock" \
  --serial-socket "$D/ser.sock" --serial-log "$OUT/serial.log" "$ISO" < /dev/null > "$OUT/qemu.out" 2>&1 &
QP=$!
python3 -I - "$D" "$OUT" "$QP" "$WAIT" <<'PY'
import json, os, re, socket, subprocess, sys, time
D, OUT, qp, wait = sys.argv[1], sys.argv[2], int(sys.argv[3]), int(sys.argv[4])
res = []
def r(n, ok, d=""): res.append((n, ok, d)); print("RESULT %s %s %s" % (n, "PASS" if ok else "FAIL", d), flush=True)
def conn(path, n=60):
    s = socket.socket(socket.AF_UNIX)
    for _ in range(n):
        try: s.connect(path); return s
        except OSError: time.sleep(0.5)
    raise SystemExit("cannot connect " + path)
qs = conn(D + "/qmp.sock"); qf = qs.makefile("rw")
def qmp(cmd, **a):
    qf.write(json.dumps({"execute": cmd, "arguments": a}) + "\n"); qf.flush()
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
    except Exception: pass

end = time.time() + wait
while time.time() < end: pump(); time.sleep(0.2)
txt = buf.decode(errors="replace")
open(OUT + "/serial-captured.txt", "w").write(txt)
r("serial-console-got-the-kernel-log", "Linux version" in txt or "audit:" in txt or "SELinux" in txt, "%d bytes of kernel log" % len(txt))
r("release-flavour-no-login-prompt", "login:" not in txt, "no getty on the serial port in the release image")
p = OUT + "/screen.ppm"; qmp("screendump", filename=p)
try: subprocess.run("pnmtopng %s > %s.png && rm -f %s" % (p, p[:-4], p), shell=True, check=True, stderr=subprocess.DEVNULL)
except Exception: pass
sz = os.path.getsize(OUT + "/screen.png") if os.path.exists(OUT + "/screen.png") else 0
r("desktop-screen-not-black", sz > 20000, "screenshot %d bytes" % sz)
avc = sorted(set(re.sub(r"^.*?avc: +denied", "avc: denied", re.sub(r"audit\(\S+\)", "", re.sub(r" (pid|ino)=\d+", "", l))) for l in txt.splitlines() if "avc:" in l and "denied" in l))
open(OUT + "/avc.txt", "w").write("\n".join(avc) + "\n")
r("avc-list-written", True, "%d distinct denial record(s), see avc.txt" % len(avc))
r("selinux-enforcing-on-the-command-line", "enforcing=1" in txt, "kernel command line printed by the kernel")
r("denials-are-enforced-not-permissive", "permissive=1" not in "\n".join(avc), "")
qmp("system_powerdown"); time.sleep(5)
with open(OUT + "/results.txt", "w") as f:
    for n, ok, d in res: f.write("%s %s %s\n" % (n, "PASS" if ok else "FAIL", d))
try: os.kill(qp, 9)
except OSError: pass
n = sum(1 for x in res if not x[1]); print("== %d checks, %d failed" % (len(res), n)); sys.exit(1 if n else 0)
PY
