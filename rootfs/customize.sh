#!/bin/bash
# Runs inside the chroot of the system image. Edits configs owned by other
# packages (that cannot be shipped in hardarch-config) and enables services.
set -euo pipefail
SEL=${1:-1}
log() { echo "== $*"; }

set_kv() { # file key value  (key = value style; replaces commented or active line, else appends)
  local f=$1 k=$2 v=$3
  if grep -qE "^[#[:space:]]*${k}[[:space:]]*=" "$f"; then
    sed -i -E "0,/^[#[:space:]]*${k}[[:space:]]*=.*/s||${k} = ${v}|" "$f"
  else echo "${k} = ${v}" >> "$f"; fi
}
apply_settings() { # settings-file target-file
  grep -vE '^\s*(#|$)' "$1" | while IFS= read -r line; do
    set_kv "$2" "$(sed -E 's/\s*=.*//' <<<"$line")" "$(sed -E 's/^[^=]*=\s*//' <<<"$line")"
  done
}

log locale
sed -i -E 's/^#(en_US\.UTF-8 UTF-8)/\1/; s/^#(ru_RU\.UTF-8 UTF-8)/\1/' /etc/locale.gen
locale-gen >/dev/null
echo 'LANG=en_US.UTF-8' > /etc/locale.conf

log login.defs: umask 077, yescrypt cost 8
sed -i -E 's/^#?UMASK[[:space:]].*/UMASK\t\t077/; s/^#?ENCRYPT_METHOD[[:space:]].*/ENCRYPT_METHOD YESCRYPT/' /etc/login.defs
if grep -qE '^#?YESCRYPT_COST_FACTOR' /etc/login.defs; then sed -i -E 's/^#?YESCRYPT_COST_FACTOR.*/YESCRYPT_COST_FACTOR 8/' /etc/login.defs; else echo 'YESCRYPT_COST_FACTOR 8' >> /etc/login.defs; fi

log PAM: passwdqc, no empty passwords, su only for wheel, faillock
f=/etc/pam.d/system-auth
sed -i -E 's/[[:space:]]+nullok//g' $f
if ! grep -q pam_passwdqc $f; then
  sed -i -E '0,/^password[[:space:]]+required[[:space:]]+pam_unix\.so/s//password  requisite pam_passwdqc.so config=\/etc\/security\/passwdqc.conf\n&/' $f
fi
sed -i -E '/^password[[:space:]]+required[[:space:]]+pam_unix\.so/{/use_authtok/!s/$/ use_authtok/}' $f
grep -n '^password' $f
for s in /etc/pam.d/su /etc/pam.d/su-l; do [ -f $s ] && sed -i -E 's/^#[[:space:]]*(auth[[:space:]]+required[[:space:]]+pam_wheel\.so[[:space:]]+use_uid)/\1/' $s; done
fl=/etc/security/faillock.conf
set_kv $fl deny 5; set_kv $fl unlock_time 600; set_kv $fl fail_interval 900
grep -qE '^audit' $fl || echo audit >> $fl

log root account locked
passwd -l root >/dev/null

log libvirt qemu.conf
[ -f /etc/libvirt/qemu.conf ] && apply_settings /usr/lib/hardarch/libvirt-qemu.conf.settings /etc/libvirt/qemu.conf
mkdir -p /etc/libvirt/qemu/networks/autostart
rm -f /etc/libvirt/qemu/networks/autostart/default.xml
ln -sf ../hardarch-nat.xml /etc/libvirt/qemu/networks/autostart/hardarch-nat.xml
[ $SEL = 1 ] || sed -i -E 's/^security_driver = .*/security_driver = "none"/; s/^security_require_confined = .*/security_require_confined = 0/' /etc/libvirt/qemu.conf

log auditd.conf
apply_settings /usr/lib/hardarch/auditd.conf.settings /etc/audit/auditd.conf

log chrony with NTS
cat > /etc/chrony.conf <<'C'
# hardarch: authenticated time (NTS) only
server time.cloudflare.com iburst nts
server nts.netnod.se iburst nts
server ptbtime1.ptb.de iburst nts
server ntppool1.time.nl iburst nts
minsources 2
authselectmode require
# allow the first sync even if the clock is so wrong that certificates look invalid
nocerttimecheck 1
ntsdumpdir /var/lib/chrony
driftfile /var/lib/chrony/drift
makestep 1.0 3
rtcsync
cmdport 0
bindcmdaddress /run/chrony/chronyd.sock
C

