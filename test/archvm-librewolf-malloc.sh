#!/bin/bash
# archvm LibreWolf package (PLAN.md A12): no ffmpeg, no mozjemalloc, runs on hardened_malloc.
# The package before A12 (mozjemalloc) under a global hardened_malloc preload dies at start:
# "fatal allocator error: invalid uninitialized allocator usage" (SIGSEGV).
# Runs on the build server in the world image and needs root podman. It loads a local page headless in three
# configurations: global /etc/ld.so.preload only (binary started directly), launcher LD_PRELOAD only, and both. Each run
# must exit 0, write a fresh PNG, log the page's own completion line, and show a parent and a tab content process that
# both map hardened_malloc. Read errors count as FAIL, never as PASS (KI-AV-022..024).
#
# usage: test/archvm-librewolf-malloc.sh [librewolf package dir or file]   (default /srv/hardarch/world/out/librewolf)
# exit 0 = all checks pass, 1 = a check failed, 2 = setup error
set -euo pipefail

if [ "${1:-}" = --inside ]; then
set +e +o pipefail
pass=0 fail=0
ok() { echo "PASS $1"; pass=$((pass+1)); }
ko() { echo "FAIL $1: $2"; fail=$((fail+1)); }
D=/usr/lib/librewolf
lw=(/pk/librewolf-*.pkg.tar.zst)
[ ${#lw[@]} = 1 ] && [ -f "${lw[0]}" ] || { echo "setup: expected one librewolf package in /pk" >&2; exit 2; }

# Package metadata: a read error or a wrong package is a FAIL, not "no ffmpeg found".
if info=$(bsdtar -xOf "${lw[0]}" .PKGINFO) && grep -qx "pkgname = librewolf" <<<"$info"; then
  if grep -qx "depend = ffmpeg" <<<"$info"; then ko no-ffmpeg-depend "package depends on ffmpeg"; else ok no-ffmpeg-depend; fi
else ko no-ffmpeg-depend "cannot read .PKGINFO or pkgname is not librewolf"; fi

sed -i "/^Server = http/d" /etc/pacman.conf
pacman -Sy --noconfirm >/dev/null 2>&1
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/pacman.log 2>&1 || { tail -5 /tmp/pacman.log; exit 2; }
pacman -Q librewolf >/dev/null || { echo "setup: librewolf not installed" >&2; exit 2; }
pacman -Q ffmpeg >/dev/null 2>&1 && ko no-ffmpeg-installed "ffmpeg got installed" || ok no-ffmpeg-installed
[ -r $D/browser/defaults/preferences/vendor.js ] || { echo "setup: vendor.js not readable" >&2; exit 2; }
grep -qx 'pref("media.ffmpeg.enabled", false);' $D/browser/defaults/preferences/vendor.js && ok ffmpeg-pref-off \
  || ko ffmpeg-pref-off "vendor.js has no media.ffmpeg.enabled=false"
# mozglue is linked into the program on Linux. With mozjemalloc the binary exports malloc itself; without it, malloc
# comes from libc / the preload. (moz_arena_* is not checked: memory/build/fallback.cpp defines it in both builds.)
if syms=$(nm -D --defined-only $D/librewolf 2>&1) && [ -n "$syms" ]; then
  if grep -qw malloc <<<"$syms"; then ko no-mozjemalloc "librewolf exports malloc (mozjemalloc built in)"; else ok no-mozjemalloc; fi
else ko no-mozjemalloc "nm failed: $(head -1 <<<"$syms")"; fi
[ -r /usr/bin/librewolf ] || { echo "setup: /usr/bin/librewolf not readable" >&2; exit 2; }
grep -q "^export LD_PRELOAD=/usr/lib/libhardened_malloc.so" /usr/bin/librewolf && ok launcher-preload \
  || ko launcher-preload "/usr/bin/librewolf does not set LD_PRELOAD"

useradd -m t
cat > /tmp/p.html <<"HTML"
<!doctype html><title>t</title><body><p id=x>archvm</p><script>let a=[];for(let i=0;i<200000;i++)a.push({i,s:"x".repeat(i%64)});document.getElementById("x").textContent="done "+a.length;console.log("archvm-page "+document.getElementById("x").textContent);</script></body>
HTML
chmod 644 /tmp/p.html

# run_case NAME GLOBAL(0/1) PROGRAM
run_case() {
  local n=$1 glob=$2 prog=$3 home=/home/t/$1 log=/tmp/lw-$1.log
  if [ "$glob" = 1 ]; then echo /usr/lib/libhardened_malloc.so > /etc/ld.so.preload; else rm -f /etc/ld.so.preload; fi
  su t -c "mkdir -p $home/prof && echo 'user_pref(\"devtools.console.stdout.content\", true);' > $home/prof/user.js"
  rm -f $home/shot.png "$log"
  su t -c "cd $home && MOZ_HEADLESS=1 timeout 120 $prog --headless --no-remote --profile $home/prof --screenshot $home/shot.png file:///tmp/p.html >$log 2>&1" &
  local bg=$! p cmd role mapped maps
  local -A roles=()
  local bad="" parent=0 tab=0
  # Sample while the browser runs (a screenshot run takes about a second). A PID counts once; its role comes from its cmdline.
  while kill -0 $bg 2>/dev/null; do
    for p in $(pgrep -u t -f "^$D/librewolf"); do
      [ -n "${roles[$p]:-}" ] && continue
      cmd=$( { tr "\0" " " </proc/$p/cmdline; } 2>/dev/null) || continue
      [ -n "$cmd" ] || continue
      # ld.so maps LD_PRELOAD and ld.so.preload objects before DT_NEEDED ones: once libc is mapped the answer is final.
      # A process whose maps cannot be read, or that has no libc yet (just exec'd), is sampled again on the next round.
      maps=$(cat /proc/$p/maps 2>/dev/null) || continue
      grep -q "/libc\.so\.6$" <<<"$maps" || continue
      grep -q "/libhardened_malloc\.so$" <<<"$maps" && mapped=1 || mapped=0
      case " $cmd" in *" -contentproc "*) role=$(awk '{print $NF}' <<<"$cmd");; *" -forkserver"*) role=forkserver;; *) role=parent;; esac
      roles[$p]="$role:$mapped"
      [ $mapped = 1 ] || bad="$bad $p($role)"
      [ $mapped = 1 ] && [ $role = parent ] && parent=1
      [ $mapped = 1 ] && [ $role = tab ] && tab=1
    done
    sleep 0.05
  done
  local rc=0; wait $bg || rc=$?
  echo "  [$n] rc=$rc processes:$(for p in "${!roles[@]}"; do printf " %s=%s" "$p" "${roles[$p]}"; done)"
  [ -r "$log" ] || { ko $n-log "log $log missing"; return; }
  if [ $rc = 0 ] && [ "$(head -c 8 $home/shot.png 2>/dev/null | od -An -tx1 | tr -d " \n")" = 89504e470d0a1a0a ]; then ok $n-screenshot
  else ko $n-screenshot "rc=$rc or no PNG: $(grep -v "^$" "$log" | tail -3 | tr "\n" " " | cut -c1-300)"; fi
  grep -q "archvm-page done 200000" "$log" && ok $n-page-done || ko $n-page-done "page script did not log its completion"
  [ $parent = 1 ] && [ $tab = 1 ] && [ -z "$bad" ] && ok $n-processes-on-hardened-malloc \
    || ko $n-processes-on-hardened-malloc "parent=$parent tab=$tab without:${bad:- none}"
  local m; m=$(grep -i -E "hardened_malloc|fatal allocator|Segmentation|Abort" "$log"); case $? in
    0) ko $n-clean-log "$(head -2 <<<"$m" | tr "\n" " ")";; 1) ok $n-clean-log;; *) ko $n-clean-log "grep error";; esac
}
run_case global 1 $D/librewolf
run_case launcher 0 /usr/bin/librewolf
run_case both 1 /usr/bin/librewolf
echo "result: $pass pass, $fail fail"
[ "$fail" = 0 ]
exit
fi

