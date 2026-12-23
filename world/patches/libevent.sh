#!/bin/bash
# archvm KI-AV-046 / libevent#1983: apply the evdns request_parse() NULL-deref guard
# (backport of libevent master d076d2df8, closes libevent#1231) to the Arch libevent
# build. A UDP datagram shorter than the 12-byte DNS header crashes the evdns server
# (and so tor's DNSPort) in every released libevent (2.1.12/2.1.13). The fix is in
# master but no release carries it, so we patch our own build until a fixed release.
# The sibling patch is world/patches/libevent-evdns-shortpkt.patch.
set -euo pipefail
f=PKGBUILD
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
pf="$here/libevent-evdns-shortpkt.patch"

grep -q 'KI-AV-046' "$f" && exit 0          # idempotent
test -f "$pf" || { echo "libevent.sh: $pf missing" >&2; exit 1; }
cp "$pf" ./libevent-evdns-shortpkt.patch

# The command that applies the patch after the source is extracted. The source dir
# is libevent-<pkgver>-stable; glob it so the exact pkgver does not matter.
apply='  # archvm KI-AV-046: evdns request_parse NULL-deref guard (libevent#1983)
  ( shopt -s nullglob; d=( "$srcdir"/libevent-*-stable ); test "${#d[@]}" -eq 1 || { echo "KI-AV-046: expected one libevent source dir, got ${d[*]}" >&2; exit 1; }
    patch -Np1 -d "${d[0]}" < "$startdir/libevent-evdns-shortpkt.patch"
    grep -q "if (server_req) {" "${d[0]}/evdns.c" )'

if grep -qE '^prepare\(\)' "$f"; then
  # insert right after the opening brace of prepare()
  awk -v ins="$apply" '
    !done && $0 ~ /^prepare\(\)[[:space:]]*\{/ { print; print ins; done=1; next } { print }
  ' "$f" > "$f.new" && mv "$f.new" "$f"
else
  printf '\nprepare() {\n%s\n}\n' "$apply" >> "$f"
fi

grep -q 'KI-AV-046' "$f" || { echo "libevent.sh: injection failed" >&2; exit 1; }
echo "libevent.sh: evdns short-packet guard wired into PKGBUILD prepare()"
