#!/bin/bash
# guest, as root (sysadm_t): kernel/LSM evidence since boot or since $1 (epoch seconds). usage: collect.sh OUTDIR [since-epoch]
O=${1:-/tmp/collect}; mkdir -p $O; SINCE=${2:-0}
dmesg > $O/dmesg.txt 2>&1
grep -E 'segfault|trap |general protection|BUG|WARNING|Oops|kfence|Call Trace|invalid opcode|lkrg|LKRG|hardened|stack-protector|FORTIFY|usercopy' $O/dmesg.txt | grep -v 'EXT4-fs' > $O/dmesg-interesting.txt
echo "dmesg lines: $(wc -l < $O/dmesg.txt)  segfault/trap: $(grep -cE 'segfault|trap ' $O/dmesg.txt)  warnings: $(grep -cE 'WARNING|BUG|Oops|Call Trace' $O/dmesg.txt)  lkrg: $(grep -ciE 'lkrg' $O/dmesg.txt)  kfence: $(grep -c kfence $O/dmesg.txt)"
ausearch -m AVC,USER_AVC -ts boot 2>/dev/null > $O/avc.raw
grep -oE 'denied +\{[^}]*\} for .*' $O/avc.raw | sed -E 's/pid=[0-9]+ //;s/ino=[0-9]+ //;s/comm="[^"]*"/comm=X/' | sort | uniq -c | sort -rn > $O/avc-summary.txt
echo "AVC total: $(grep -c 'type=AVC' $O/avc.raw)  distinct: $(wc -l < $O/avc-summary.txt)"
for f in /var/log/hardarch/alerts.jsonl; do [ -f $f ] && { echo "tetragon $f: $(wc -l < $f) lines"; tail -n 20 $f > $O/tetragon-tail.jsonl; }; done
journalctl -b -p warning --no-pager 2>/dev/null | tail -300 > $O/journal-warn.txt
journalctl -b --no-pager 2>/dev/null | grep -ciE 'Suppressed [0-9]+ messages|rate-limit' | sed 's/^/journald suppressed-lines: /'
uptime; free -m | sed -n 2,3p
