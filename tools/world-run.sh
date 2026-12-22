#!/bin/bash
# World rebuild scheduler. Run in tmux session "world":  tmux new -d -s world /opt/arch-linux-wt/world/tools/world-run.sh
# usage: world-run.sh [pkgbase ...]    (no args = everything in $W/bases.txt not yet ok/fallback for its version)
# env: HEAVY_MEM/HEAVY_SWAP, LIGHT_MEM/LIGHT_SWAP (RAM and swap size, each with an m/g/t suffix), LIGHT_LANES, NO_HEAVY=1 (skip heavy lane), IMG,
#      SNAP (snapshot dir mounted at /snap, default $W/snap), BASES (default $W/bases.txt),
#      TORPROXY=host:port (hg additionally needs tools/tor-http-bridge.py running; build containers use the host network and send all downloads through this SOCKS5 proxy, stream-isolated per build)
W=${W:-/srv/hardarch/world}
WT=${WT:-$(cd "$(dirname "$0")/.." && pwd)}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
SNAP=${SNAP:-$W/snap}
BASES=${BASES:-$W/bases.txt}
HEAVY_MEM=${HEAVY_MEM:-11g}; HEAVY_SWAP=${HEAVY_SWAP:-16g}
LIGHT_MEM=${LIGHT_MEM:-3g};  LIGHT_SWAP=${LIGHT_SWAP:-6g}
LIGHT_LANES=${LIGHT_LANES:-2}
PATCHES=/opt/arch-linux/world/patches
Q=${Q:-$W/q}   # queue dir; use a separate one (Q=$W/q-extra) for a second, concurrent run of a few packages

# big pkgbases, biggest first
HEAVY="llvm clang gcc glibc lld compiler-rt qemu python-scipy libvirt edk2 gtk4 gtk3 python-numpy gstreamer mesa spirv-llvm-translator icu bcc bpftrace binutils grub openssl perl python podman nss xorg-server librsvg glycin
 rust go ghc nodejs boost qt6-base qt6-webengine qt5-base qt5-webengine webkit2gtk webkit2gtk-4.1 libreoffice-fresh ffmpeg gdb llvm-libs vulkan-radeon vulkan-intel lldb openjdk17 openjdk21 openjdk25 jdk-openjdk systemd linux-api-headers cmake pytorch python-pytorch opencv ruby php dotnet-runtime mariadb postgresql libgit2 qemu-base pipewire libxml2 sqlite wine samba mpv mold gdal"
# deferred to the very end of the heavy queue, only built if a shadow-stack patch exists
DEFER="zstd gnutls b3sum glycin librsvg nss xorg-server mesa gstreamer lapack"

mkdir -p "$Q" "$W"/{status,logs,reasons,out,srcdest,shstk} ; chmod 1777 "$W"/{out,srcdest,logs,status,shstk} 2>/dev/null
[ -f "$W/run.start" ] || date +%s > "$W/run.start"
LOG=$W/run.log
say() { echo "$(date -u +%FT%TZ) $*" | tee -a "$LOG"; }

inlist() { case " $2 " in *" $1 "*) return 0;; esac; return 1; }
HEAVY=$(echo $HEAVY)

# ---- build queues
: > "$Q/heavy.q"; : > "$Q/defer.q"; : > "$Q/light.q"
sel=$(mktemp); if [ $# -gt 0 ]; then for b in "$@"; do grep "^$b " "$BASES"; done; else cat "$BASES"; fi > "$sel"
declare -A VER
while read -r b v a; do VER[$b]=$v; done < "$sel"
todo() { # base ver -> true if still to build
  local st; st=$(cat "$W/status/$1" 2>/dev/null)
  case "$st" in ok*|fallback*) [ "$(echo $st | awk '{print $4}')" = "$2" ] && return 1;; esac
  return 0
}
for h in $HEAVY; do
  [ -n "${VER[$h]:-}" ] || continue; inlist "$h" "$DEFER" && continue
  todo "$h" "${VER[$h]}" && echo "$h ${VER[$h]}" >> "$Q/heavy.q"
done
for d in $DEFER; do [ -n "${VER[$d]:-}" ] && todo "$d" "${VER[$d]}" && echo "$d ${VER[$d]}" >> "$Q/defer.q"; done
while read -r b v a; do
  inlist "$b" "$HEAVY" && continue; inlist "$b" "$DEFER" && continue
  todo "$b" "$v" && echo "$b $v" >> "$Q/light.q"
