#!/bin/bash
# archvm LibreWolf real-browsing test: the package (hardened_malloc preloaded, no ffmpeg, no mozjemalloc) surfs real
# sites through Tor only, the way archvm does. Needs root podman on the build server and a network for the container.
# Inside the container: nft (output drop, only user tr = tor may leave, counted drop for the browser user t = leak
# counter), a private tor under hardened_malloc, a headless LibreWolf profile with SOCKS to that tor, and
# test/archvm-surf.py driving it over Marionette. Output (report.json, PNGs, logs): $OUTBASE/<UTC timestamp>.
#
# Tor listens on 127.0.0.1:9150, the browser's port on archvm (overlay torrc; locked by world/patches/librewolf-archvm.cfg).
# HOSTILE_JS=1 (env): user.js also tries to switch the proxy off, turn local DNS and DoH (Quad9) on and free WebRTC; the
#   locked prefs must win (archvm-librewolf-dns.sh). DNS_CHECK=1: read every lockPref of librewolf-archvm.cfg from the
#   running browser (chrome context: --remote-allow-system-access and MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1) and fail on any difference or unlocked pref.
# LOCK_OVERLAY=dir (env, pre-build check only): copy dir/librewolf.cfg and dir/distribution/policies.json over the
#   installed package, to try the lock on a package built without it.
# SITES_FILE=path (env): visit the sites of that TSV instead of the built-in list (test/archvm-librewolf-onion.sh).
# CONTROL=1 (env): comparison run without hardened_malloc (no ld.so.preload, binary started directly); exit status ignores unmapped.
# usage: test/archvm-librewolf-surf.sh [--only site,site] [--skip-video]     (sites: see SITES in archvm-surf.py)
# exit 0 = pass, 1 = crash / allocator error / leak / unmapped process / check.torproject failed, 2 = setup error
# Ordinary site failures (bot wall, captcha, timeout) are reported in report.json, not fatal.
set -euo pipefail
HERE=$(dirname "$(readlink -f "$0")")

