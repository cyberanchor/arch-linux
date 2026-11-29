#!/usr/bin/python3 -I
"""Generate the Grafana dashboards (JSON) into overlay/rootfs/usr/share/hardarch/mon/dashboards.
Usage: tools/gen-mon-dashboards.py   (run from the repo root; the JSON files are committed)."""
import json, os

OUT = "overlay/rootfs/usr/share/hardarch/mon/dashboards"
LOKI = {"type": "loki", "uid": "loki"}
PROM = {"type": "prometheus", "uid": "prom"}
_id = [0]

def _p(typ, title, ds, exprs, x, y, w, h, **kw):
    _id[0] += 1
    targets = [dict(refId=chr(65 + i), expr=e if isinstance(e, str) else e[0], legendFormat=("" if isinstance(e, str) else e[1]),
                    datasource=ds, **kw.pop("target_extra", {})) for i, e in enumerate(exprs)]
    p = dict(id=_id[0], type=typ, title=title, datasource=ds, targets=targets, gridPos=dict(x=x, y=y, w=w, h=h))
    p.update(kw)
    return p

def logs(title, expr, x, y, w=24, h=10):
    return _p("logs", title, LOKI, [expr], x, y, w, h, options=dict(showTime=True, wrapLogMessage=True, sortOrder="Descending", enableLogDetails=True))

def lts(title, expr, x, y, w=12, h=8, unit="short", ds=LOKI, legend="", stack=False, qtype=None):
    ex = [(expr, legend)] if isinstance(expr, str) else expr
    p = _p("timeseries", title, ds, ex, x, y, w, h, fieldConfig=dict(defaults=dict(unit=unit, custom=dict(
        drawStyle="bars" if stack else "line", fillOpacity=40 if stack else 10, stacking=dict(mode="normal" if stack else "none"))), overrides=[]),
        options=dict(legend=dict(displayMode="list", placement="bottom")))
    return p

def stat(title, expr, x, y, w=6, h=4, unit="short", ds=LOKI, color="green", thr=None):
    steps = [dict(color=color, value=None)] + ([dict(color="red", value=thr)] if thr is not None else [])
    return _p("stat", title, ds, [expr], x, y, w, h, fieldConfig=dict(defaults=dict(unit=unit, thresholds=dict(mode="absolute", steps=steps)), overrides=[]),
              options=dict(reduceOptions=dict(calcs=["lastNotNull"]), colorMode="value"))

def table(title, expr, x, y, w=12, h=8, ds=LOKI):
    p = _p("table", title, ds, [expr], x, y, w, h, options=dict(showHeader=True))
    p["targets"][0]["queryType"] = "instant"; p["targets"][0]["instant"] = True
    p["transformations"] = [dict(id="labelsToFields", options={}), dict(id="merge", options={})]
    return p

def dash(uid, title, panels, tags=()):
    return dict(uid=uid, title=title, tags=["hardarch", *tags], timezone="browser", schemaVersion=39, version=1, editable=False,
                refresh="30s", time=dict(from_="now-6h", to="now"), panels=panels, templating=dict(list=[]), annotations=dict(list=[]))

def save(d):
    d["time"] = {"from": d["time"]["from_"], "to": d["time"]["to"]}
    os.makedirs(OUT, exist_ok=True)
    with open(f"{OUT}/{d['uid']}.json", "w") as f:
        json.dump(d, f, indent=1, sort_keys=True); f.write("\n")

I = "$__auto"      # LogQL range

# ---- alerts (the landing page)
alerts = dash("hardarch-alerts", "hardarch: alerts", [
    stat("critical (1h)", 'sum(count_over_time({source="alerts", severity="critical"}[1h])) or vector(0)', 0, 0, thr=1),
    stat("high (1h)", 'sum(count_over_time({source="alerts", severity="high"}[1h])) or vector(0)', 6, 0, color="yellow", thr=1),
    stat("medium (1h)", 'sum(count_over_time({source="alerts", severity="medium"}[1h])) or vector(0)', 12, 0),
    stat("Suricata alerts (1h)", 'sum(count_over_time({source="suricata", event_type="alert"}[1h])) or vector(0)', 18, 0, thr=1),
    lts("alerts by severity", f'sum by (severity) (count_over_time({{source="alerts"}}[{I}]))', 0, 4, legend="{{severity}}", stack=True),
    lts("alerts by source", f'sum by (alert_source) (count_over_time({{source="alerts"}}[{I}]))', 12, 4, legend="{{alert_source}}", stack=True),
    logs("alert feed (hardarch-alertd)", '{source="alerts"} | json | line_format "{{.severity}} [{{.source}}] {{.message}}"', 0, 12),
    logs("kill switch / LKRG / SELinux in the journal", '{source="journal"} |~ "KILL-|MON-OUT DROP|LKRG: (ALERT|FATAL|BLOCK)|avc:  denied|KILL SWITCH"', 0, 22, h=9),
    # imported detection content: Sigma rules (Loki ruler -> hardarch-ruler-bridge) and Tetragon library policies
    lts("Sigma alerts by rule", f'sum by (alert_source) (count_over_time({{source="alerts", alert_source=~"(sigma|loki):.+"}}[{I}]))', 0, 31, legend="{{alert_source}}", stack=True),
    lts("Tetragon library policy hits (hardarch-lib-*)", f'sum by (policy) (count_over_time({{source="tetragon", kind="process_kprobe", policy=~"hardarch-lib-.+"}}[{I}]))', 12, 31, legend="{{policy}}", stack=True),
    logs("Sigma alerts (process creation and journal rules)", '{source="alerts", alert_source=~"(sigma|loki):.+"} | json | line_format "{{.severity}} [{{.sigma_rule}}] {{.message}}"', 0, 39, h=9),
    logs("Tetragon library policy events", '{source="tetragon", kind="process_kprobe", policy=~"hardarch-lib-.+"} | json | line_format "{{.process_kprobe_policy_name}} {{.process_kprobe_function_name}} {{.process_kprobe_process_binary}} {{.process_kprobe_process_arguments}}"', 0, 48, h=9),
], ("alerts",))

