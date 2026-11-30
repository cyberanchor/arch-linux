#!/bin/bash
# Network / stream tests, loopback only, inside the VM. Run as the unprivileged user (staff_t); servers that need bind() are started
# as transient systemd units through sysadm (the staff domains may not bind TCP/UDP ports: SELinux, by design).
# usage: net.sh OUTDIR   (H = dir with netfuzz.py)
O=${1:-$HOME/netout}; H=${H:-$HOME/st}; mkdir -p $O; N=$H/netfuzz.py; export LC_ALL=C
L=$O/net.log; : > $L; say() { echo "$*" | tee -a $L; }
sd() { echo 'Hq7-Rw2x!m' | sudo -S -p '' -r sysadm_r -t sysadm_t "$@" 2>&1 | grep -v sudo.log; }
say "== listeners from /proc/net (ss needs netlink: denied for the user domain)"
python3 -I - <<'PY' | tee $O/listeners.txt | tee -a $L
import socket, struct
def hexip(h): return socket.inet_ntoa(struct.pack("<I", int(h, 16)))
for proto, f in (("tcp", "/proc/net/tcp"), ("udp", "/proc/net/udp")):
    for l in open(f).read().splitlines()[1:]:
        p = l.split(); ip, port = p[1].split(":"); st = p[3]
        if (proto == "tcp" and st == "0A") or (proto == "udp" and st == "07"): print(proto, hexip(ip), int(port, 16), "uid", p[7])
PY
say "== services (sysadm)"; for u in sshd dnscrypt-proxy chronyd dbus-broker NetworkManager auditd tetragon; do printf '%s: %s %s\n' $u "$(sd systemctl is-active $u | tr '\n' ' ')" "$(sd systemctl is-enabled $u | tr '\n' ' ')"; done | tee -a $L
say "== monitoring ports as the unprivileged user (nft should block non-allowed uids)"
python3 -I - <<'PY' | tee -a $L
import socket, time
for p in (3000, 3100, 9090, 9100, 6789, 12345, 8080, 9095):
    t = time.time()
    try: s = socket.create_connection(("127.0.0.1", p), 2); s.close(); print("tcp 127.0.0.1:%d CONNECT OK (%.1f ms)" % (p, (time.time() - t) * 1000))
    except OSError as e: print("tcp 127.0.0.1:%d %s" % (p, e))
