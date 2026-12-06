#!/bin/bash
# usage: world-prefetch.sh <pkgbase>...  (3 in parallel). Logs: $W/tmp/prefetch/<pkgbase>.log, results: $W/tmp/prefetch/RESULTS
W=/srv/hardarch/world; WT=${WT:-/opt/arch-linux-wt/world}; IMG=localhost/hardarch-world:20261128-133935
L=$W/tmp/prefetch; mkdir -p $L; chmod 1777 $L
one() { b=$1
  [ -f "$W/pkg/$b/PKGBUILD" ] || { echo "$b nopkgbuild" >> $L/RESULTS; return; }
  timeout 1500 podman run --rm --name "prefetch-${b//+/p}" --security-opt label=disable --memory 2g --memory-swap 2g \
    -v "$W/pkg/$b:/pkgsrc:ro" -v "$W/srcdest:/srcdest" -v "$WT/world/prefetch-one.sh:/world/prefetch-one.sh:ro" \
    -v "$WT/world/patches:/world/patches:ro" -v /opt/arch-linux/world:/opt/arch-linux/world:ro \
    $IMG /world/prefetch-one.sh "$b" > $L/$b.log 2>&1 < /dev/null
  rc=$?; echo "$b rc=$rc $(date -u +%T)" >> $L/RESULTS
}
export -f one; export W WT IMG L
for b in "$@"; do echo $b; sleep 4; done | xargs -P3 -I{} bash -c 'one {}'
echo "== DONE" >> $L/RESULTS
