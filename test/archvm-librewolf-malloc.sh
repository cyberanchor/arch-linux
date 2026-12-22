#!/bin/bash
# archvm LibreWolf package (PLAN.md A12): no ffmpeg, no mozjemalloc, runs on the preloaded hardened_malloc.
# The package before A12 (mozjemalloc) under a global hardened_malloc preload dies at start:
# "fatal allocator error: invalid uninitialized allocator usage" (SIGSEGV); all 8 checks fail on it.
# Runs on the build server in the world image, needs root podman. Loads a local page headless with
# /etc/ld.so.preload = hardened_malloc and checks that every librewolf process (parent and content) maps it.
#
# usage: test/archvm-librewolf-malloc.sh [librewolf package dir]   (default /srv/hardarch/world/out/librewolf)
# exit 0 = all checks pass
set -euo pipefail
LW=${1:-/srv/hardarch/world/out/librewolf}
W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
HM=${HM:-/srv/hardarch/own/out/hardened-malloc}
pk() { ls "$1"/"$2"-[0-9]*.pkg.tar.zst | grep -v -- -debug- | head -1; }
PKGS=("$(pk "$HM" hardened-malloc)" "$(pk "$LW" librewolf)")
for p in "${PKGS[@]}"; do [ -f "$p" ] || { echo "missing package: $p" >&2; exit 2; }; done
echo "packages: ${PKGS[*]##*/}"
echo "host vm.max_map_count: $(cat /proc/sys/vm/max_map_count)"

podman run --rm --privileged --user 0 --network none -v "$W/snap:/snap:ro" \
  $(for p in "${PKGS[@]}"; do printf -- '-v %s:/pk/%s:ro ' "$p" "${p##*/}"; done) "$IMG" bash -c '
set -u
pass=0 fail=0
ok() { echo "PASS $1"; pass=$((pass+1)); }
ko() { echo "FAIL $1: $2"; fail=$((fail+1)); }
lw=$(ls /pk/librewolf-*.pkg.tar.zst)
if bsdtar -xOf "$lw" .PKGINFO | grep -q "^depend = ffmpeg"; then ko no-ffmpeg-depend "package depends on ffmpeg"; else ok no-ffmpeg-depend; fi

sed -i "/^Server = http/d" /etc/pacman.conf
pacman -Sy --noconfirm >/dev/null 2>&1
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/pacman.log 2>&1 || { tail -5 /tmp/pacman.log; exit 2; }
pacman -Q ffmpeg >/dev/null 2>&1 && ko no-ffmpeg-installed "ffmpeg got installed" || ok no-ffmpeg-installed
D=/usr/lib/librewolf
grep -q "pref(\"media.ffmpeg.enabled\", false);" $D/browser/defaults/preferences/vendor.js && ok ffmpeg-pref-off || ko ffmpeg-pref-off "vendor.js has no media.ffmpeg.enabled=false"
# mozglue is linked into the program on Linux. With mozjemalloc the binary exports malloc itself; without it, malloc
# comes from libc / the preload. (moz_arena_* is not checked: memory/build/fallback.cpp defines it in both builds.)
syms=$(nm -D --defined-only $D/librewolf 2>&1) || { ko no-mozjemalloc "nm failed: $(echo "$syms" | head -1)"; syms=FAILED; }
if [ "$syms" != FAILED ]; then
  if echo "$syms" | grep -qw malloc; then ko no-mozjemalloc "librewolf exports malloc (mozjemalloc built in)"
  else ok no-mozjemalloc; fi
fi
grep -q "LD_PRELOAD=/usr/lib/libhardened_malloc.so" /usr/bin/librewolf && ok launcher-preload || ko launcher-preload "/usr/bin/librewolf does not set LD_PRELOAD"

echo /usr/lib/libhardened_malloc.so > /etc/ld.so.preload
useradd -m t
cat > /tmp/p.html <<"HTML"
<!doctype html><title>t</title><body><p id=x>archvm</p><script>let a=[];for(let i=0;i<200000;i++)a.push({i,s:"x".repeat(i%64)});document.getElementById("x").textContent="done "+a.length;</script></body>
HTML
chmod 644 /tmp/p.html
su t -c "cd /home/t && MOZ_HEADLESS=1 timeout 120 librewolf --headless --no-remote --profile /home/t/prof --screenshot /home/t/shot.png file:///tmp/p.html >/tmp/lw.log 2>&1" &
bg=$!
# while it runs: every librewolf process must map hardened_malloc
seen=0 bad=""
for i in $(seq 1 60); do
  for p in $(pgrep -u t -f "/usr/lib/librewolf/librewolf" || true); do
    if grep -q libhardened_malloc /proc/$p/maps 2>/dev/null; then seen=$((seen+1)); else [ -d /proc/$p ] && bad="$bad $p:$(tr "\0" " " </proc/$p/cmdline | cut -c1-60)"; fi
  done
  [ $seen -ge 2 ] && break
  sleep 1
done
wait $bg; rc=$?
[ -s /home/t/shot.png ] && ok headless-screenshot || ko headless-screenshot "rc=$rc, no screenshot: $(grep -v "^$" /tmp/lw.log | tail -3 | tr "\n" " " | cut -c1-300)"
[ $seen -ge 1 ] && [ -z "$bad" ] && ok processes-on-hardened-malloc || ko processes-on-hardened-malloc "seen=$seen without:$bad"
if grep -q -i -E "hardened_malloc|fatal allocator|Segmentation|Abort" /tmp/lw.log; then ko clean-log "$(grep -m2 -i -E "hardened_malloc|fatal allocator|Segmentation|Abort" /tmp/lw.log | tr "\n" " ")"; else ok clean-log; fi
echo "result: $pass pass, $fail fail"
[ "$fail" = 0 ]
'