PY
say "== TCP listeners: random streams (500 conns each)"
for hp in $(awk '$1=="tcp"&&($2=="127.0.0.1"||$2=="0.0.0.0"){print "127.0.0.1:"$3}' $O/listeners.txt | sort -u); do
  h=${hp%:*}; p=${hp##*:}; say "-- $h:$p"; timeout 240 python3 -I $N tcp $h $p --n 500 --prefix banner 2>&1 | tee -a $L; timeout 240 python3 -I $N tcp $h $p --n 500 --seed 2 2>&1 | tee -a $L
done
say "== UDP listeners: random packets"
for hp in $(awk '$1=="udp"&&($2=="127.0.0.1"||$2=="0.0.0.0"){print "127.0.0.1:"$3}' $O/listeners.txt | sort -u); do
  h=${hp%:*}; p=${hp##*:}; tpl=none; case $p in 53|5353|5300|853) tpl=dns;; 123|323) tpl=ntp;; esac
  say "-- udp $h:$p ($tpl)"; timeout 240 python3 -I $N udp $h $p --n 20000 --template $tpl 2>&1 | tee -a $L
done
say "== sshd (started temporarily through sysadm if it is stopped)"
WAS=$(sd systemctl is-active sshd | head -1); [ "$WAS" = active ] || sd systemctl start sshd; sleep 2; echo "sshd now: $(sd systemctl is-active sshd | head -1)" | tee -a $L
PORT=$(python3 -I -c "
for l in open('/proc/net/tcp').read().splitlines()[1:]:
    p=l.split()
    if p[3]=='0A' and int(p[1].split(':')[1],16)==22: print(22)")
if [ -n "$PORT" ]; then
  timeout 200 python3 -I $N slow 127.0.0.1 22 --conns 300 --hold 30 2>&1 | tee -a $L
  timeout 240 python3 -I $N tcp 127.0.0.1 22 --n 500 --prefix banner --seed 5 2>&1 | tee -a $L
else say "sshd does not listen on 127.0.0.1:22"; fi
[ "$WAS" = active ] || sd systemctl stop sshd
say "== D-Bus system bus: malformed messages after EXTERNAL auth"
timeout 300 python3 -I $N unix /run/dbus/system_bus_socket --n 3000 --dbus 2>&1 | tee -a $L
say "== throughput over loopback (servers as transient units through sysadm)"
sd systemd-run -q --unit=st-iperf1 iperf3 -s -1 -B 127.0.0.1 -p 5201 >/dev/null; sleep 2; iperf3 -c 127.0.0.1 -p 5201 -t 10 2>&1 | tail -4 | tee -a $L
sd systemd-run -q --unit=st-iperf2 iperf3 -s -1 -B 127.0.0.1 -p 5202 >/dev/null; sleep 2; iperf3 -c 127.0.0.1 -p 5202 -t 10 -P 4 2>&1 | tail -4 | tee -a $L
sd systemd-run -q --unit=st-iperf3 iperf3 -s -1 -B 127.0.0.1 -p 5203 >/dev/null; sleep 2; iperf3 -c 127.0.0.1 -p 5203 -u -b 0 -t 8 2>&1 | tail -4 | tee -a $L
sd systemd-run -q --unit=st-socat socat TCP-LISTEN:5301,bind=127.0.0.1,reuseaddr - >/dev/null; sleep 2
s=$(date +%s.%N); head -c 1073741824 /dev/zero | socat - TCP:127.0.0.1:5301; e=$(date +%s.%N); python3 -I -c "print('socat tcp 1GiB: %.2f s = %.0f MiB/s' % ($e-$s, 1024/($e-$s)))" | tee -a $L
sd systemctl stop st-socat st-iperf1 st-iperf2 st-iperf3 >/dev/null 2>&1
rm -f /tmp/fz.sock; (socat UNIX-LISTEN:/tmp/fz.sock - > /dev/null 2>&1 &); sleep 1; s=$(date +%s.%N); head -c 1073741824 /dev/zero | socat - UNIX-CONNECT:/tmp/fz.sock; e=$(date +%s.%N); python3 -I -c "print('socat unix 1GiB: %.2f s = %.0f MiB/s' % ($e-$s, 1024/($e-$s)))" | tee -a $L
say "== many concurrent connections: echo server as a unit, 4000 client sockets from the user"
cat > $O/echo.py <<'PY'
import socket, time
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); srv.bind(("127.0.0.1", 5401)); srv.listen(4096)
srv.settimeout(40); conns = []; t0 = time.time()
while time.time() - t0 < 40:
    try: conns.append(srv.accept()[0])
    except socket.timeout: break
print("accepted", len(conns))
PY
sd cp $O/echo.py /var/tmp/echo.py >/dev/null; sd systemd-run -q --unit=st-echo python3 -I /var/tmp/echo.py >/dev/null; sleep 2
python3 -I - <<'PY' 2>&1 | tee -a $L
import socket, time, resource
cl = []; err = None; t0 = time.time()
try:
    for i in range(4000): cl.append(socket.create_connection(("127.0.0.1", 5401), 3))
except OSError as e: err = e
print("opened %d client sockets in %.1fs, stopped by %r, nofile limit=%s" % (len(cl), time.time() - t0, err, resource.getrlimit(resource.RLIMIT_NOFILE)))
time.sleep(3)
for c in cl: c.close()
PY
sd systemctl stop st-echo >/dev/null 2>&1
say "== service liveness afterwards (sysadm)"
for u in sshd dnscrypt-proxy chronyd dbus-broker NetworkManager auditd tetragon; do printf '%s: %s\n' $u "$(sd systemctl is-active $u | tr '\n' ' ')"; done | tee -a $L
sd sh -c 'journalctl -b --no-pager -p warning --since "-15min" | tail -40' > $O/journal-during.txt; wc -l $O/journal-during.txt | tee -a $L
say "net done"
