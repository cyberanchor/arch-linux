#!/bin/bash
# Usage: test/archvm-browser-offline.sh LIBREWOLF_ARCHIVE HARDENED_MALLOC_ARCHIVE
# PREBUILD=1 tests the lock file on a package built without it (no onion error pages there).
set -euo pipefail
if [[ ${1:-} != --inside ]]; then
  [[ $# == 2 ]] || exit 2
  lw=$(realpath -e "$1")
  hm=$(realpath -e "$2")
  cd "$(dirname "$(realpath "$0")")/.."
  W=${W:-/srv/hardarch/world}
  image=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
  sha256sum "$lw" "$hm"
  exec podman run --rm --network none --pull=never --user 0 --pid=private \
    --memory=6g --pids-limit=1500 --shm-size=512m -e PREBUILD="${PREBUILD:-0}" \
    -v "$W/snap:/snap:ro" -v "$lw:/pk/lw.pkg.tar.zst:ro" -v "$hm:/pk/hm.pkg.tar.zst:ro" \
    -v "$PWD/world/patches/librewolf-archvm.cfg:/tmp/lock:ro" \
    -v "$PWD/test/archvm-browser-offline.py:/tmp/probe:ro" \
    -v "$PWD/test/archvm-browser-offline.sh:/tmp/run:ro" "$image" timeout 150 bash /tmp/run --inside
fi
sed -i '/^Server = http/d' /etc/pacman.conf
pacman -Sy --noconfirm >/tmp/db.log 2>&1 || { tail /tmp/db.log; exit 2; }
pacman -U --noconfirm /pk/*.pkg.tar.zst >/tmp/install.log 2>&1 || { tail /tmp/install.log; exit 2; }
useradd -m tester
echo /usr/lib/libhardened_malloc.so >/etc/ld.so.preload
cd /home/tester
if [[ $PREBUILD == 1 ]]; then
  echo "PREBUILD: lock file appended, no compiled onion diagnostics"
  cat /tmp/lock >>/usr/lib/librewolf/librewolf.cfg
fi
for run in hardened hardened-wasm strict; do
  mode=${run%-wasm}
  wasm=0; [[ $run == *-wasm ]] && wasm=1
  mkdir "$run"
  cat >"$run/user.js" <<'PREF'
user_pref("dom.security.https_only_mode", false);
user_pref("dom.security.https_only_mode_pbm", false);
user_pref("dom.security.https_first", false);
user_pref("dom.security.https_first_pbm", false);
user_pref("network.proxy.socks5_remote_dns", false);
user_pref("javascript.options.wasm", true);
user_pref("javascript.options.ion", true);
PREF
  chown -R tester "$run"
  export ARCHVM_BROWSER_MODE="$mode" ARCHVM_BROWSER_WASM="$wasm"
  su tester -c "MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1 exec librewolf --headless --marionette --remote-allow-system-access --no-remote --profile /home/tester/$run about:blank" >"/tmp/$run.log" 2>&1 &
  pid=$!
  su tester -c 'python3 -I /tmp/probe' || { tail -8 "/tmp/$run.log"; exit 1; }
  wait "$pid"
  if grep -E 'fatal allocator|exited on signal|Segmentation fault' "/tmp/$run.log"; then exit 1; fi
done
