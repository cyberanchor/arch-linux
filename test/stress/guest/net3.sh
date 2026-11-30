#!/bin/bash
# Stream tests with socat/bash only (Tetragon policy 50-reverse-shell kills python on tcp_connect, so python clients are useless).
# Run as the unprivileged user. usage: net3.sh OUTDIR
O=${1:-$HOME/net3out}; mkdir -p $O; L=$O/net3.log; : > $L; say() { echo "$*" | tee -a $L; }
sd() { echo 'Hq7-Rw2x!m' | sudo -S -p '' -r sysadm_r -t sysadm_t "$@" 2>&1 | grep -v sudo.log; }
say "== listeners (/proc/net)"; awk 'NR>1 && $4=="0A"{print "tcp",$2,"uid",$8}' /proc/net/tcp | tee -a $L; awk 'NR>1 && $4=="07"{print "udp",$2,"uid",$8}' /proc/net/udp | tee -a $L
say "== monitoring ports as the unprivileged user"
for p in 3000 3100 9090 9100 6789 12345 8080 9095 22 53 123 323; do
  if timeout 3 socat -u /dev/null TCP:127.0.0.1:$p,connect-timeout=2 2>/dev/null; then echo "tcp $p: CONNECT OK"; else echo "tcp $p: refused/blocked rc=$?"; fi
done | tee -a $L
say "== sshd start (sysadm)"; sd systemctl start sshd; sleep 2; sd systemctl is-active sshd | tee -a $L
for p in 22 9100 6789; do
  say "== random streams -> 127.0.0.1:$p (300 connections, 1..4000 random bytes)"
  ok=0; err=0; for i in $(seq 300); do head -c $((RANDOM % 4000 + 1)) /dev/urandom | timeout 3 socat -t0.2 - TCP:127.0.0.1:$p,connect-timeout=2 >/dev/null 2>&1 && ok=$((ok+1)) || err=$((err+1)); done; say "p$p ok=$ok err=$err"
done
say "== sshd banner before/after the garbage"; timeout 5 socat - TCP:127.0.0.1:22,connect-timeout=2 </dev/null 2>&1 | head -c 60 | tee -a $L; echo | tee -a $L
say "== slowloris-like: 250 half-open connections to sshd held 25 s"
for i in $(seq 250); do ( (sleep 25) | timeout 30 socat - TCP:127.0.0.1:22,connect-timeout=2 >/dev/null 2>&1 ) & done; sleep 8
say "banner while 250 are open: $(timeout 5 socat - TCP:127.0.0.1:22,connect-timeout=3 </dev/null 2>&1 | head -c 40)"
say "open sockets to :22 (proc): $(awk 'NR>1 && $3 ~ /:0016$/ && $4=="01"' /proc/net/tcp | wc -l)"; wait
sleep 2; say "banner after: $(timeout 5 socat - TCP:127.0.0.1:22,connect-timeout=3 </dev/null 2>&1 | head -c 40)"
say "== many concurrent connections (bash /dev/tcp to node-exporter 9100, up to 4000)"
bash -c 'n=0; for i in $(seq 4000); do exec {fd}<>/dev/tcp/127.0.0.1/9100 2>/dev/null || break; n=$((n+1)); done; echo "opened $n sockets; nofile=$(ulimit -n)"' 2>&1 | tee -a $L
say "== UDP random to chrony/dns ports"
for p in 323 123 53; do for i in $(seq 200); do head -c $((RANDOM % 600 + 1)) /dev/urandom | timeout 1 socat -u - UDP:127.0.0.1:$p 2>/dev/null; done; say "udp $p: 200 packets sent"; done
sd systemctl stop sshd >/dev/null
say "== liveness"; for u in sshd dnscrypt-proxy chronyd dbus-broker NetworkManager auditd tetragon; do printf '%s: %s\n' $u "$(sd systemctl is-active $u | tr '\n' ' ')"; done | tee -a $L
sd sh -c 'grep -c . /var/log/hardarch/alerts.jsonl; tail -n 4000 /var/log/hardarch/alerts.jsonl | grep -oE "\"policy_name\":\"[^\"]*\"|\"policy\":\"[^\"]*\"" | sort | uniq -c | sort -rn | head -8' | tee -a $L
say "net3 done"
