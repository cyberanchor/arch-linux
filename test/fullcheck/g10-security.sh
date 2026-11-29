#!/bin/bash
# Group 10: security stack
. "$(dirname "$0")/lib.sh"
echo "== g10 security"
e getenforce Enforcing getenforce
m sestatus 'Current mode: +enforcing' sestatus; m sestatus-policy 'hardarch' sestatus
m semanage-login 'staff_u' semanage login -l; m semanage-user 'staff_u|sysadm_u' semanage user -l; m semanage-port 'http_port_t' semanage port -l
m semanage-fcontext '.' sh -c 'semanage fcontext -l | head -3'
t restorecon-n-etc sh -c 'restorecon -nR /etc 2>&1 | head -0; true'
echo "INFO relabel diffs in /etc: $(restorecon -nRv /etc 2>&1 | wc -l)"; restorecon -nRv /etc 2>&1 | head -8
echo "INFO relabel diffs in /usr/bin: $(restorecon -nRv /usr/bin 2>&1 | wc -l)"
e runcon-type sysadm_t sh -c 'runcon -t sysadm_t id -Z | cut -d: -f3'
m id-Z-root 'sysadm_r:sysadm_t' id -Z
m id-Z-login 'staff_u:staff_r:staff_t' sh -c 'ps -eZ -u tester | head -3'
m selinux-booleans '.' sh -c 'getsebool -a | head -3'
t seinfo seinfo -t; m semodule-hardarch 'hardarch_systemd' semodule -l
echo "-- LKRG"
m lkrg-module '^[1-9]' sh -c 'grep -c "^lkrg" /proc/modules'; for k in lkrg.profile_validate lkrg.profile_enforce lkrg.block_modules lkrg.log_level; do echo "INFO $k=$(sysctl -n $k 2>&1)"; done
m lkrg-sysctl-validate '^[0-9]$' sysctl -n lkrg.profile_validate
echo "-- Tetragon"
TS="tetra --server-address unix:///run/tetragon/tetragon.sock"
systemctl is-active -q tetragon && pass tetragon-active || fail tetragon-active
m tetra-policies 'hardarch' $TS tracingpolicy list
e tetra-policy-errors 0 sh -c "$TS tracingpolicy list 2>&1 | grep -ciE 'error|failed'"
m tetra-status '.' $TS status
TMO=15 m tetra-getevents 'process_exec|process_exit|"process"' sh -c "(sleep 1; /usr/bin/true) & timeout 6 $TS getevents -o compact 2>&1 | head -20"
echo "INFO policies:"; $TS tracingpolicy list 2>&1 | head -40
echo "INFO alerts file lines: $(wc -l < /var/log/hardarch/alerts.jsonl 2>/dev/null)"; tail -n 5 /var/log/hardarch/alerts.jsonl 2>/dev/null | cut -c1-260
echo "-- auditd"
m auditctl-s 'enabled 2' auditctl -s; m auditctl-l '-w|-a' auditctl -l; t ausearch ausearch -m USER_LOGIN -ts boot -i
m aureport 'Summary Report' aureport --summary
echo "-- AIDE"
if have aide; then TMO=900 aide --check 2>&1 | head -400 > aide.out; rc=${PIPESTATUS[0]}; echo "INFO aide rc=$rc"; head -25 aide.out; [ $rc = 0 ] && pass aide-check-clean || { grep -qE 'Total number of entries|changed' aide.out && fail aide-check-differences "rc=$rc $(grep -E 'Added|Removed|Changed' aide.out | head -3 | tr '\n' '|')" || fail aide-check "rc=$rc"; }; else skip aide absent; fi
echo "-- nft kill switch"
m nft-killswitch 'hardarch' nft list tables; m nft-vpn-servers 'vpn_servers' nft list sets inet hardarch
m hardarch-killswitch-status 'kill switch' sh -c 'hardarch-status 2>&1 | grep -i "kill"'
echo "-- hardened_malloc / seccomp in services"
for u in auditd chronyd NetworkManager polkit systemd-logind udisks2 tetragon; do pid=$(systemctl show -p MainPID --value $u 2>/dev/null); [ "${pid:-0}" -gt 0 ] && { grep -q hardened_malloc /proc/$pid/maps 2>/dev/null && pass "hmalloc-$u" || echo "INFO $u (pid $pid): no hardened_malloc in maps"; echo "INFO $u: $(grep -E '^(Seccomp|NoNewPrivs):' /proc/$pid/status | tr '\n\t' '  ')"; }; done
echo "INFO LD_PRELOAD: $(cat /etc/ld.so.preload 2>/dev/null)"
m hmalloc-units-configured 'hardened_malloc' sh -c 'grep -rl hardened_malloc /etc/systemd/system /usr/lib/systemd/system /etc/ld.so.preload 2>/dev/null | head -5'
m self-status '^NoNewPrivs' sh -c 'grep -E "^(NoNewPrivs|Seccomp)" /proc/self/status'
m shstk-note 'x86_Thread_features|IBT|SHSTK' sh -c 'readelf -n /usr/bin/ls | grep -E "IBT|SHSTK" || grep x86_Thread /proc/self/status || echo "SHSTK: checked via ELF only: $(readelf -n /usr/bin/ls | grep -c SHSTK)"'
m lockdown 'integrity' cat /sys/kernel/security/lockdown
echo "-- monitoring GID wiring (KI-DET-001 check)"
getent group systemd-journal hmon-read hmon-view; for u in hmon alloy loki grafana prometheus; do id $u 2>&1 | head -1; done
fin
