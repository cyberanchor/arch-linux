#!/bin/bash
# Runs inside the chroot of the archvm image (vmimage/build-vmimage.sh). P2: what the image needs to boot. Users and the
# no-root model are phase P3, Tor/nftables/time P4, the desktop P6, the applications P7.
# Usage: customize.sh release|debug selinux(1|0)
set -euo pipefail
FLAVOUR=${1:?flavour}; SEL=${2:-1}; TC=${3:-0}   # TC=1: RELEASE-TEST image (never shipped): release plus a root console on ttyS0
log() { echo "== $*"; }

log locale: en_US and ru_RU, English system language
sed -i -E 's/^#(en_US\.UTF-8 UTF-8)/\1/; s/^#(ru_RU\.UTF-8 UTF-8)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

log hostname: a generic name, the same in every archvm
echo localhost > /etc/hostname

log "the desktop user: no password, automatic login (LightDM, PAM group autologin), no other group"
id user >/dev/null 2>&1 || useradd -m -U -u 1000 -s /bin/bash user
passwd -l user >/dev/null
getent group autologin >/dev/null || groupadd -r autologin
usermod -aG autologin user
ln -sf /usr/share/zoneinfo/UTC /etc/localtime

# Use the installed panel and task viewer. There is no guest locker (C9).
sed -i -e 's/value="xfce4-popup-applicationsmenu"/value="xfce4-popup-whiskermenu"/' \
       -e 's/value="xfce4-taskmanager"/value="xfce4-terminal -x htop"/' \
       -e '/value="xflock4"/d' \
       /etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-keyboard-shortcuts.xml

log root: locked, no login shell in a release image
passwd -l root >/dev/null
[ "$FLAVOUR" = release ] && [ "$TC" = 0 ] && usermod -s /usr/bin/nologin root

log flavour marker
printf 'ARCHVM_FLAVOUR=%s\n' "$FLAVOUR" > /etc/archvm-release
[ "$TC" = 1 ] && printf 'ARCHVM_TEST_CONSOLE=1\n' >> /etc/archvm-release

log "services: LKRG, module lock, LightDM, graphical target"
# No network service is enabled here: Tor, the nftables kill switch and NetworkManager come together in P4, so that the guest
# never has an address before the kill switch exists.
# systemd-journald-audit.socket: journald reads the kernel audit stream itself (PLAN.md A1: no auditd). Arch ships it disabled.
# P4: nftables (kill switch) and NetworkManager (DHCP); tor.service stays disabled: the time dialog starts it (PLAN.md A7)
for u in lkrg archvm-modules-lock lightdm systemd-journald-audit.socket nftables NetworkManager; do systemctl enable "$u" >/dev/null 2>&1 || echo "WARN: cannot enable $u"; done
systemctl mask ctrl-alt-del.target debug-shell.service suspend.target hibernate.target hybrid-sleep.target \
  suspend-then-hibernate.target sleep.target systemd-coredump.socket systemd-timesyncd.service >/dev/null 2>&1
systemctl mask NetworkManager-wait-online.service NetworkManager-dispatcher.service >/dev/null 2>&1
# KI-AV-035: sysctl lines the guest kernel does not have (core pattern, sysrq of the coredump drop-in)
ln -sf /dev/null /etc/sysctl.d/50-coredump.conf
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
  log "debug: uexec, a command runner inside the desktop session (so tests run as the real user_t), autostarted by the session"
  mkdir -p /usr/lib/archvm /etc/xdg/autostart
  cat > /usr/lib/archvm/debug-exec <<'P'
#!/usr/bin/python -I
# DEBUG IMAGE ONLY: runs the shell commands that uexec drops into the spool directory /tmp/archvm-exec, inside the desktop session of
# the user (user_t, X and the session bus). A spool directory, not a socket: the console (s0-s0:c0.c1023) cannot connect to a unix
# socket of a user_t process (EINVAL from the MLS constraint, no AVC record).
import os, subprocess, time
d = "/tmp/archvm-exec"
os.makedirs(d, exist_ok=True); os.chmod(d, 0o1777)
while True:
    for f in sorted(x for x in os.listdir(d) if x.endswith(".cmd")):
        p = os.path.join(d, f)
        try: cmd = open(p).read().strip(); os.unlink(p)
        except OSError: continue
        try: r = subprocess.run(["sh", "-c", cmd], capture_output=True, timeout=240, stdin=subprocess.DEVNULL); out = r.stdout + r.stderr; rc = r.returncode
        except subprocess.TimeoutExpired: out = b"TIMEOUT"; rc = 124
        o = os.path.join(d, f[:-4] + ".wip")
        with open(o, "wb") as w: w.write(out + b"\nRC=%d\n" % rc)
        os.chmod(o, 0o666); os.rename(o, os.path.join(d, f[:-4] + ".out"))
    time.sleep(0.2)
P
  chmod 755 /usr/lib/archvm/debug-exec
  cat > /usr/lib/archvm/uexec <<'P'