if [ "${1:-}" = --inside ]; then
shift
set +e +o pipefail +u
BROWSER_HUNG=
O=/out
useradd -m t; useradd -m tr
sed -i "/^Server = http/d" /etc/pacman.conf
pacman -Sy --noconfirm >/dev/null 2>&1
pacman -U --noconfirm /pk/*.pkg.tar.zst >$O/pacman.log 2>&1 || { tail -5 $O/pacman.log; exit 2; }
for p in librewolf hardened-malloc tor; do pacman -Q $p >/dev/null || { echo "setup: $p not installed" >&2; exit 2; }; done
pacman -Q ffmpeg >/dev/null 2>&1 && echo "NOTE: ffmpeg is installed"
pacman -Q librewolf tor hardened-malloc | tee $O/versions.txt
if [ -d /lockoverlay ]; then
  cp /lockoverlay/librewolf.cfg /usr/lib/librewolf/librewolf.cfg && cp /lockoverlay/distribution/policies.json /usr/lib/librewolf/distribution/policies.json \
    || { echo "setup: LOCK_OVERLAY copy failed" >&2; exit 2; }
  echo "LOCK_OVERLAY: librewolf.cfg and policies.json replaced (pre-build check, not the package as built)"
fi

# 2. nft before anything networked starts. tr (tor) may leave; t (browser) is counted and dropped; the rest is dropped and counted.
nft -f - <<'NFT' || { echo "setup: nft failed" >&2; exit 2; }
table inet surf {
  chain out {
    type filter hook output priority 0; policy drop;
    oif "lo" accept
    meta skuid "tr" accept
    meta skuid "t" counter drop comment "leak-t"
    meta l4proto ipv6-icmp counter drop comment "kernel-icmp6"
    tcp flags & syn == 0 counter log prefix "surf-orphan " drop comment "orphan-tcp-nosyn"
    counter log prefix "surf-final " drop comment "leak-final"
  }
}
NFT
nft list ruleset > $O/nft-before.txt

# 3. tor on hardened_malloc as on archvm
[ -n "$CONTROL" ] || echo /usr/lib/libhardened_malloc.so > /etc/ld.so.preload
SYSACC=; [ -n "$DNS_CHECK" ] && SYSACC="--remote-allow-system-access"   # LibreWolf also wants MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 (below)
LWBIN=librewolf; [ -n "$CONTROL" ] && LWBIN=/usr/lib/librewolf/librewolf   # CONTROL=1: no allocator preload anywhere (comparison run)
cat > /home/tr/torrc <<'TORRC'
SocksPort 127.0.0.1:9150 ExtendedErrors
DataDirectory /home/tr/data
Log notice file /home/tr/tor.log
TORRC
chown tr:tr /home/tr/torrc
su tr -c 'mkdir -m 700 -p /home/tr/data; exec tor -f /home/tr/torrc >/home/tr/tor.stdout 2>&1' &
TORPID=$!
for i in $(seq 1 300); do grep -q "Bootstrapped 100%" /home/tr/tor.log 2>/dev/null && break; sleep 1; done
cp /home/tr/tor.log /home/tr/tor.stdout $O/ 2>/dev/null
grep -q "Bootstrapped 100%" /home/tr/tor.log 2>/dev/null || { echo "setup: tor did not bootstrap in 300 s" >&2; tail -5 /home/tr/tor.log >&2; exit 2; }
echo "tor bootstrapped after ~${i}s"

# 5. profile
P=/home/t/prof
mkdir -p $P
cat > $P/user.js <<'UJS'
user_pref("network.proxy.type", 1);
user_pref("network.proxy.socks", "127.0.0.1");
user_pref("network.proxy.socks_port", 9150);
user_pref("network.proxy.socks_version", 5);
user_pref("network.proxy.socks_remote_dns", true);
user_pref("network.dns.disabled", true);
user_pref("network.trr.mode", 5);
user_pref("devtools.console.stdout.content", true);
user_pref("media.autoplay.default", 0);
user_pref("media.autoplay.blocking_policy", 0);
UJS
[ -r /home/t/user.extra.js ] && cat /home/t/user.extra.js >> $P/user.js
if [ -n "$HOSTILE_JS" ]; then cat >> $P/user.js <<'HOSTILE'
// hostile: everything archvm locks (KI-AV-027); none of this may take effect
user_pref("network.proxy.type", 0);
user_pref("network.proxy.socks_remote_dns", false);
user_pref("network.dns.disabled", false);
user_pref("network.trr.mode", 3);
user_pref("network.trr.uri", "https://dns.quad9.net/dns-query");
user_pref("network.trr.custom_uri", "https://dns.quad9.net/dns-query");
user_pref("network.dns.disablePrefetch", false);
user_pref("network.predictor.enabled", true);
user_pref("media.peerconnection.ice.proxy_only", false);
HOSTILE
echo "user.js: hostile prefs appended"; fi
chown -R t:t /home/t

# 6. browser
su t -c "cd /home/t && MOZ_HEADLESS=1 ${DNS_CHECK:+MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1} exec $LWBIN --headless --marionette $SYSACC --no-remote --profile $P about:blank >/home/t/lw.log 2>&1" &
BG=$!

# 7. driver (runs as root in the same container; talks to 127.0.0.1:2828 only)
SITES_ARG=; [ -r /sites.tsv ] && SITES_ARG="--sites /sites.tsv"
[ -n "$DNS_CHECK" ] && SITES_ARG="$SITES_ARG --dns-check /lock.cfg"
python3 -I /surf.py --out $O $SITES_ARG "$@" 2>&1 | tee $O/driver.log
sleep 2
for i in $(seq 1 30); do kill -0 $BG 2>/dev/null || break; sleep 1; done
if kill -0 $BG 2>/dev/null; then echo "browser still running 30 s after Marionette:Quit, killing"; pkill -u t; BROWSER_HUNG=1; fi
wait $BG; LWRC=$?
echo "browser exit code: $LWRC"
cp /home/t/lw.log $O/librewolf.log

# after the run
nft list ruleset > $O/nft-after.txt
dmesg 2>/dev/null | grep -E "surf-(final|orphan)" > $O/nft-dropped-packets.txt   # what the final/orphan rules dropped, if the kernel log is readable here
cp /home/tr/tor.log $O/tor.log
grep -E "\[(warn|err)\]" $O/tor.log > $O/tor-warnings.txt
find $P -name '*.dmp' -o -name '*.extra' -o -path '*crashes*' -type f 2>/dev/null > $O/minidumps.txt
grep -i -E "fatal allocator|Segmentation|Abort|crash|hardened_malloc" $O/librewolf.log > $O/log-grep.txt
leak_t=$(sed -n 's/.*counter packets \([0-9]*\) .*comment "leak-t".*/\1/p' $O/nft-after.txt)
leak_f=$(sed -n 's/.*counter packets \([0-9]*\) .*comment "leak-final".*/\1/p' $O/nft-after.txt)
orph=$(sed -n 's/.*counter packets \([0-9]*\) .*comment "orphan-tcp-nosyn".*/\1/p' $O/nft-after.txt)
echo "orphan non-SYN TCP (FIN/ACK/RST of already closed sockets, no uid, cannot open a connection): ${orph:-?}"
echo "leak counters: t=${leak_t:-?} final=${leak_f:-?} (kernel icmp6 RS/ND, not counted as leak: $(sed -n 's/.*counter packets \([0-9]*\) .*comment "kernel-icmp6".*/\1/p' $O/nft-after.txt))"
echo "minidumps: $(wc -l < $O/minidumps.txt); log-grep lines: $(wc -l < $O/log-grep.txt); tor warn/err lines: $(wc -l < $O/tor-warnings.txt)"
fail=0
[ -r $O/report.json ] || { echo "FAIL no report.json"; exit 1; }
[ "${leak_t:-1}" = 0 ] || { echo "FAIL leak counter t=${leak_t:-unreadable}"; fail=1; }
[ "${leak_f:-1}" = 0 ] || { echo "FAIL final drop counter=${leak_f:-unreadable}"; fail=1; }
[ -s $O/minidumps.txt ] && { echo "FAIL minidumps found"; fail=1; }
grep -q -i -E "fatal allocator|Segmentation|\bAbort" $O/log-grep.txt && { echo "FAIL allocator error / segfault / abort in the browser log"; fail=1; }
[ "$LWRC" = 0 ] || { echo "FAIL browser exit code $LWRC"; fail=1; }
[ -z "$BROWSER_HUNG" ] || { echo "FAIL browser did not exit after Quit"; fail=1; }
python3 -I - $O/report.json <<'PY' || fail=1
import json, sys
r = json.load(open(sys.argv[1])); bad = 0
import os
if r.get("unmapped") and not os.environ.get("CONTROL"): print("FAIL processes without hardened_malloc:", r["unmapped"]); bad = 1
if r.get("check_tor_ok") is False: print("FAIL check.torproject.org did not say Congratulations"); bad = 1
for s in r["sites"]:
    if s["class"] == "crash": print("FAIL crash on", s["name"]); bad = 1
