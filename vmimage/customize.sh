#!/bin/bash
# Runs inside the chroot of the archvm image (vmimage/build-vmimage.sh). SKELETON (P0): only what every later phase builds
# on. Users and the no-root model are phase P3, Tor/nftables/time P4, the desktop P6, the applications P7.
# Usage: customize.sh release|debug selinux(1|0)
set -euo pipefail
FLAVOUR=${1:?flavour}; SEL=${2:-1}
log() { echo "== $*"; }

log locale: en_US and ru_RU, English system language
sed -i -E 's/^#(en_US\.UTF-8 UTF-8)/\1/; s/^#(ru_RU\.UTF-8 UTF-8)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

log hostname: a generic name, the same in every archvm
echo localhost > /etc/hostname

log the desktop user: no password, autologin comes in P6
id user >/dev/null 2>&1 || useradd -m -U -u 1000 -s /bin/bash user
passwd -l user >/dev/null

log root: locked, no login shell in a release image
passwd -l root >/dev/null
[ "$FLAVOUR" = release ] && usermod -s /usr/bin/nologin root

log flavour marker
printf 'ARCHVM_FLAVOUR=%s\n' "$FLAVOUR" > /etc/archvm-release
if [ "$FLAVOUR" = debug ]; then
  # P0: only marked and given debug tools; the root console of the debug flavour comes in P2/P3
  printf '\n  *** ARCHVM DEBUG BUILD: extra debug tools. NOT FOR REAL USE. ***\n\n' > /etc/issue
fi
[ "$SEL" = 1 ] && log "selinux: labels are set by build-vmimage.sh (setfiles)"
log done
