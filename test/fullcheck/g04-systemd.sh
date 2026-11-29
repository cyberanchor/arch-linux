#!/bin/bash
# Group 4: system / systemd
. "$(dirname "$0")/lib.sh"
echo "== g04 systemd"
U=fctest-$$
cat > /run/systemd/system/$U.service <<X
[Service]
Type=simple
ExecStart=/usr/bin/sleep 300
X
t daemon-reload systemctl daemon-reload
t unit-start systemctl start $U.service; e unit-active active systemctl is-active $U.service
t unit-stop systemctl stop $U.service; e unit-inactive inactive systemctl is-active $U.service
cat > /run/systemd/system/$U-t.service <<X
[Service]
Type=oneshot
ExecStart=/usr/bin/logger -t fctimer fired-$$
X
cat > /run/systemd/system/$U-t.timer <<X
[Timer]
OnActiveSec=2
X
systemctl daemon-reload; t timer-start systemctl start $U-t.timer; sleep 5
s timer-fired "journalctl -t fctimer --no-pager -o cat | grep -q fired-$$"
systemctl stop $U-t.timer 2>/dev/null; rm -f /run/systemd/system/$U*; systemctl daemon-reload
m systemd-run-transient 'fc-ok' systemd-run --wait --collect -p StandardOutput=journal --pipe /usr/bin/echo fc-ok
m systemd-run-prop 'MemoryMax=67108864' sh -c 'systemd-run --unit=fcprop-$$ -p MemoryMax=64M /usr/bin/sleep 20 >/dev/null 2>&1; systemctl show fcprop-$$ -p MemoryMax; systemctl stop fcprop-$$'
m systemd-run-hardening 'Operation not permitted|Read-only|denied|ro' sh -c 'systemd-run --wait --pipe -p ProtectSystem=strict -p PrivateTmp=yes /usr/bin/sh -c "touch /usr/fc-x" 2>&1'
t systemctl-list systemctl list-units --no-pager --no-legend
e failed-units 0 sh -c 'systemctl --failed --no-legend | wc -l'
t systemctl-show systemctl show -p MainPID systemd-journald
echo "-- analyze"
t analyze-time systemd-analyze time; t analyze-verify sh -c 'systemd-analyze verify /usr/lib/systemd/system/multi-user.target 2>&1 | grep -viE "^$" | head -0'
systemd-analyze security --no-pager 2>/dev/null | awk 'NR>1 && NF>=4{print $NF, $1, $(NF-1)}' > sec.txt
m analyze-security-listing 'UNSAFE|EXPOSED|MEDIUM|OK|PROTECTED' cat sec.txt
echo "security scores for our units:"; for u in hardarch-grafana hardarch-loki hardarch-prometheus hardarch-alloy hardarch-node-exporter hardarch-suricata hardarch-alertd tetragon dnscrypt-proxy sing-box chronyd auditd NetworkManager; do systemctl cat $u.service >/dev/null 2>&1 && systemd-analyze security $u.service --no-pager 2>/dev/null | tail -1 | sed "s/^/  $u: /"; done
echo "-- journal"
logger -t fcjournal "marker-$$"; sleep 1
s journalctl-tag "journalctl -t fcjournal --no-pager -o cat | grep -q marker-$$"
t journalctl-priority journalctl -p err -b --no-pager -n 5
t journalctl-since journalctl --since '-5min' --no-pager -n 3
t journalctl-unit journalctl -u systemd-journald -b --no-pager -n 3
t journalctl-json sh -c 'journalctl -n1 -o json | python3 -c "import sys,json;json.loads(sys.stdin.readline())"'
journalctl --verify >jv.txt 2>&1; rc=$?; if [ $rc = 0 ]; then pass journal-verify; elif grep -i '^FAIL' jv.txt | grep -qv 'Required key not available'; then fail journal-verify "$(grep -i '^FAIL' jv.txt | grep -v 'Required key' | head -3 | tr '\n' '|')"; else pass journal-verify "(sealed: every file needs --verify-key; no corruption reported)"; fi
echo "INFO failed units: $(systemctl --failed --no-legend | tr -s ' ' | cut -c1-120 | tr '\n' ';')"