# ---- tetragon
SEL = '{source="tetragon"}'
tetra = dash("hardarch-tetragon", "hardarch: Tetragon events", [
    lts("events by kind", f'sum by (kind) (count_over_time({SEL}[{I}]))', 0, 0, legend="{{kind}}", stack=True),
    lts("policy hits (kprobes)", f'sum by (policy) (count_over_time({{source="tetragon", kind="process_kprobe"}}[{I}]))', 12, 0, legend="{{policy}}", stack=True),
    table("top executed binaries", 'topk(15, sum by (binary) (count_over_time({source="tetragon", kind="process_exec"} | json binary="process_exec.process.binary" [$__range])))', 0, 8),
    table("top kprobe functions", 'topk(15, sum by (policy, function) (count_over_time({source="tetragon", kind="process_kprobe"} | json function="process_kprobe.function_name" [$__range])))', 12, 8),
    logs("process exec", '{source="tetragon", kind="process_exec"} | json | line_format "{{.process_exec_process_binary}} {{.process_exec_process_arguments}}  <- {{.process_exec_parent_binary}}"', 0, 16, h=9),
    logs("kprobe / policy events", '{source="tetragon", kind="process_kprobe"} | json | line_format "{{.process_kprobe_policy_name}} {{.process_kprobe_function_name}} {{.process_kprobe_process_binary}} {{.process_kprobe_process_arguments}}"', 0, 25, h=10),
], ("tetragon",))

# ---- bpf inventory
bpf = dash("hardarch-bpf", "hardarch: BPF inventory", [
    stat("loaded programs", 'max(max_over_time({source="bpf", kind="summary"} | json | unwrap progs [15m]))', 0, 0, w=6),
    stat("maps", 'max(max_over_time({source="bpf", kind="summary"} | json | unwrap maps [15m]))', 6, 0, w=6),
    lts("programs / maps over time", [('max(max_over_time({source="bpf", kind="summary"} | json | unwrap progs [10m]))', "programs"),
                                      ('max(max_over_time({source="bpf", kind="summary"} | json | unwrap maps [10m]))', "maps")], 12, 0, w=12, h=6),
    logs("programs of the last run", '{source="bpf", kind="prog"} | json | line_format "{{.id}} {{.type}} {{.name}} tag={{.tag}} loaded={{.loaded_at}} pids={{.pids}}"', 0, 6, h=12),
    logs("maps of the last run", '{source="bpf", kind="map"} | json | line_format "{{.id}} {{.type}} {{.name}} pids={{.pids}}"', 0, 18, h=8),
    logs("BPF load events (Tetragon hardarch-bpf-load)", '{source="tetragon", policy="hardarch-bpf-load"} | json | line_format "{{.process_kprobe_process_binary}} {{.process_kprobe_process_arguments}}"', 0, 26, h=8),
], ("bpf",))

# ---- auditd
AUD = '{source="audit"}'
audit = dash("hardarch-audit", "hardarch: auditd", [
    lts("records by type", f'sum by (type) (count_over_time({AUD} | regexp "type=(?P<type>[A-Z_]+)" [{I}]))', 0, 0, legend="{{type}}", stack=True),
    lts("hardarch audit keys", f'sum by (key) (count_over_time({AUD} | regexp "key=\\"(?P<key>[a-z_]+)\\"" [{I}]))', 12, 0, legend="{{key}}", stack=True),
    stat("SELinux denials (1h)", 'sum(count_over_time({source="audit"} |= "type=AVC" |= "denied" [1h])) or vector(0)', 0, 8, thr=50, color="green"),
    stat("failed logins/auth (1h)", 'sum(count_over_time({source="audit"} |~ "type=(USER_AUTH|USER_LOGIN)" |= "res=failed" [1h])) or vector(0)', 6, 8, thr=1),
    logs("watched keys (identity, sudoers, pam, modules, exec_tmp, mac_policy, boot ...)", AUD + ' |~ "key=\\"(identity|sudoers|pam|modules|exec_tmp|mac_policy|firewall|vpn|boot|audit_conf|tetragon|ptrace)\\""', 0, 12, h=10),
    logs("AVC denials", AUD + ' |= "type=AVC" |= "denied"', 0, 22, h=9),
    logs("sudo log", '{source="sudo"}', 0, 31, h=7),
], ("audit",))

