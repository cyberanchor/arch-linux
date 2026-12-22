#!/bin/bash
# archvm LibreWolf onion test: the package (hardened_malloc, no ffmpeg) visits every site of test/onion-sites.tsv
# (known onion services from real-world-onion-sites, http:// and https://) through a private Tor, Tor-only by nft,
# with the same checks as archvm-librewolf-surf.sh: leak counters, hardened_malloc in every process, no crash.
# A site that fails is diagnosed with curl through the same Tor; Tor's SOCKS5 extended error names the cause
# (descriptor not found, introduction or rendezvous failed, address invalid). Output: $OUTBASE/<UTC timestamp>.
#
# usage: test/archvm-librewolf-onion.sh [--only name,name]
# exit as archvm-librewolf-surf.sh: 0 pass, 1 crash / allocator / leak / unmapped, 2 setup. Offline onions are reported, not fatal.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")")
SITES_FILE=${SITES_FILE:-$HERE/onion-sites.tsv} OUTBASE=${OUTBASE:-/srv/hardarch/tmp-av/onion} exec bash "$HERE/archvm-librewolf-surf.sh" "$@"
