#!/bin/bash
# Group 11: containers (podman, quadlets, monitoring stack)
. "$(dirname "$0")/lib.sh"
echo "== g11 containers"
m podman-version 'Version' podman version
IMGS=$(podman images --format '{{.Repository}}:{{.Tag}}' 2>&1); echo "$IMGS"
e podman-images-count 8 sh -c "podman images --format '{{.Repository}}' | wc -l"
for i in sing-box dnscrypt-proxy alloy grafana loki prometheus node-exporter suricata; do echo "$IMGS" | grep -q "$i" && pass "image-$i" || fail "image-$i" "not in store"; done
m podman-ps '.' podman ps -a --format '{{.Names}} {{.Status}}'
echo "-- quadlet units"
for u in dnscrypt-proxy sing-box hardarch-loki hardarch-prometheus hardarch-alloy hardarch-grafana hardarch-node-exporter hardarch-suricata hardarch-images; do printf 'INFO %-28s %s\n' $u "$(systemctl is-active $u 2>&1) / $(systemctl is-enabled $u 2>&1)"; done
for u in dnscrypt-proxy hardarch-loki hardarch-prometheus hardarch-alloy hardarch-grafana hardarch-node-exporter; do [ "$(systemctl is-active $u)" = active ] && pass "unit-$u-active" || fail "unit-$u-active" "$(systemctl is-active $u)"; done
t quadlet-generator sh -c '/usr/lib/systemd/system-generators/podman-system-generator --dryrun >/dev/null 2>&1'
echo "-- dnscrypt-proxy"
m dnscrypt-listen '127.0.0.1:(53|5353)' ss -ulnp
echo "-- monitoring stack health"
m loki-ready 'ready' curl -s -m 5 http://127.0.0.1:3100/ready
m prometheus-ready 'Ready|Healthy' curl -s -m 5 http://127.0.0.1:9090/-/ready
m grafana-socket-health '"database": *"ok"' curl -s -m 5 --unix-socket /run/hardarch-mon/grafana.sock http://localhost/api/health
m prom-targets-up 'up' sh -c 'curl -s -m 5 http://127.0.0.1:9090/api/v1/targets | python3 -I -c "import sys,json;[print(t[\"labels\"][\"job\"],t[\"health\"]) for t in json.load(sys.stdin)[\"data\"][\"activeTargets\"]]"'
nf prom-no-down sh -c 'curl -s -m 5 http://127.0.0.1:9090/api/v1/targets | grep -q "\"health\":\"down\""'
m node-exporter-metrics 'node_cpu_seconds_total' curl -s -m 5 http://127.0.0.1:9100/metrics
nf non-loopback-listeners sh -c "ss -Htulnp | grep -E 'loki|prometheus|alloy|grafana|node_exporter' | grep -vE '127\\.0\\.0\\.1:|\\[::1\\]'"
echo "-- Alloy gids vs group database (KI-DET-001)"
getent group systemd-journal hmon-read hmon-view
for n in hardarch-alloy; do podman inspect $n --format 'GroupAdd={{.HostConfig.GroupAdd}} User={{.Config.User}}' 2>&1; done
grep -nE 'GroupAdd|User=' /etc/containers/systemd/hardarch-alloy.container
JG=$(getent group systemd-journal | cut -d: -f3); HR=$(getent group hmon-read | cut -d: -f3)
GA=$(podman inspect hardarch-alloy --format '{{.HostConfig.GroupAdd}}' 2>/dev/null)
echo "$GA" | grep -qw "$JG" && echo "$GA" | grep -qw "$HR" && pass alloy-groupadd-matches-host "journal=$JG hmon-read=$HR" || fail alloy-groupadd-matches-host "GroupAdd=[$GA] but systemd-journal=$JG hmon-read=$HR"
echo "-- Loki has fresh data? (journal + tetragon)"
NOW=$(date +%s); for q in '{source="journal"}' '{source="tetragon"}' '{job=~".+"}'; do c=$(curl -s -m 15 -G http://127.0.0.1:3100/loki/api/v1/query_range --data-urlencode "query=$q" --data-urlencode "start=$(( (NOW-300)))000000000" --data-urlencode "end=${NOW}000000000" --data-urlencode "limit=5000" | python3 -I -c 'import sys,json
try:
  d=json.load(sys.stdin); print(sum(len(s["values"]) for s in d["data"]["result"]))
except Exception as e: print("ERR",e)'); echo "INFO loki $q last5min lines: $c"; [ "$c" -gt 0 ] 2>/dev/null && pass "loki-has-$(echo $q | tr -dc a-z)" || fail "loki-has-$(echo $q | tr -dc a-z)" "count=$c"; done
m loki-labels 'source' curl -s -m 5 http://127.0.0.1:3100/loki/api/v1/labels
echo "-- process labels / hardening of containers"
podman ps --format '{{.Names}}' | while read c; do echo "INFO $c: $(podman inspect $c --format 'priv={{.HostConfig.Privileged}} ro={{.HostConfig.ReadonlyRootfs}} secopt={{.HostConfig.SecurityOpt}} caps_drop={{.HostConfig.CapDrop}}' 2>&1 | cut -c1-200)"; done
echo "-- run sing-box image with a local socks inbound only"
mkdir -p /root/fc-sb; cat > /root/fc-sb/c.json <<'J'
{"log":{"level":"warn"},"inbounds":[{"type":"socks","tag":"in","listen":"127.0.0.1","listen_port":18080}],"outbounds":[{"type":"direct","tag":"direct"}],"route":{"final":"direct"}}
J
mkdir -p /root/fc-web; echo via-socks > /root/fc-web/index.html
(cd /root/fc-web && python3 -m http.server 18801 --bind 127.0.0.1 >/dev/null 2>&1 & echo $! > /root/fc-web/pid); sleep 1
SB=$(podman images --format '{{.Repository}}:{{.Tag}}' | grep sing-box | head -1)
if [ -n "$SB" ]; then
  podman rm -f fcsb >/dev/null 2>&1
  TMO=60 s sing-box-check "podman run --rm -v /root/fc-sb/c.json:/c.json:ro,Z $SB check -c /c.json"
  TMO=90 s sing-box-run-bg "podman run -d --name fcsb --network host -v /root/fc-sb/c.json:/c.json:ro,Z $SB run -c /c.json"
  sleep 4; podman ps --format '{{.Names}} {{.Status}}' | grep fcsb
  e socks-curl via-socks curl -s -m 8 --socks5-hostname 127.0.0.1:18080 http://127.0.0.1:18801/index.html
  podman logs fcsb 2>&1 | tail -3; podman rm -f fcsb >/dev/null 2>&1
else skip sing-box-run "no image"; fi
kill $(cat /root/fc-web/pid) 2>/dev/null; rm -rf /root/fc-sb /root/fc-web
echo "-- rootless podman for the desktop user"
su -s /bin/bash tester -c 'podman info --format "{{.Host.Security.Rootless}}" 2>&1' | head -2
echo "-- LibreWolf container wrapper"
ls -l /usr/lib/hardarch/browser-run /usr/bin/hardarch-browser* /usr/bin/librewolf* 2>&1 | head; podman images --format '{{.Repository}}' | grep -i librewolf || echo "INFO librewolf image: none in store (8 stack images only)"
fin
