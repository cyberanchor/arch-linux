#!/bin/bash
# Runs inside the chroot of the archvm image (vmimage/build-vmimage.sh). P2: what the image needs to boot. Users and the
# no-root model are phase P3, Tor/nftables/time P4, the desktop P6, the applications P7.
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

log "services: LKRG, module lock, LightDM, graphical target"
# No network service is enabled here: Tor, the nftables kill switch and NetworkManager come together in P4, so that the guest
# never has an address before the kill switch exists.
# systemd-journald-audit.socket: journald reads the kernel audit stream itself (PLAN.md A1: no auditd). Arch ships it disabled.
for u in lkrg archvm-modules-lock lightdm systemd-journald-audit.socket; do systemctl enable "$u" >/dev/null 2>&1 || echo "WARN: cannot enable $u"; done
systemctl mask ctrl-alt-del.target debug-shell.service suspend.target hibernate.target hybrid-sleep.target \
  suspend-then-hibernate.target sleep.target systemd-coredump.socket systemd-timesyncd.service >/dev/null 2>&1
systemctl set-default graphical.target >/dev/null
log "SELinux: systemd-tmpfiles may manage all non-auth files (same boolean as hardarch, KI-FC-004)"
[ "$SEL" = 1 ] && { semanage boolean -m --on systemd_tmpfiles_manage_all >/dev/null 2>&1 || echo "WARN: cannot set systemd_tmpfiles_manage_all"; }
# rootful Tox container only (PLAN.md O1): the user generator of podman runs /usr/lib/podman/quadlet as user_systemd_t, which the
# policy denies (lib_t, execute_no_trans); masking a generator is a symlink to /dev/null in /etc/systemd/user-generators
mkdir -p /etc/systemd/user-generators
ln -sf /dev/null /etc/systemd/user-generators/podman-user-generator
log "user session: no socket-activated gpg/ssh agents, no accessibility bus (as hardarch; both failed in the first boots)"
# gpg-agent*.socket: user_systemd_t may not create the gnupg runtime directory (denied, journal: Failed to listen on ...);
# at-spi-dbus-bus: user_systemd_t may not execute /usr/lib/at-spi-bus-launcher (lib_t). P7 (GPA) decides how gpg is started.
systemctl --global mask gpg-agent.socket gpg-agent-ssh.socket gpg-agent-extra.socket gpg-agent-browser.socket \
  dirmngr.socket keyboxd.socket ssh-agent.socket ssh-agent.service at-spi-dbus-bus.service >/dev/null 2>&1 || echo "WARN: user unit masks"
grep -q '^NO_AT_BRIDGE=' /etc/environment || echo 'NO_AT_BRIDGE=1' >> /etc/environment
# the image is RAM only: no swap, no fsck, no disk services, no random seed written back
systemctl mask systemd-random-seed.service systemd-fsck-root.service systemd-fsck@.service swap.target >/dev/null 2>&1

if [ "$FLAVOUR" = debug ]; then
  # debug images log the denials that dontaudit rules hide (hardarch's LIVE_DEBUG_DONTAUDIT): allow decisions do not change
  [ "$SEL" = 1 ] && { semodule -DB >/dev/null 2>&1 || echo "WARN: semodule -DB failed"; }
  log "debug: root console on the serial port (ttyS0), banner"
  mkdir -p /etc/systemd/system/serial-getty@ttyS0.service.d
  cat > /etc/systemd/system/serial-getty@ttyS0.service.d/archvm-debug.conf <<'C'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --noclear --keep-baud 115200,57600,38400,9600 %I $TERM
C
  systemctl enable serial-getty@ttyS0.service >/dev/null 2>&1 || echo "WARN: cannot enable serial-getty@ttyS0"
  printf '\n  *** ARCHVM DEBUG BUILD: root console on ttyS0, extra tools. NOT FOR REAL USE. ***\n\n' > /etc/issue
else
  log "release: no root login of any kind"
  # (root: locked password and nologin shell above; no serial getty, the VT getty cannot log anybody in: no password exists)
  systemctl mask serial-getty@ttyS0.service >/dev/null 2>&1
fi
[ "$SEL" = 1 ] && log "selinux: labels are set by build-vmimage.sh (setfiles)"
log done