done < "$sel"
rm -f "$sel"
say "queues: heavy=$(wc -l < $Q/heavy.q) defer=$(wc -l < $Q/defer.q) light=$(wc -l < $Q/light.q) image=$IMG"

pop() { local q=$1 line; exec 9>"$q.lock"; flock 9; line=$(head -n1 "$q"); [ -n "$line" ] && sed -i 1d "$q"; flock -u 9; exec 9>&-; echo "$line"; }
push() { ( flock 9; echo "$2" >> "$1" ) 9>"$1.lock"; }
setst() { echo "$2" > "$W/status/$1.tmp" && mv -f "$W/status/$1.tmp" "$W/status/$1"; }

to_mib() { # 512m / 11g / 1t -> MiB; dies on anything else
  case "$1" in *[mM]) echo "${1%?}";; *[gG]) echo $(( ${1%?} * 1024 ));; *[tT]) echo $(( ${1%?} * 1048576 ));;
    *) echo "world-run: size '$1' needs an m/g/t suffix" >&2; exit 2;; esac
}
for v in "$HEAVY_MEM" "$HEAVY_SWAP" "$LIGHT_MEM" "$LIGHT_SWAP"; do to_mib "$v" >/dev/null; done # fail before any container starts

run_c() { # base mode mem swap  -> exit code of container
  # swap is the swap size wanted; podman's --memory-swap is memory + swap in total, so pass the sum (KI-WORLD-001)
  local b=$1 mode=$2 mem=$3 swap extra=() px
  swap="$(( $(to_mib "$3") + $(to_mib "$4") ))m"
  [ -d "$WT/world/patches" ] && extra+=(-v "$WT/world/patches:/world/patches:ro")
  [ -d /opt/arch-linux/world ] && extra+=(-v /opt/arch-linux/world:/opt/arch-linux/world:ro)
  [ "$mode" = fallback ] && extra+=(-v "$WT/world/makepkg-fallback.conf:/etc/makepkg.conf.d/zz-hardarch.conf:ro")
  if [ -n "${TORPROXY:-}" ]; then # all downloads of the build through Tor, own circuit per build and mode
    px="socks5h://w-$b-$mode-$RANDOM:x@$TORPROXY"
    [ -f "$WT/world/dirmngr-tor.conf" ] && extra+=(-v "$WT/world/dirmngr-tor.conf:/etc/gnupg/dirmngr.conf:ro")   # keyserver lookups through Tor too
    [ -f "$WT/world/hgrc-tor" ] && extra+=(-v "$WT/world/hgrc-tor:/etc/mercurial/hgrc.d/zz-tor.rc:ro")   # hg (nss) needs tools/tor-http-bridge.py on 127.0.0.1:8118
    extra+=(--network host -e "ALL_PROXY=$px" -e "all_proxy=$px" -e "HTTPS_PROXY=$px" -e "https_proxy=$px" -e "HTTP_PROXY=$px" -e "http_proxy=$px" -e "NO_PROXY=localhost,127.0.0.1" -e "no_proxy=localhost,127.0.0.1")
    case "$b" in # releases.bazel.build answers 403 to Tor exits: bazelisk takes the same signed release from GitHub; Bazel (Java) wants an HTTP proxy, not SOCKS: tools/tor-http-bridge.py
      protobuf) extra+=(-e BAZELISK_BASE_URL=https://github.com/bazelbuild/bazel/releases/download -e "https_proxy=http://127.0.0.1:8118" -e "HTTPS_PROXY=http://127.0.0.1:8118");;
      qemu) extra+=(-e "https_proxy=http://127.0.0.1:8118" -e "HTTPS_PROXY=http://127.0.0.1:8118");;   # configure runs pip (mkvenv: qemu.qmp from PyPI); pip has no SOCKS support without PySocks
    esac
  fi
  mkdir -p "$W/out/$b"; chmod 777 "$W/out/$b"
  podman run --rm --name "world-${b//+/p}-$mode" --label "worldrun=$$" --security-opt label=disable --memory "$mem" --memory-swap "$swap" \
    -v "$SNAP:/snap:ro" -v "$W/pkg/$b:/pkgsrc:ro" -v "$W/out/$b:/out" -v "$W/srcdest:/srcdest" -v "$W/shstk:/shstk" \
    -v "$WT/world/build-one.sh:/world/build-one.sh:ro" "${extra[@]}" \
    "$IMG" /world/build-one.sh "$b" "$mode" >> "$W/logs/$b.log" 2>&1 < /dev/null
}
is_oom() { [ "$1" = 137 ] || tail -n 300 "$W/logs/$2.log" | grep -qiE 'Killed|out of memory|cannot allocate memory|virtual memory exhausted|bad_alloc|signal 9|oom'; }