# ---- suricata
SUR = '{source="suricata", event_type="alert"}'
suri = dash("hardarch-suricata", "hardarch: Suricata", [
    stat("alerts (1h)", f'sum(count_over_time({SUR}[1h])) or vector(0)', 0, 0, thr=1),
    stat("events (1h)", 'sum(count_over_time({source="suricata"}[1h])) or vector(0)', 6, 0),
    lts("events by type", f'sum by (event_type) (count_over_time({{source="suricata"}}[{I}]))', 12, 0, legend="{{event_type}}", stack=True, h=6),
    lts("alerts by signature", f'sum by (sig) (count_over_time({SUR} | json sig="alert.signature" [{I}]))', 0, 6, legend="{{sig}}", stack=True),
    lts("alerts by severity", f'sum by (sev) (count_over_time({SUR} | json sev="alert.severity" [{I}]))', 12, 6, legend="severity {{sev}}", stack=True),
    table("top sources", f'topk(15, sum by (src_ip, sig) (count_over_time({SUR} | json src_ip="src_ip", sig="alert.signature" [$__range])))', 0, 14),
    table("top destinations", f'topk(15, sum by (dest_ip, dest_port) (count_over_time({SUR} | json dest_ip="dest_ip", dest_port="dest_port" [$__range])))', 12, 14),
    logs("alerts", SUR + ' | json | line_format "[{{.alert_severity}}] {{.alert_signature}}  {{.src_ip}}:{{.src_port}} -> {{.dest_ip}}:{{.dest_port}} ({{.in_iface}})"', 0, 22, h=12),
], ("suricata",))

# ---- node
P = PROM
def pq(e, leg=""): return (e, leg)
node = dash("hardarch-node", "hardarch: node metrics", [
    stat("up", 'min(up)', 0, 0, w=4, ds=P, color="green"),
    stat("CPU busy", '100 - 100 * avg(rate(node_cpu_seconds_total{mode="idle"}[2m]))', 4, 0, w=5, unit="percent", ds=P, thr=90),
    stat("memory used", '100 * (1 - node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes)', 9, 0, w=5, unit="percent", ds=P, thr=90),
    stat("root fs used", '100 * (1 - node_filesystem_avail_bytes{mountpoint="/"} / node_filesystem_size_bytes{mountpoint="/"})', 14, 0, w=5, unit="percent", ds=P, thr=90),
    stat("conntrack entries", 'node_nf_conntrack_entries', 19, 0, w=5, ds=P),
    lts("CPU", [pq('100 * avg(rate(node_cpu_seconds_total{mode!="idle"}[2m])) by (mode)', "{{mode}}")], 0, 4, ds=P, unit="percent", stack=True),
    lts("memory", [pq("node_memory_MemTotal_bytes - node_memory_MemAvailable_bytes", "used"), pq("node_memory_MemAvailable_bytes", "available"), pq("node_memory_SwapTotal_bytes - node_memory_SwapFree_bytes", "swap used")], 12, 4, ds=P, unit="bytes"),
    lts("load", [pq("node_load1", "1m"), pq("node_load5", "5m"), pq("node_load15", "15m")], 0, 12, ds=P),
    lts("pressure (PSI, waiting share)", [pq("rate(node_pressure_cpu_waiting_seconds_total[2m])", "cpu"), pq("rate(node_pressure_memory_waiting_seconds_total[2m])", "memory"), pq("rate(node_pressure_io_waiting_seconds_total[2m])", "io")], 12, 12, ds=P, unit="percentunit"),
    lts("network (bytes/s)", [pq('rate(node_network_receive_bytes_total{device!~"lo|veth.*|podman.*"}[2m])', "rx {{device}}"), pq('-rate(node_network_transmit_bytes_total{device!~"lo|veth.*|podman.*"}[2m])', "tx {{device}}")], 0, 20, ds=P, unit="Bps"),
    lts("disk I/O (bytes/s)", [pq("rate(node_disk_read_bytes_total[2m])", "read {{device}}"), pq("-rate(node_disk_written_bytes_total[2m])", "write {{device}}")], 12, 20, ds=P, unit="Bps"),
    lts("temperatures", [pq("node_hwmon_temp_celsius", "{{chip}} {{sensor}}")], 0, 28, ds=P, unit="celsius"),
    lts("open file descriptors", [pq("node_filefd_allocated", "allocated")], 12, 28, ds=P),
], ("node",))

for d in (alerts, tetra, bpf, audit, suri, node):
    save(d)
print("wrote", OUT)
