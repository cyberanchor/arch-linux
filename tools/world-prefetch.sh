#!/bin/bash
# usage: world-prefetch.sh <pkgbase>...  (3 in parallel). Logs: $W/tmp/prefetch/<pkgbase>.log, results: $W/tmp/prefetch/RESULTS
W=${W:-/srv/hardarch/world}; WT=${WT:-/opt/arch-linux-wt/world}; IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
# env: TORPROXY=host:port (downloads of the container go through this SOCKS5 proxy, host network)
L=${L:-$W/tmp/prefetch}; mkdir -p $L; chmod 1777 $L
one() { b=$1; local PX=() px
  [ -n "${TORPROXY:-}" ] && { px="socks5h://p-$b-$RANDOM:x@$TORPROXY"; PX=(--network host -e "ALL_PROXY=$px" -e "all_proxy=$px" -e "HTTPS_PROXY=$px" -e "https_proxy=$px" -e "HTTP_PROXY=$px" -e "http_proxy=$px" -e "NO_PROXY=localhost,127.0.0.1"); }
  [ -f "$W/pkg/$b/PKGBUILD" ] || { echo "$b nopkgbuild" >> $L/RESULTS; return; }
  timeout 1500 podman run --rm --name "prefetch-${b//+/p}" --security-opt label=disable "${PX[@]}" ${TORPROXY:+-v "$WT/world/dirmngr-tor.conf:/etc/gnupg/dirmngr.conf:ro"} --memory 2g --memory-swap 2g \
    -v "$W/pkg/$b:/pkgsrc:ro" -v "$W/srcdest:/srcdest" -v "$WT/world/prefetch-one.sh:/world/prefetch-one.sh:ro" \
    -v "$WT/world/patches:/world/patches:ro" -v /opt/arch-linux/world:/opt/arch-linux/world:ro \
    $IMG /world/prefetch-one.sh "$b" > $L/$b.log 2>&1 < /dev/null
  rc=$?; echo "$b rc=$rc $(date -u +%T)" >> $L/RESULTS
}
export -f one; export W WT IMG L TORPROXY
for b in "$@"; do echo $b; sleep 4; done | xargs -P3 -I{} bash -c 'one {}'
echo "== DONE" >> $L/RESULTS