LW=${1:-/srv/hardarch/world/out/librewolf}
W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
HM=${HM:-/srv/hardarch/own/out/hardened-malloc}
# exactly one non-debug package per directory, or an explicit file
pk() {
  if [ -f "$1" ]; then echo "$1"; return; fi
  local m; m=$(ls "$1"/"$2"-[0-9]*.pkg.tar.zst 2>/dev/null | grep -v -- -debug- || true)
  [ -n "$m" ] && [ "$(wc -l <<<"$m")" = 1 ] || { echo "need exactly one $2 package in $1, found: ${m:-none}" >&2; exit 2; }
  echo "$m"
}
PKGS=("$(pk "$HM" hardened-malloc)" "$(pk "$LW" librewolf)")
for p in "${PKGS[@]}"; do [ -f "$p" ] || exit 2; done
sha256sum "${PKGS[@]}"
echo "host vm.max_map_count: $(cat /proc/sys/vm/max_map_count)"

podman run --rm --privileged --user 0 --network none -v "$W/snap:/snap:ro" -v "$(readlink -f "$0"):/t.sh:ro" \
  $(for p in "${PKGS[@]}"; do printf -- '-v %s:/pk/%s:ro ' "$p" "${p##*/}"; done) "$IMG" bash /t.sh --inside
