#!/bin/bash
# Runs inside the chroot of the archvm image after vmimage/customize.sh (called from vmimage/build-vmimage.sh): the applications of P7
# (docs/archvm/PLAN.md). Overlay files (configs, menu entries, wrapper scripts, the qTox unit) are already installed.
# Usage: customize-apps.sh release|debug selinux(1|0)
set -euo pipefail
FLAVOUR=${1:?flavour}; SEL=${2:-1}
log() { echo "== apps: $*"; }

log "private XDG directories, including Downloads for Tox backups and imports"
install -d -o user -g user -m 0700 /home/user/{Desktop,Documents,Downloads,Music,Pictures,Public,Templates,Videos}
log "Electrum: ~/.electrum comes from /etc/skel (proxy 127.0.0.1:9152); make sure the copy in the home directory is owned by the user"
[ -d /home/user/.electrum ] && chown -R user:user /home/user/.electrum && chmod 700 /home/user/.electrum

log "LibreWolf: OpenPaX MPROTECT off for its two binaries (user.pax.flags=m); SpiderMonkey switches RW->RX and the browser dies with SIGSEGV otherwise (KI-AV-051)"
for f in /usr/lib/librewolf/librewolf /usr/lib/librewolf/librewolf-bin; do
  [ -f "$f" ] || { echo "LibreWolf binary missing: $f" >&2; exit 1; }
  python3 -I -c 'import os,sys; os.setxattr(sys.argv[1], "user.pax.flags", b"m")' "$f"
done
log "qTox: the prebuilt image store is read-only system data"
if [ -d /usr/lib/containers/storage ]; then
  chmod -R a+rX,go-w /usr/lib/containers/storage
  [ "$(du -s /usr/lib/containers/storage | cut -f1)" -gt 50000 ] || { echo "qTox image store is too small" >&2; exit 1; }
fi
log "podman: no socket activation, no auto-update timers, no restart unit (nothing runs containers except archvm-tox.service)"
systemctl disable podman.socket podman.service podman-auto-update.timer podman-restart.service podman-clean-transient.service >/dev/null 2>&1 || true
systemctl mask podman.socket podman-auto-update.timer podman-restart.service >/dev/null 2>&1 || true
log "unit archvm-tox.service is started on demand only (not enabled)"
systemctl is-enabled archvm-tox.service 2>/dev/null | grep -qx enabled && { echo "archvm-tox must not be enabled" >&2; exit 1; } || true
exit 0
