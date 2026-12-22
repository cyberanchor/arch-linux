#!/bin/bash
# Exercise the nested display on an offline Xvfb desktop in a disposable container.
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
    -v "$PWD/world/patches/librewolf-mode:/tmp/mode:ro" \
    -v "$PWD/test/archvm-browser-x11.sh:/tmp/gui:ro" "$image" timeout 160 bash /tmp/gui --inside
fi
sed -i '/^Server = http/d' /etc/pacman.conf
pacman -Sy --noconfirm >/tmp/db.log 2>&1 || { tail /tmp/db.log; exit 2; }
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/install.log 2>&1 || { tail /tmp/install.log; exit 2; }
pacman -S --noconfirm --needed xorg-server-xvfb xorg-server-xephyr xorg-xauth xorg-xrandr xorg-xprop xfwm4 ttf-dejavu >/tmp/x.log 2>&1 || { tail /tmp/x.log; exit 2; }
useradd -m tester
echo /usr/lib/libhardened_malloc.so >/etc/ld.so.preload
if [[ $PREBUILD == 1 ]]; then
  echo "PREBUILD: testing launcher and policy on earlier package"
  install -m755 /tmp/mode /usr/bin/librewolf-mode
  cat /tmp/lock >>/usr/lib/librewolf/librewolf.cfg
fi
cd /home/tester
cat >/tmp/window.py <<'PY'
import re
import os
import pathlib
import time
import subprocess
def titles(nested):
    def props(*args):
        return subprocess.run(["xprop", "-display", nested, *args],
            capture_output=True, text=True, timeout=4).stdout
    windows = re.findall(r"0x[0-9a-f]+", props("-root","_NET_CLIENT_LIST"))
    return [props("-id", w, "WM_CLASS", "_NET_WM_NAME") for w in windows]

root = pathlib.Path(os.environ["XDG_RUNTIME_DIR"])
parent_auth = os.environ["XAUTHORITY"]
for mode in ("hardened","hardened-wasm","strict"):
    os.environ["XAUTHORITY"] = parent_auth
    process = subprocess.Popen(["librewolf-mode",mode,"file:///tmp/fixture.html"])
    result = []
    for _ in range(140):
        if process.poll() is not None:
            raise SystemExit("launcher exited early")
        time.sleep(.25)
        names = list(root.glob("archvm-browser.*/display"))
        if not names or not (n := names[0].read_text().strip()):
            continue
        nested = ":" + n
        assert nested != os.environ["DISPLAY"]
        auth = str(names[0].parent / "Xauthority")
        os.environ["XAUTHORITY"] = auth
        result = titles(nested)
        marker = {"hardened": "ARCHVM-ACTIVE", "hardened-wasm": "ARCHVM-WASM", "strict": "ARCHVM-STATIC"}[mode]
        if _ in (25,65): print("windows",result,flush=True)
        if any(marker in x for x in result):
            break
    else:
        raise SystemExit("window title missing: "+repr(result))
    # An unauthenticated X client must be refused.
    refused = subprocess.run(["xrandr","--current"], env=dict(os.environ, DISPLAY=nested,XAUTHORITY="/dev/null"),
                             stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    assert refused.returncode != 0
    print("PASS",mode,marker,"on",nested,"empty cookie rejected",flush=True)
    # Close this test's nested server and wait for the wrapper to unlink its temporary profile.
    children = pathlib.Path(f"/proc/{process.pid}/task/{process.pid}/children").read_text().split()
    servers = [pid for pid in children if pathlib.Path(f"/proc/{pid}/comm").read_text().strip()=="Xephyr"]
    if len(servers) != 1:
        raise SystemExit("expected one nested server")
    os.kill(int(servers[0]),15)
    process.wait(timeout=20)
    assert not names[0].parent.exists()
PY
echo '<!doctype html><title>ARCHVM-STATIC</title><script>document.title=typeof WebAssembly=="object"?"ARCHVM-WASM":"ARCHVM-ACTIVE"</script>' >/tmp/fixture.html
su tester -c 'mkdir -m700 /home/tester/run; XDG_RUNTIME_DIR=/home/tester/run xvfb-run -a python3 -I /tmp/window.py'
