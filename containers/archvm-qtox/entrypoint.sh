#!/bin/sh
# Inside the qTox container (no network device except lo). Tor's unix SocksPort is bind-mounted at /run/tor/socks.sock; socat makes it
# reachable as 127.0.0.1:9050 for qTox. qTox gets the network settings only from this command line (they override the profile):
# no IPv6, no UDP, SOCKS5 proxy. LAN discovery is off automatically when a proxy is set.
[ -S /run/tor/socks.sock ] || { echo "archvm-qtox: /run/tor/socks.sock is missing (is Tor running?)" >&2; exit 1; }
mkdir -p -m 700 "${XDG_RUNTIME_DIR:-/tmp/xdg}"
socat TCP-LISTEN:9050,bind=127.0.0.1,reuseaddr,fork UNIX-CONNECT:/run/tor/socks.sock &
i=0; while ! nc -z 127.0.0.1 9050 2>/dev/null; do i=$((i+1)); [ $i -gt 50 ] && break; sleep 0.1; done
# not exec: PID 1 ignores signals without a handler, so qTox runs as a child and TERM/INT are forwarded
/usr/bin/qtox --ipv6 off --udp off -P SOCKS5:127.0.0.1:9050 "$@" &
q=$!
trap 'kill -TERM $q 2>/dev/null' TERM INT
wait $q; rc=$?
# wait returns early when a trapped signal arrives: wait for the real exit
while kill -0 $q 2>/dev/null; do wait $q; rc=$?; done
exit $rc
