#!/bin/bash
# Repeat the A12 browser smoke test with a persistent test profile inside a
# disposable offline container. Pass exact LibreWolf, hardened-malloc and glycin archives.
# Usage on the build host: bash test/archvm-librewolf-render.sh LW.pkg.tar.zst HM.pkg.tar.zst GLYCIN.pkg.tar.zst
set -euo pipefail
if [ "$#" != 3 ]; then echo "Expected LibreWolf, hardened-malloc and glycin package files" >&2; exit 2; fi
W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
LW=$(realpath -e "$1")
HM=$(realpath -e "$2")
GL=$(realpath -e "$3")
sha256sum "$LW" "$HM" "$GL"
podman run -i --rm --pull=never --network none --user 0 --pid=private \
  --memory=6g --pids-limit=500 --shm-size=512m -v "$W/snap:/snap:ro" \
  -v "$LW:/pk/${LW##*/}:ro" -v "$HM:/pk/${HM##*/}:ro" \
  -v "$GL:/pk/${GL##*/}:ro" "$IMG" bash -s <<'CONTAINER'
set -euo pipefail
sed -i '/^Server = http/d' /etc/pacman.conf
pacman -Sy --noconfirm >/tmp/db.log 2>&1 || { tail -8 /tmp/db.log; exit 2; }
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/install.log 2>&1 || { tail -8 /tmp/install.log; exit 2; }
pacman -S --needed --noconfirm python-gobject >/tmp/gi.log 2>&1 || { tail -8 /tmp/gi.log; exit 2; }
pacman -Q librewolf hardened-malloc glycin
pacman -Qq >/tmp/installed
if grep -E '^ffmpeg($|[0-9-])' /tmp/installed; then exit 1; else [ "$?" = 1 ] || exit 2; fi
echo "PASS no ffmpeg package"
for p in /usr/lib/libavcodec.so* /usr/lib/libavformat.so*; do
  if test -e "$p"; then echo "unexpected $p"; exit 1; fi
done
echo "PASS no /usr/lib/libavcodec.so* or libavformat.so*"
useradd -m tester
echo /usr/lib/libhardened_malloc.so >/etc/ld.so.preload
su tester -c 'mkdir -p /home/tester/profile && echo "user_pref(\"devtools.console.stdout.content\", true);" >/home/tester/profile/user.js'
cd /home/tester
cat > /tmp/render.html <<'PAGE'
<!doctype html><meta charset="utf-8"><title>archvm render</title>
<style>
html,body{margin:0;height:100%;background:#f00}
main{position:absolute;inset:0;display:grid;grid-template-columns:1fr 1fr}
canvas{width:100%;height:100%;min-width:0;min-height:0}
</style>
<main><div></div><canvas width="80" height="80"></canvas></main>
<script>
const run=Number(location.search.slice(1));
const objects=Array.from({length:300000},(_,i)=>({id:i,text:"archvm-"+(i%97)}));
const clone=JSON.parse(JSON.stringify(objects));
let sum=0;
for (const obj of clone) sum+=obj.id;
if(sum!==44999850000 || clone[299999].text!==objects[299999].text)throw Error("wrong sum");
const g=document.querySelector("canvas").getContext("2d");
g.fillStyle=run%2?"#0000ff":"#ffff00";
g.fillRect(0,0,80,80);
document.querySelector("div").style.background="#00ff00";
console.log("archvm-render-ok "+run+" "+sum);
</script>
PAGE
chmod 644 /tmp/render.html
for i in 1 2 3 4 5; do
  rc=0
  su tester -c "cd /home/tester && MOZ_HEADLESS=1 timeout 90 /usr/bin/librewolf --headless --no-remote --profile /home/tester/profile --window-size 800,600 --screenshot /home/tester/shot-$i.png 'file:///tmp/render.html?$i'" >"/tmp/log-$i" 2>&1 || rc=$?
  echo "run=$i rc=$rc"
  if [ "$rc" != 0 ] || ! grep -F "archvm-render-ok $i 44999850000" "/tmp/log-$i"; then tail -10 "/tmp/log-$i"; exit 1; fi
  if grep -iE 'hardened_malloc|fatal allocator|segmentation|abort|crash report' "/tmp/log-$i"; then exit 1; else [ "$?" = 1 ] || exit 2; fi
  test -s "shot-$i.png"
done

# The background stays red unless the JavaScript work completes. Alternating
# canvas colours distinguish this run's screenshot from the preceding one.
su tester -c 'python3 -' <<'PY'
import hashlib
from pathlib import Path

import gi
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf

for run in range(1, 6):
    path = Path(f"shot-{run}.png")
    image = GdkPixbuf.Pixbuf.new_from_file(str(path))
    if (image.get_width(), image.get_height()) != (800, 600):
        raise SystemExit(f"Unexpected dimensions in {path}")
    pixels = image.get_pixels()
    right = (0, 0, 255) if run % 2 else (255, 255, 0)
    for y in (100, 300, 500):
        for x in (100, 200, 300, 500, 600, 700):
            pos = y * image.get_rowstride() + x * image.get_n_channels()
            rgb = tuple(pixels[pos:pos + 3])
            expected = (0, 255, 0) if x < 400 else right
            if rgb != expected:
                raise SystemExit(f"{path} at {x},{y} expected {expected}, got {rgb}")
    print(f"PASS {path} sha256={hashlib.sha256(path.read_bytes()).hexdigest()}")
print("PASS 5 launches, 90 RGB samples")
PY
CONTAINER
