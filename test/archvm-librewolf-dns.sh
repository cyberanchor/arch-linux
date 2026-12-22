#!/bin/bash
# archvm LibreWolf DNS lock test (KI-AV-027): a hostile user.js tries to switch the proxy off and turn local DNS and DNS
# over HTTPS (Quad9) on. The locked prefs of world/patches/librewolf-archvm.cfg must win:
# - every lockPref is read back from the running browser (chrome context) with its value and locked state,
#   and the DNSOverHTTPS and Proxy policies are active and locked;
# - real sites (check.torproject, Wikipedia, DuckDuckGo onion, Tor Project onion over http) load through Tor;
# - the nft leak counter of the browser user stays 0 (with the hostile prefs in effect the browser would resolve and
#   connect directly, and nft would count it).
# A package built without the lock fails here (negative control). LOCK_OVERLAY=dir tries the lock on such a package.
#
# usage: test/archvm-librewolf-dns.sh [--only name,name]
# exit: 0 pass, 1 a locked pref differs / leak / crash / unmapped / check.torproject failed, 2 setup error
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")")
ONLY=check-tor,wikipedia-article,ddg-onion,torproject-onion-http
[ "${1:-}" = --only ] && { ONLY=$2; shift 2; }
DNS_CHECK=1 HOSTILE_JS=1 OUTBASE=${OUTBASE:-/srv/hardarch/tmp-av/dns} exec bash "$HERE/archvm-librewolf-surf.sh" --only "$ONLY" --skip-video "$@"
