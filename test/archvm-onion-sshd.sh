#!/bin/bash
# Test helper (build host): a throw-away SSH server behind a throw-away Tor hidden service, so that a guest can be tested with
# "ssh NAME.onion" through its own Tor. Nothing of the host's Tor or sshd configuration is touched: own tor instance (user debian-tor,
# no SocksPort, DataDirectory in the state dir) and own sshd on 127.0.0.1:2222 that accepts no login at all (no keys, no passwords),
# so the guest can only get as far as the banner and "Permission denied (publickey)".
#   archvm-onion-sshd.sh start DIR   -> prints the .onion name when the hidden service is published (up to 300 s)
#   archvm-onion-sshd.sh stop DIR
set -euo pipefail
cmd=${1:?start|stop}; D=${2:?state dir}
case $cmd in
  start)
    mkdir -p "$D/hs" "$D/tor"; chown debian-tor:debian-tor "$D/hs" "$D/tor"; chmod 700 "$D/hs" "$D/tor"
    ssh-keygen -q -t ed25519 -N '' -f "$D/host_key"
    cat > "$D/sshd_config" <<C
ListenAddress 127.0.0.1
Port 2222
HostKey $D/host_key
PidFile $D/sshd.pid
AuthorizedKeysFile none
PasswordAuthentication no
KbdInteractiveAuthentication no
PubkeyAuthentication no
PermitRootLogin no
UsePAM no
LogLevel VERBOSE
C
    cat > "$D/torrc" <<C
DataDirectory $D/tor
User debian-tor
SocksPort 0
Log notice file $D/tor/tor.log
HiddenServiceDir $D/hs
HiddenServicePort 22 127.0.0.1:2222
PidFile $D/tor/tor.pid
C
    /usr/sbin/sshd -f "$D/sshd_config" -E "$D/sshd.log"
    tor -f "$D/torrc" --RunAsDaemon 1 >/dev/null
    for _ in $(seq 1 150); do [ -s "$D/hs/hostname" ] && grep -q "Bootstrapped 100" "$D/tor/tor.log" 2>/dev/null && break; sleep 2; done
    [ -s "$D/hs/hostname" ] || { echo "hidden service did not come up" >&2; exit 1; }
    sleep 40   # descriptor upload
    cat "$D/hs/hostname" ;;
  stop)
    [ -f "$D/tor/tor.pid" ] && kill "$(cat "$D/tor/tor.pid")" 2>/dev/null; [ -f "$D/sshd.pid" ] && kill "$(cat "$D/sshd.pid")" 2>/dev/null; true ;;
esac
