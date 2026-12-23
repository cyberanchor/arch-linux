#!/bin/bash
# Exercise the archvm launcher (overlay-archvm/.../librewolf-mode: shared desktop, no Xephyr) on an offline Xvfb desktop
# in a disposable container. The package itself must not ship a launcher or extra menu entries (KI-AV-029).
set -euo pipefail
if [[ ${1:-} != --inside ]]; then
  [[ $# == 2 ]] || exit 2
  lw=$(realpath -e "$1")
  hm=$(realpath -e "$2")
  cd "$(dirname "$(realpath "$0")")/.."
  W=${W:-/srv/hardarch/world}
  image=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
  gl=("$W"/out/glycin/glycin-[0-9]*.pkg.tar.zst)
  [[ ${#gl[@]} == 1 && -f ${gl[0]} ]] || exit 2
  exec podman run --rm --network none --pull=never --user 0 --pid=private \
    --memory=6g --pids-limit=1800 --shm-size=512m -e PREBUILD="${PREBUILD:-0}" \
    -v "$W/snap:/snap:ro" -v "$lw:/pk/lw.pkg.tar.zst:ro" -v "$hm:/pk/hm.pkg.tar.zst:ro" \
    -v "${gl[0]}:/pk/glycin.pkg.tar.zst:ro" \
    -v "$PWD/world/patches/librewolf-archvm.cfg:/tmp/lock:ro" \
    -v "$PWD/overlay-archvm/rootfs/usr/local/bin/librewolf-mode:/tmp/mode:ro" \
    -v "$PWD/test/archvm-browser-x11.sh:/tmp/gui:ro" "$image" timeout 160 bash /tmp/gui --inside
fi
sed -i '/^Server = http/d' /etc/pacman.conf
pacman -Sy --noconfirm >/tmp/db.log 2>&1 || { tail /tmp/db.log; exit 2; }
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/install.log 2>&1 || { tail /tmp/install.log; exit 2; }
pacman -S --noconfirm --needed xorg-server-xvfb xorg-xauth xorg-xrandr xorg-xprop xfwm4 ttf-dejavu >/tmp/x.log 2>&1 || { tail /tmp/x.log; exit 2; }
useradd -m tester
echo /usr/lib/libhardened_malloc.so >/etc/ld.so.preload
# KI-AV-029: the package has no launcher and exactly one (upstream) desktop entry; the launcher comes from the image overlay.
[[ ! -e /usr/bin/librewolf-mode ]] || { echo "package still ships /usr/bin/librewolf-mode" >&2; exit 1; }
[[ $(ls /usr/share/applications/ | grep -ci 'librewolf\|archvm') == 1 && -e /usr/share/applications/librewolf.desktop ]] \
  || { echo "package desktop entries:"; ls /usr/share/applications; exit 1; }
! grep -q 'librewolf-mode' /usr/share/applications/librewolf.desktop || { echo "package desktop entry uses the launcher" >&2; exit 1; }
install -m755 /tmp/mode /usr/local/bin/librewolf-mode
if [[ $PREBUILD == 1 ]]; then
  echo "PREBUILD: testing launcher and policy on earlier package"
  cat /tmp/lock >>/usr/lib/librewolf/librewolf.cfg
fi
cd /home/tester
cat >/tmp/window.py <<'PY'
import re
import os
import pathlib
import signal
import subprocess
import time

def titles():
    def props(*args):
        return subprocess.run(["xprop", *args], capture_output=True, text=True, timeout=4).stdout
    windows = re.findall(r"0x[0-9a-f]+", props("-root", "_NET_CLIENT_LIST"))
    return [props("-id", w, "WM_CLASS", "_NET_WM_NAME") for w in windows]

root = pathlib.Path(os.environ["XDG_RUNTIME_DIR"])
wm = subprocess.Popen(["dbus-run-session", "--", "xfwm4", "--compositor=off"])
for mode in ("hardened", "hardened-wasm", "strict"):
    process = subprocess.Popen(["librewolf-mode", mode, "file:///tmp/fixture.html"], start_new_session=True)
    marker = {"hardened": "ARCHVM-ACTIVE", "hardened-wasm": "ARCHVM-WASM", "strict": "ARCHVM-STATIC"}[mode]
    result = []
    for n in range(160):
        if process.poll() is not None:
            raise SystemExit("launcher exited early")
        time.sleep(.25)
        result = titles()
        if n in (25, 65): print("windows", result, flush=True)
        if any(marker in x for x in result):
            break
    else:
        raise SystemExit("window title missing: " + repr(result))
    # The launcher must use the shared desktop: no nested X server anywhere.
    ps = subprocess.run(["ps", "-eo", "comm"], capture_output=True, text=True).stdout.split()
    assert "Xephyr" not in ps, "a nested X server is running"
    assert len(list(root.glob("archvm-browser.*"))) == 1
    print("PASS", mode, marker, "on the shared display", os.environ["DISPLAY"], flush=True)
    # Stop this test's browser and wait for the wrapper to remove its temporary profile.
    os.killpg(process.pid, signal.SIGTERM)
    process.wait(timeout=30)
    for _ in range(40):
        if not list(root.glob("archvm-browser.*")): break
        time.sleep(.25)
    assert not list(root.glob("archvm-browser.*")), "temporary profile left behind"
    for _ in range(40):
        if not titles(): break
        time.sleep(.25)
wm.terminate()
PY
echo '<!doctype html><title>ARCHVM-STATIC</title><script>document.title=typeof WebAssembly=="object"?"ARCHVM-WASM":"ARCHVM-ACTIVE"</script>' >/tmp/fixture.html
su tester -c 'mkdir -m700 /home/tester/run; XDG_RUNTIME_DIR=/home/tester/run xvfb-run -a python3 -I /tmp/window.py'
