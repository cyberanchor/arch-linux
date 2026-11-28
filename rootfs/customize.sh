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

log dnscrypt-proxy: local resolver 127.0.0.1:53, DNSSEC, no-log, no IPv6
t=/etc/dnscrypt-proxy/dnscrypt-proxy.toml
if [ -f $t ]; then
  sed -i -E "s/^listen_addresses = .*/listen_addresses = ['127.0.0.1:53']/" $t
  sed -i -E 's/^ipv6_servers = .*/ipv6_servers = false/; s/^require_dnssec = .*/require_dnssec = true/; s/^require_nolog = .*/require_nolog = true/; s/^require_nofilter = .*/require_nofilter = true/; s/^block_ipv6 = .*/block_ipv6 = true/' $t
fi
# resolv.conf is written by build-rootfs.sh outside the chroot (arch-chroot bind-mounts the builder's file)

log podman userns=auto ranges
grep -q '^containers:' /etc/subuid || echo 'containers:2147483647:2147483648' >> /etc/subuid
grep -q '^containers:' /etc/subgid || echo 'containers:2147483647:2147483648' >> /etc/subgid

log services
en=(NetworkManager chronyd nftables lightdm auditd tetragon hardarch-alertd lkrg hardarch-late-lockdown
    hardarch-aide-check.timer hardarch-nft-guard.timer dnscrypt-proxy sing-box systemd-oomd
    virtqemud.socket virtnetworkd.socket virtstoraged.socket virtnodedevd.socket virtsecretd.socket virtlogd.socket)
for u in "${en[@]}"; do systemctl enable "$u" >/dev/null 2>&1 || echo "WARN: cannot enable $u"; done
for u in libvirtd.service libvirtd.socket libvirtd-ro.socket libvirtd-admin.socket systemd-timesyncd.service sshd.service; do systemctl disable "$u" >/dev/null 2>&1 || true; done
systemctl mask systemd-timesyncd.service ctrl-alt-del.target debug-shell.service suspend.target hibernate.target \
  hybrid-sleep.target suspend-then-hibernate.target sleep.target systemd-coredump.socket >/dev/null 2>&1
systemctl set-default graphical.target >/dev/null

log permission hardener
/usr/bin/hardarch-permission-hardener

log groups
getent group wheel >/dev/null || groupadd -r wheel
echo "customize done"