log "dnscrypt-proxy: config shipped by hardarch-config (container)"
# resolv.conf is written by build-rootfs.sh outside the chroot (arch-chroot bind-mounts the builder's file)

log podman userns=auto ranges
grep -q '^containers:' /etc/subuid || echo 'containers:2147483647:2147483648' >> /etc/subuid
grep -q '^containers:' /etc/subgid || echo 'containers:2147483647:2147483648' >> /etc/subgid

log services
en=(NetworkManager chronyd nftables lightdm auditd tetragon hardarch-alertd hardarch-ruler-bridge lkrg hardarch-late-lockdown
    hardarch-aide-check.timer hardarch-nft-guard.timer hardarch-cve-check.timer hardarch-bpf-inventory.timer hardarch-images systemd-oomd
    virtqemud.socket virtnetworkd.socket virtstoraged.socket virtnodedevd.socket virtsecretd.socket virtlogd.socket)
for u in "${en[@]}"; do systemctl enable "$u" >/dev/null 2>&1 || echo "WARN: cannot enable $u"; done
for u in libvirtd.service libvirtd.socket libvirtd-ro.socket libvirtd-admin.socket systemd-timesyncd.service sshd.service; do systemctl disable "$u" >/dev/null 2>&1 || true; done
systemctl mask systemd-timesyncd.service ctrl-alt-del.target debug-shell.service suspend.target hibernate.target \
  hybrid-sleep.target suspend-then-hibernate.target sleep.target systemd-coredump.socket >/dev/null 2>&1
systemctl set-default graphical.target >/dev/null

log "panic button: Ctrl+Alt+Shift+End (merged into the XFCE default shortcuts)"
src=/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-keyboard-shortcuts.xml
dst=/etc/xdg/hardarch/xfce4/xfconf/xfce-perchannel-xml/xfce4-keyboard-shortcuts.xml
if [ -f $src ]; then
  python3 -I - "$src" "$dst" <<'PY'
import sys, xml.etree.ElementTree as ET
t = ET.parse(sys.argv[1]); root = t.getroot()
cmds = root.find("./property[@name='commands']/property[@name='custom']")
if cmds is None:
    cmds = root.find("./property[@name='commands']/property[@name='default']")
ET.SubElement(cmds, "property", {"name": "<Primary><Alt><Shift>End", "type": "string", "value": "sudo -n /usr/bin/hardarch-panic"})
t.write(sys.argv[2], encoding="UTF-8", xml_declaration=True)
PY
fi

log "SELinux: systemd-tmpfiles may manage all non-auth files (modes/ACLs of the monitoring logs, container state dirs; KI-FC-004)"
semanage boolean -m --on systemd_tmpfiles_manage_all >/dev/null 2>&1 || echo "WARN: cannot set systemd_tmpfiles_manage_all"

log "sound: PipeWire + WirePlumber + the PulseAudio shim as user services (socket activated, started by systemd --user of the session)"
systemctl --global enable pipewire.socket pipewire-pulse.socket wireplumber.service >/dev/null 2>&1 || echo "WARN: cannot enable the PipeWire user units"

log "user session: no gpg/ssh agents, no accessibility bus (less IPC surface)"
systemctl --global mask gpg-agent.socket gpg-agent-ssh.socket gpg-agent-extra.socket gpg-agent-browser.socket \
  dirmngr.socket keyboxd.socket ssh-agent.socket ssh-agent.service at-spi-dbus-bus.service >/dev/null 2>&1 || true
grep -q '^NO_AT_BRIDGE=' /etc/environment || echo 'NO_AT_BRIDGE=1' >> /etc/environment

log "tmpfiles must not put SUID/SGID back (permission hardener)"
for f in /usr/lib/tmpfiles.d/*.conf; do
  if grep -qE '^[zZ][[:space:]]+[^[:space:]]+[[:space:]]+[0-7]?[2-7][0-7]{3}' "$f"; then
    { grep -vE '^[zZ][[:space:]]+[^[:space:]]+[[:space:]]+[0-7]?[2-7][0-7]{3}' "$f" || true; } > "/etc/tmpfiles.d/$(basename "$f")"
    echo "masked SUID/SGID entries of $f"
  fi
done

log permission hardener
/usr/bin/hardarch-permission-hardener

log "groups (hmon-view: Grafana socket, hmon-read: monitoring log ACLs; sysusers creates them at boot)"
getent group wheel >/dev/null || groupadd -r wheel
echo "customize done"