if os.environ.get("DNS_CHECK") and not (r.get("dns_check") or {}).get("ok"): print("FAIL dns-check: locked prefs differ"); bad = 1
sys.exit(bad)
PY
[ $fail = 0 ] && echo "RESULT: PASS" || echo "RESULT: FAIL"
exit $fail
fi

# ---- host part
W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
HM=${HM:-/srv/hardarch/own/out/hardened-malloc}
LW=${LW:-$W/out/librewolf}
TOR=${TOR:-$W/out/tor}
OUTBASE=${OUTBASE:-/srv/hardarch/tmp-av/surf}
LOCK_MOUNT=(-v "$HERE/../world/patches/librewolf-archvm.cfg:/lock.cfg:ro")
[ -n "${LOCK_OVERLAY:-}" ] && LOCK_MOUNT+=(-v "$(readlink -f "$LOCK_OVERLAY"):/lockoverlay:ro")
SITES_MOUNT=(); [ -n "${SITES_FILE:-}" ] && { [ -r "$SITES_FILE" ] || { echo "SITES_FILE $SITES_FILE not readable" >&2; exit 2; }; SITES_MOUNT=(-v "$(readlink -f "$SITES_FILE"):/sites.tsv:ro"); }
pk() {
  local m; m=$(ls "$1"/"$2"-[0-9]*.pkg.tar.zst 2>/dev/null | grep -v -- -debug- || true)
  [ -n "$m" ] && [ "$(wc -l <<<"$m")" = 1 ] || { echo "need exactly one $2 package in $1, found: ${m:-none}" >&2; exit 2; }
  echo "$m"
}
PKGS=("$(pk "$HM" hardened-malloc)" "$(pk "$LW" librewolf)" "$(pk "$TOR" tor)")
sha256sum "${PKGS[@]}"
OUT=$OUTBASE/$(date -u +%Y%m%dT%H%M%SZ)
mkdir -p "$OUT"
echo "output: $OUT"
set +e
podman run --rm --privileged --user 0 -v "$W/snap:/snap:ro" -v "$OUT:/out" \
  -e CONTROL="${CONTROL:-}" -e HOSTILE_JS="${HOSTILE_JS:-}" -e DNS_CHECK="${DNS_CHECK:-}" "${LOCK_MOUNT[@]}" -v "$HERE/archvm-librewolf-surf.sh:/t.sh:ro" -v "$HERE/archvm-surf.py:/surf.py:ro" "${SITES_MOUNT[@]}" \
  $(for p in "${PKGS[@]}"; do printf -- '-v %s:/pk/%s:ro ' "$p" "${p##*/}"; done) "$IMG" bash /t.sh --inside "$@" 2>&1 | tee "$OUT/run.log"
exit "${PIPESTATUS[0]}"
