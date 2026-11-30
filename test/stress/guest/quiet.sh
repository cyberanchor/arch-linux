#!/bin/bash
# guest, root: stop the runtime security/monitoring stack so the perf run isolates the compiler-flag cost from the stack cost.
# (Tetragon, monitoring containers, auditd; SELinux stays enforcing, LKRG stays loaded - those are kernel-side.)
for u in tetragon hardarch-alertd hardarch-ruler-bridge hardarch-images; do systemctl stop $u 2>&1 | head -1; done
for u in $(systemctl list-units --no-legend --type=service | awk '{print $1}' | grep -E 'grafana|loki|prometheus|alloy|node-exporter|suricata|hardarch-.*(alert|ruler|mon)'); do systemctl stop $u 2>&1 | head -1; done
podman ps -q 2>/dev/null | xargs -r podman stop -t 5 2>&1 | tail -1
auditctl -e 0 2>&1 | tail -1; systemctl stop auditd 2>&1 | head -1
echo "quiet: tetragon=$(systemctl is-active tetragon) auditd=$(systemctl is-active auditd) containers=$(podman ps -q 2>/dev/null | wc -l) audit_enabled=$(auditctl -s 2>/dev/null | awk '/^enabled/{print $2}') bpf_progs=$(ls /sys/fs/bpf 2>/dev/null | wc -l)"
sleep 5; uptime