#!/usr/bin/python -I
# DEBUG IMAGE ONLY: uexec 'command' runs it as the desktop user in the session (see debug-exec); prints output, exits with its rc
import os, sys, time
d = "/tmp/archvm-exec"; n = "%d-%d" % (os.getpid(), time.time() * 1000)
if not os.path.isdir(d): sys.exit("uexec: the session's runner is not up (no %s)" % d)
tmp = os.path.join(d, n + ".wip"); open(tmp, "w").write(sys.argv[1] + "\n"); os.chmod(tmp, 0o666); os.rename(tmp, os.path.join(d, n + ".cmd"))
o = os.path.join(d, n + ".out"); end = time.time() + 300
while not os.path.exists(o):
    if time.time() > end: sys.exit("uexec: timeout")
    time.sleep(0.1)
t = open(o, errors="replace").read()
try: os.unlink(o)
except OSError: pass
i = t.rindex("RC="); sys.stdout.write(t[:i].rstrip("\n") + "\n"); sys.exit(int(t[i + 3:].strip()))
P
  chmod 755 /usr/lib/archvm/uexec
  cat > /usr/lib/archvm/xkbgroup <<'P'
#!/usr/bin/python -I
# DEBUG IMAGE ONLY: prints the current X keyboard group (0 = first layout, 1 = second); run through uexec
import ctypes
x = ctypes.CDLL("libX11.so.6"); x.XOpenDisplay.restype = ctypes.c_void_p; d = x.XOpenDisplay(None)
class S(ctypes.Structure): _fields_ = [("group", ctypes.c_ubyte), ("locked_group", ctypes.c_ubyte), ("base_group", ctypes.c_ushort), ("latched_group", ctypes.c_ushort), ("mods", ctypes.c_ubyte), ("base_mods", ctypes.c_ubyte), ("latched_mods", ctypes.c_ubyte), ("locked_mods", ctypes.c_ubyte), ("compat_state", ctypes.c_ubyte), ("grab_mods", ctypes.c_ubyte), ("compat_grab_mods", ctypes.c_ubyte), ("lookup_mods", ctypes.c_ubyte), ("compat_lookup_mods", ctypes.c_ubyte), ("ptr_buttons", ctypes.c_ushort)]
s = S(); x.XkbGetState(ctypes.c_void_p(d), 0x100, ctypes.byref(s)); print(s.group)
P
  chmod 755 /usr/lib/archvm/xkbgroup
  printf '[Desktop Entry]\nType=Application\nName=archvm debug exec\nExec=/usr/lib/archvm/debug-exec\nOnlyShowIn=XFCE;\n' > /etc/xdg/autostart/archvm-debug-exec.desktop
  printf '\n  *** ARCHVM DEBUG BUILD: root console on ttyS0, extra tools. NOT FOR REAL USE. ***\n\n' > /etc/issue
elif [ "$TC" = 1 ]; then
  # RELEASE-TEST image: identical to release (same package list, overlay, policy, no debug module, no dontaudit display, no uexec)
  # except that root has a shell and an autologin getty on the serial port, so that a test runner can type commands. NEVER SHIPPED.
  log "release-test: root console on the serial port (ttyS0), banner"
  usermod -s /bin/bash root
  mkdir -p /etc/systemd/system/serial-getty@ttyS0.service.d
  cat > /etc/systemd/system/serial-getty@ttyS0.service.d/archvm-testconsole.conf <<'C'
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin root --noclear --keep-baud 115200,57600,38400,9600 %I $TERM
C
  systemctl enable serial-getty@ttyS0.service >/dev/null 2>&1 || echo "WARN: cannot enable serial-getty@ttyS0"
  printf '\n  *** ARCHVM RELEASE-TEST BUILD: release image plus a root console on ttyS0. NEVER SHIP THIS ISO. ***\n\n' > /etc/issue
else
  log "release: no root login of any kind"
  # (root: locked password and nologin shell above; no serial getty, the VT getty cannot log anybody in: no password exists)
  systemctl mask serial-getty@ttyS0.service >/dev/null 2>&1
fi
if [ "$SEL" = 1 ]; then
  log "SELinux: archvm modules (selinux/modules/archvm_*.te, built by build-vmimage.sh)"
  for pp in /root/archvm-sel/archvm_*.pp; do
    # archvm_debug.pp only exists for the debug flavour: it lets the root console talk to the session's command runner
    case $pp in *archvm_debug.pp) [ "$FLAVOUR" = debug ] || continue ;; esac
    semodule -i "$pp" || { echo "cannot install $pp" >&2; exit 1; }
  done
  log "SELinux: port labels of torrc (SocksPorts 9150 and 9152-9156, TransPort 9040, DNSPort udp 9053 are tor_port_t)"
  for pr in "tcp 9040" "tcp 9150" "tcp 9152-9156" "udp 9053"; do
    set -- $pr; semanage port -a -t tor_port_t -p "$1" "$2" 2>/dev/null || semanage port -m -t tor_port_t -p "$1" "$2" || echo "WARN: port label $pr"
  done
fi
log "no setuid or setgid file (PLAN.md O7); su stays but cannot work without them"
find / -xdev -type f \( -perm -4000 -o -perm -2000 \) -exec chmod ug-s {} +
# systemd-tmpfiles would put setgid back on utempter at every boot (tmpfiles.d/libutempter.conf)
mkdir -p /etc/tmpfiles.d; ln -sf /dev/null /etc/tmpfiles.d/libutempter.conf
[ "$SEL" = 1 ] && log "selinux: labels are set by build-vmimage.sh (setfiles)"
log done