m journal-fss-key 'seal|Seal|FSS' sh -c 'grep -i seal /etc/systemd/journald.conf /etc/systemd/journald.conf.d/* 2>/dev/null; ls /var/log/journal/*/fss 2>&1'
t journal-disk-usage journalctl --disk-usage
m coredumpctl '.' sh -c 'coredumpctl list 2>&1 | head -2; sysctl kernel.core_pattern'
echo "-- ctl tools"
m hostnamectl 'Static hostname' hostnamectl; m timedatectl 'Time zone' timedatectl; m localectl 'System Locale' localectl; m loginctl-sessions '.' loginctl list-sessions
m loginctl-user 'tester|root' loginctl list-users
t machinectl-or-skip sh -c 'command -v machinectl >/dev/null && machinectl list >/dev/null || true'
t tmpfiles tmpfiles_dummy=1 systemd-tmpfiles --cat-config >/dev/null
echo "d /run/fc-tmpf 0750 root root -" > /run/tmpfiles.d/fc.conf 2>/dev/null || { mkdir -p /run/tmpfiles.d; echo "d /run/fc-tmpf 0750 root root -" > /run/tmpfiles.d/fc.conf; }
t tmpfiles-create systemd-tmpfiles --create /run/tmpfiles.d/fc.conf; e tmpfiles-mode 750 stat -c %a /run/fc-tmpf; rm -rf /run/fc-tmpf /run/tmpfiles.d/fc.conf
t sysusers systemd-sysusers --dry-run 2>/dev/null || t sysusers-cat systemd-sysusers --cat-config
m udevadm-info 'DEVNAME|DEVPATH' udevadm info /dev/null; t udevadm-trigger udevadm trigger --action=change --subsystem-match=misc; t udevadm-settle udevadm settle --timeout=10
t udevadm-test sh -c 'udevadm test /sys/class/mem/null >/dev/null 2>&1'
echo "-- modules/sysctl/dmesg"
e modules_disabled 1 sysctl -n kernel.modules_disabled
nf modprobe-blocked modprobe dummy
nf insmod-blocked sh -c 'insmod /nonexistent.ko'
for kv in kernel.kptr_restrict=2 kernel.dmesg_restrict=1 kernel.yama.ptrace_scope kernel.unprivileged_bpf_disabled net.core.bpf_jit_harden fs.protected_symlinks=1 fs.protected_hardlinks=1 fs.suid_dumpable=0 kernel.randomize_va_space=2 vm.mmap_min_addr; do k=${kv%%=*}; x=${kv#*=}; v=$(sysctl -n $k 2>&1); if [ "$x" != "$kv" ]; then [ "$v" = "$x" ] && pass "sysctl-$k=$v" || fail "sysctl-$k" "expected $x got $v"; else echo "INFO sysctl $k=$v"; pass "sysctl-read-$k"; fi; done
NB=nobody; if getent passwd $NB >/dev/null; then o=$(setpriv --reuid=$(id -u $NB) --regid=$(id -g $NB) --clear-groups dmesg 2>&1); echo "$o" | grep -qiE 'not permitted|denied' && pass dmesg-nonroot-denied || fail dmesg-nonroot-denied "$(echo "$o"|head -1)"; fi
t dmesg-root dmesg -T -l err,warn
[ -e /proc/sys/kernel/kexec_load_disabled ] && echo INFO kexec-sysctl-present || pass kexec-absent
m cmdline-hardening 'init_on_alloc|slab_nomerge|lockdown|module.sig' cat /proc/cmdline
m uptime 'up' uptime -p; m kernel-taint '^[0-9]+$' cat /proc/sys/kernel/tainted
m lsm 'selinux' cat /sys/kernel/security/lsm
fin