build_pkg() { # base ver lane mem swap
  local b=$1 v=$2 lane=$3 mem=$4 swap=$5 t0 rc rc2 secs n
  if [ ! -f "$W/pkg/$b/PKGBUILD" ]; then setst "$b" "nofetch 0 0 $v"; return; fi
  if inlist "$b" "$DEFER" && [ ! -f "$PATCHES/$b.sh" ] && [ ! -f "$WT/world/patches/$b.sh" ]; then setst "$b" "waiting-patch 0 0 $v"; say "$b waiting-patch"; return; fi
  t0=$(date +%s); setst "$b" "building 0 0 $v $lane $t0"
  : > "$W/logs/$b.log"; rm -f "$W/shstk/$b.unmarked"
  say "[$lane] start $b $v"
  run_c "$b" main "$mem" "$swap"; rc=$?
  if [ $rc -ne 0 ]; then
    if is_oom $rc "$b"; then
      if [ "$lane" = light ]; then say "[$lane] $b OOM -> heavy"; push "$Q/heavy.q" "$b $v"; setst "$b" "requeued-heavy 0 0 $v"; return; fi
      secs=$(( $(date +%s)-t0 )); tail -n 30 "$W/logs/$b.log" > "$W/reasons/$b.txt"; setst "$b" "fail $secs 0 $v oom"; say "[$lane] FAIL $b (oom) ${secs}s"; return
    fi
    tail -n 40 "$W/logs/$b.log" > "$W/reasons/$b.txt"
    echo "=== FALLBACK RETRY (main rc=$rc) $(date -u +%FT%TZ) ===" >> "$W/logs/$b.log"
    run_c "$b" fallback "$mem" "$swap"; rc2=$?
    secs=$(( $(date +%s)-t0 ))
    if [ $rc2 -eq 0 ]; then n=$(wc -l < "$W/shstk/$b.unmarked" 2>/dev/null || echo 0); setst "$b" "fallback $secs $n $v"; say "[$lane] FALLBACK-ok $b ${secs}s unmarked=$n"
    else
      if is_oom $rc2 "$b" && [ "$lane" = light ]; then say "[$lane] $b OOM (fallback) -> heavy"; push "$Q/heavy.q" "$b $v"; setst "$b" "requeued-heavy 0 0 $v"; return; fi
      setst "$b" "fail $secs 0 $v rc=$rc2"; say "[$lane] FAIL $b ${secs}s"; fi
  else
    secs=$(( $(date +%s)-t0 )); n=$(wc -l < "$W/shstk/$b.unmarked" 2>/dev/null || echo 0)
    setst "$b" "ok $secs $n $v"; say "[$lane] ok $b ${secs}s unmarked=$n"
  fi
}

heavy_worker() {
  local line b v
  while :; do
    line=$(pop "$Q/heavy.q"); [ -z "$line" ] && line=$(pop "$Q/defer.q")
    [ -z "$line" ] && { [ -n "$(cat $Q/light.q)" ] && { sleep 20; continue; }; break; }  # wait: light lane may still requeue
    read -r b v <<< "$line"; build_pkg "$b" "$v" heavy "$HEAVY_MEM" "$HEAVY_SWAP"
  done
}
light_worker() {
  local line b v
  while :; do line=$(pop "$Q/light.q"); [ -z "$line" ] && break; read -r b v <<< "$line"; build_pkg "$b" "$v" light "$LIGHT_MEM" "$LIGHT_SWAP"; done
}
trap 'say "stopping, killing world-* containers"; podman ps -q --filter label=worldrun=$$ | xargs -r podman kill >/dev/null; exit 1' INT TERM

pids=()
[ -z "${NO_HEAVY:-}" ] && { heavy_worker & pids+=($!); }
for i in $(seq 1 "$LIGHT_LANES"); do light_worker & pids+=($!); sleep 2; done
wait "${pids[@]}"
# last chance: anything requeued after the heavy worker saw empty queues
if [ -n "$(cat $Q/heavy.q $Q/defer.q 2>/dev/null)" ]; then heavy_worker; fi
say "run finished"
