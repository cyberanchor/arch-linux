#!/bin/bash
# Network / stream tests, loopback only, inside the VM. As the unprivileged user (staff_t); liveness checks via sysadm.
# usage: net.sh OUTDIR
O=${1:-/mnt/s/res/net}; mkdir -p $O; N=${H:-/mnt/s/scripts}/netfuzz.py; export LC_ALL=C
L=$O/net.log; : > $L; say() { echo "$*" | tee -a $L; }
say "== listeners (ss -tulnH)"; ss -tulnH 2>&1 | tee $O/listeners.txt | tee -a $L
say "== unix sockets of interest"; ls -l /run/dbus/system_bus_socket /run/systemd/private /run/user/$(id -u)/bus 2>&1 | tee -a $L
lat() { python3 -I - "$@" <<'PY'
import socket,sys,time
h,p=sys.argv[1],int(sys.argv[2]); t=time.time()
try: s=socket.create_connection((h,p),3); s.close(); print("connect %s:%s ok %.1f ms"%(h,p,(time.time()-t)*1000))
except OSError as e: print("connect %s:%s FAILED %s"%(h,p,e))
PY
}
say "== monitoring ports as the unprivileged user (nft should block non-allowed uids)"
for p in 3000 3100 9090 9100 12345 8080 9080 9095; do lat 127.0.0.1 $p | tee -a $L; done
say "== TCP listeners: random streams (2000 conns each)"
for hp in $(ss -tlnH | awk '{print $4}' | grep -E '^(127\.|0\.0\.0\.0)' | sed 's/^0\.0\.0\.0/127.0.0.1/' | sort -u); do
  h=${hp%:*}; p=${hp##*:}; say "-- $h:$p"; timeout 300 python3 -I $N tcp $h $p --n 2000 --prefix banner 2>&1 | tee -a $L; timeout 300 python3 -I $N tcp $h $p --n 1000 --seed 2 2>&1 | tee -a $L
done
say "== UDP listeners: random packets"
for hp in $(ss -ulnH | awk '{print $4}' | grep -E '^(127\.|0\.0\.0\.0)' | sort -u); do
  h=${hp%:*}; p=${hp##*:}; [ "$h" = 0.0.0.0 ] && h=127.0.0.1; tpl=none; case $p in 53|5353|5300|853) tpl=dns;; 123|323) tpl=ntp;; esac
  say "-- udp $h:$p ($tpl)"; timeout 300 python3 -I $N udp $h $p --n 20000 --template $tpl 2>&1 | tee -a $L; timeout 300 python3 -I $N udp $h $p --n 5000 --template none --seed 3 2>&1 | tee -a $L
done
say "== sshd: slowloris-like half-open connections and pre-auth garbage"
timeout 300 python3 -I $N slow 127.0.0.1 22 --conns 300 --hold 30 2>&1 | tee -a $L
timeout 300 python3 -I $N tcp 127.0.0.1 22 --n 3000 --prefix banner --seed 5 2>&1 | tee -a $L
say "== D-Bus system bus: malformed messages after EXTERNAL auth"
timeout 300 python3 -I $N unix /run/dbus/system_bus_socket --n 3000 --dbus 2>&1 | tee -a $L
say "== throughput (loopback): iperf3 and socat"
(iperf3 -s -1 -B 127.0.0.1 -p 5201 >/dev/null 2>&1 &) ; sleep 1; iperf3 -c 127.0.0.1 -p 5201 -t 10 -P 1 2>&1 | tail -4 | tee -a $L
(iperf3 -s -1 -B 127.0.0.1 -p 5202 >/dev/null 2>&1 &) ; sleep 1; iperf3 -c 127.0.0.1 -p 5202 -t 10 -P 4 2>&1 | tail -4 | tee -a $L
(iperf3 -s -1 -B 127.0.0.1 -p 5203 >/dev/null 2>&1 &) ; sleep 1; iperf3 -c 127.0.0.1 -p 5203 -u -b 0 -t 8 2>&1 | tail -4 | tee -a $L
say "-- socat TCP pipe 1 GiB"
(socat TCP-LISTEN:5301,bind=127.0.0.1,reuseaddr - > /dev/null 2>&1 &); sleep 1; s=$(date +%s.%N); head -c 1073741824 /dev/zero | socat - TCP:127.0.0.1:5301; e=$(date +%s.%N); python3 -I -c "print('socat tcp 1GiB: %.2f s = %.0f MiB/s' % ($e-$s, 1024/($e-$s)))" | tee -a $L
say "-- socat unix socket 1 GiB"
rm -f /tmp/fz.sock; (socat UNIX-LISTEN:/tmp/fz.sock - > /dev/null 2>&1 &); sleep 1; s=$(date +%s.%N); head -c 1073741824 /dev/zero | socat - UNIX-CONNECT:/tmp/fz.sock; e=$(date +%s.%N); python3 -I -c "print('socat unix 1GiB: %.2f s = %.0f MiB/s' % ($e-$s, 1024/($e-$s)))" | tee -a $L
say "== many concurrent connections (echo server, 4000 sockets, 20 s)"
python3 -I - <<'PY' 2>&1 | tee -a $L
import socket, threading, time, resource, os
resource.setrlimit(resource.RLIMIT_NOFILE, resource.getrlimit(resource.RLIMIT_NOFILE))
srv = socket.socket(); srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); srv.bind(("127.0.0.1", 5401)); srv.listen(4096)
stop = False; acc = [0]
def serve():
    srv.settimeout(0.5); conns = []
    while not stop:
        try: c, _ = srv.accept(); acc[0] += 1; conns.append(c)
        except socket.timeout: pass
        except OSError: break
    for c in conns: c.close()
t = threading.Thread(target=serve); t.start()
cl = []; err = None; t0 = time.time()
try:
    for i in range(4000): cl.append(socket.create_connection(("127.0.0.1", 5401), 3))
except OSError as e: err = e
print("opened %d client sockets in %.1fs, stopped by %r, nofile limit=%s" % (len(cl), time.time() - t0, err, resource.getrlimit(resource.RLIMIT_NOFILE)))
time.sleep(5); stop = True; t.join()
for c in cl: c.close()
print("server accepted", acc[0])
PY
say "== service liveness afterwards (sysadm)"
for u in sshd dnscrypt-proxy chronyd dbus-broker NetworkManager auditd tetragon; do printf '%s: ' $u; echo 'Hq7-Rw2x!m' | sudo -S -p '' -r sysadm_r -t sysadm_t systemctl is-active $u 2>&1 | grep -v sudo.log | tr '\n' ' '; echo; done | tee -a $L
echo 'Hq7-Rw2x!m' | sudo -S -p '' -r sysadm_r -t sysadm_t sh -c 'journalctl -b --no-pager -p warning --since "-15min" | tail -40' 2>&1 | grep -v sudo.log > $O/journal-during.txt; wc -l $O/journal-during.txt | tee -a $L
say "net done"
