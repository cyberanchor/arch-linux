#!/bin/bash
# Pre-download packages (and their dependencies, transitively) of a name list into the frozen snapshot.
# usage: world-snap-download.sh <names-file>   (one package/dep name per line; may include provides like libfoo.so)
# Single pacman process in a throwaway container, using the snapshot dbs in $W/snap (no -Sy).
# Packages land in $SNAP/pool and are hardlinked into $SNAP/{core,extra}/os/x86_64 (acts as local mirror).
# env: SNAP (snapshot dir, default $W/snap), TORPROXY=host:port (pacman downloads through this SOCKS5 proxy, host network)
W=${W:-/srv/hardarch/world}
WT=${WT:-$(cd "$(dirname "$0")/.." && pwd)}
SNAP=${SNAP:-$W/snap}
LIST=$(readlink -f "$1")
PX=(); [ -n "${TORPROXY:-}" ] && { px="socks5h://d-$$:x@$TORPROXY"; PX=(--network host -e "ALL_PROXY=$px" -e "all_proxy=$px" -e "HTTPS_PROXY=$px" -e "https_proxy=$px"); }
mkdir -p "$SNAP/pool" "$SNAP/core/os/x86_64" "$SNAP/extra/os/x86_64"
podman run --rm --security-opt label=disable "${PX[@]}" \
  -v "$SNAP:/snap" -v "$WT/world/pacman-download.conf:/etc/pacman.conf:ro" -v "$LIST:/names.txt:ro" \
  docker.io/library/archlinux:latest bash -c '
    mkdir -p /var/lib/pacman/sync
    cp /snap/core/os/x86_64/core.db /snap/extra/os/x86_64/extra.db /var/lib/pacman/sync/
    sort -u /names.txt | grep -v "^$" > /targets
    for i in $(seq 1 30); do
      if out=$(pacman -Swu --noconfirm --cachedir /snap/pool $(cat /targets) 2>&1); then echo "$out" | tail -3; break; fi
      bad=$(echo "$out" | sed -n "s/^error: target not found: //p")
      if [ -n "$bad" ]; then echo "dropping unresolvable: $(echo $bad)"; for b in $bad; do grep -vxF -- "$b" /targets > /t2; mv /t2 /targets; done
      else echo "$out" | tail -15; exit 1; fi
    done
    cd /snap/pool && ls | wc -l'
rc=$?
cd "$SNAP/pool" && for r in core extra; do ln -f ./* "$SNAP/$r/os/x86_64/" 2>/dev/null; done
echo "pool: $(ls "$SNAP/pool" | wc -l) files, $(du -sh "$SNAP/pool" | cut -f1)"
exit $rc
