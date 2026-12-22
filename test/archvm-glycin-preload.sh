#!/bin/bash
# Does glycin (the image-loader sandbox behind gdk-pixbuf, so behind every GTK image and icon load) still work when
# hardened_malloc is preloaded system-wide through /etc/ld.so.preload (archvm PLAN A13)? Runs on the build server in the
# world image, needs root podman.
#
# glycin 2.2.6 as packaged sets RLIMIT_AS on the bwrap child before exec; hardened_malloc reserves about 12 TiB of address
# space at init, so a preloaded bwrap aborts and the load fails ("Loader process exited early"). world/patches/glycin.sh
# switches the limit to RLIMIT_DATA and binds /etc/ld.so.preload into the sandbox, so the decoders run on hardened_malloc.
#
# The image is loaded through GdkPixbuf from Python (a normal GTK client). glycin-thumbnailer and gdk-pixbuf-csource are
# useless here: both run the loaders without bwrap on purpose.
#
# usage: test/archvm-glycin-preload.sh [world out dir]     (default /srv/hardarch/world/out)
# exit 0 = all checks pass
set -euo pipefail
OUT=${1:-/srv/hardarch/world/out}
W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
HM=${HM:-/srv/hardarch/own/out/hardened-malloc}

# exactly one non-debug package per directory (KI-AV-024: the first of two versions used to win silently)
pk() {
  local m; m=$(ls "$1"/"$2"-[0-9]*.pkg.tar.zst 2>/dev/null | grep -v -- -debug- || true)
  [ -n "$m" ] && [ "$(wc -l <<<"$m")" = 1 ] || { echo "need exactly one $2 package in $1, found: ${m:-none}" >&2; exit 2; }
  echo "$m"
}
PKGS=("$(pk "$HM" hardened-malloc)" "$(pk "$OUT/glycin" glycin)" "$(pk "$OUT/bubblewrap" bubblewrap)" "$(pk "$OUT/gdk-pixbuf2" gdk-pixbuf2)")
for p in "${PKGS[@]}"; do [ -f "$p" ] || { echo "missing package: $p" >&2; exit 2; }; done
sha256sum "${PKGS[@]}"

# --privileged: bwrap needs user namespaces inside the container; the test is about malloc, not about the container.
podman run --rm --privileged --user 0 --network none -v "$W/snap:/snap:ro" \
  $(for p in "${PKGS[@]}"; do printf -- '-v %s:/pk/%s:ro ' "$p" "${p##*/}"; done) "$IMG" bash -c '
set -u
sed -i "/^Server = http/d" /etc/pacman.conf
pacman -Sy --noconfirm >/dev/null 2>&1
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/pacman.log 2>&1 || { tail -5 /tmp/pacman.log; exit 2; }
pacman -S --noconfirm --needed python-gobject strace >/tmp/pacman2.log 2>&1 || { tail -5 /tmp/pacman2.log; exit 2; }
pass=0 fail=0
ok() { echo "PASS $1"; pass=$((pass+1)); }
ko() { echo "FAIL $1: $2"; fail=$((fail+1)); }
echo iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg== | base64 -d > /tmp/in.png
cat > /tmp/load.py <<"PY"
import gi
gi.require_version("GdkPixbuf", "2.0")
from gi.repository import GdkPixbuf
p = GdkPixbuf.Pixbuf.new_from_file("/tmp/in.png")
assert p.get_width() == 1 and p.get_height() == 1
print("loaded")
PY
useradd -m t
# load as user t under strace; $1 = tag. Passes only if bwrap was really used and the load printed "loaded".
load() {
  su t -c "strace -f -v -s 100 -o /tmp/st.$1 -e trace=execve,prlimit64 -e signal=none python3 /tmp/load.py" >/tmp/load.$1 2>&1
  grep -q "^loaded" /tmp/load.$1 || { echo "load failed: $(grep -m1 -i error /tmp/load.$1 | cut -c1-200)"; return 1; }
  grep -q "execve(\"/usr/[s]*bin/bwrap\".*= 0" /tmp/st.$1 || { echo "bwrap was not used (no sandbox)"; return 1; }
  ! grep -q "killed by SIG" /tmp/st.$1 || { echo "a process was killed: $(grep -m1 "killed by" /tmp/st.$1)"; return 1; }
}

rm -f /etc/ld.so.preload
if r=$(load none); then ok sandboxed-load-no-preload; else ko sandboxed-load-no-preload "$r"; fi

echo /usr/lib/libhardened_malloc.so > /etc/ld.so.preload
grep -q hardened_malloc /proc/self/maps && ok preload-active || ko preload-active "libhardened_malloc not mapped in a new process"
if r=$(load full); then ok sandboxed-load-with-preload; else ko sandboxed-load-with-preload "$r"; fi
if grep -q "RLIMIT_AS, {" /tmp/st.full; then ko limit-kind "glycin sets RLIMIT_AS"
elif grep -q "RLIMIT_DATA, {" /tmp/st.full; then ok limit-kind
else ko limit-kind "no memory limit set at all"; fi
# the bwrap command line glycin really ran (strace -v prints the whole argv)
if grep "execve(\"/usr/[s]*bin/bwrap\"" /tmp/st.full | grep -q "\"--ro-bind-try\", \"/etc/ld.so.preload\", \"/etc/ld.so.preload\""
then ok sandbox-binds-preload; else ko sandbox-binds-preload "bwrap command line has no /etc/ld.so.preload bind"; fi

# the decoders inside the sandbox run on hardened_malloc: same bind, a loader stand-in reads its own maps
if su t -c "bwrap --unshare-all --ro-bind /usr /usr --symlink usr/lib /lib64 --ro-bind /etc/ld.so.cache /etc/ld.so.cache --ro-bind-try /etc/ld.so.preload /etc/ld.so.preload --proc /proc --dev /dev cat /proc/self/maps" 2>&1 | grep -q hardened_malloc
then ok preload-inside-bwrap; else ko preload-inside-bwrap "hardened_malloc not mapped inside bwrap"; fi
echo "result: $pass pass, $fail fail"
[ "$fail" = 0 ]
'
