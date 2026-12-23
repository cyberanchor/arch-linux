#!/bin/bash
# KI-AV-046 regression proof, tor-free. usage: libevent-evdns-run.sh LIBROOT LABEL
# LIBROOT = a directory with usr/include and usr/lib of ONE libevent build (bsdtar -xf libevent-*.pkg.tar.zst -C LIBROOT).
# Builds test/poc/libevent-evdns-shortpkt.c against exactly that libevent, then for each datagram size starts a fresh
# evdns server on 127.0.0.1, sends one datagram and reports whether the server process survived (SIGSEGV = CRASH).
# Run it in a disposable container; it needs only gcc. Exit status 0 = no crash for any size, 1 = at least one crash.
set -u
root=$(readlink -f "${1:?LIBROOT}"); label=${2:-libevent}
here=$(cd "$(dirname "$0")" && pwd); w=$(mktemp -d); trap 'rm -rf "$w"' EXIT
gcc -O0 -g -I"$root/usr/include" "$here/libevent-evdns-shortpkt.c" -o "$w/poc" -L"$root/usr/lib" -levent_extra -levent_core -Wl,-rpath,"$root/usr/lib" || exit 3
gcc -O0 "$here/udp-send.c" -o "$w/send" || exit 3
echo "== $label: $(LD_TRACE_LOADED_OBJECTS=1 "$w/poc" 2>/dev/null | awk '/libevent_extra/{print $3}') =="
port=25300; bad=0
for n in 0 1 5 12 17 40; do
  port=$((port+1)); "$w/poc" $port 2>"$w/err" & pid=$!
  for _ in $(seq 50); do grep -q listening "$w/err" 2>/dev/null && break; sleep 0.1; done
  "$w/send" $port $n; sleep 0.5
  if kill -0 $pid 2>/dev/null; then r=alive; kill $pid; wait $pid 2>/dev/null
  else wait $pid; rc=$?; r="CRASH (exit $rc$([ $rc = 139 ] && echo ' = SIGSEGV'))"; bad=1; fi
  printf '%-34s %2d bytes -> %s\n' "$label" "$n" "$r"
done
exit $bad
