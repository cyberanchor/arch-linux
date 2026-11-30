#!/bin/bash
# live-full-test.sh — maximum in-guest test for a disposable hardarch image.
# Runs as root inside the VM; writes results to /var/log/livetest and powers off.
# Test-only: no product changes.
OUT=/var/log/livetest
UPW='Hq7-Rw2x!m'
mkdir -p "$OUT"/{smoke,gui,containers,logs}
log(){ echo "[$(date +%T)] $*" | tee -a "$OUT/run.log"; }
have(){ command -v "$1" >/dev/null 2>&1; }
as_tester_sudo(){ runuser -u tester -- bash -c "printf '%s\n' '$UPW' | sudo -S -p '' $1" 2>&1; }

exec 9>&1
log "start $(date -u +%FT%TZ) kernel=$(uname -r)"
cat /proc/cmdline > "$OUT/cmdline.txt"
getenforce > "$OUT/getenforce.txt" 2>&1
id -Z > "$OUT/root-context.txt" 2>&1

# ---------- wait for desktop and image loader ----------
for i in $(seq 1 60); do systemctl is-active -q graphical.target && break; sleep 2; done
for i in $(seq 1 120); do
  n=$(podman images --format '{{.Repository}}' 2>/dev/null | grep -c hardarch || true)
  [ "${n:-0}" -ge 7 ] && break
  sleep 2
done
log "desktop=$(systemctl is-active graphical.target) images=$(podman images --format '{{.Repository}}' 2>/dev/null | grep -c hardarch || true)"

# ---------- package / fs inventory ----------
pacman -Q > "$OUT/packages.txt" 2>&1
pacman -Qkk > "$OUT/pacman-qkk.txt" 2>&1; echo "qkk_rc=$?" >> "$OUT/pacman-qkk.txt"
find /usr/bin /usr/sbin /usr/libexec /usr/local/bin /usr/local/sbin -maxdepth 1 -type f -perm -111 2>/dev/null | sort > "$OUT/executables.txt"
find /usr -xdev -type f \( -perm -4000 -o -perm -2000 \) 2>/dev/null | sort > "$OUT/suid.txt"
getcap -r /usr 2>/dev/null | sort > "$OUT/caps.txt"
for m in / /usr /boot /tmp /dev/shm /proc; do printf "%s: " "$m"; findmnt -no TARGET,FSTYPE,OPTIONS -T "$m" 2>&1; done > "$OUT/mounts.txt"
df -h > "$OUT/df.txt" 2>&1

# ---------- all ELF binaries ----------
log "smoke-binaries: start"
OUT="$OUT/smoke" JOBS=8 TMO=4 W=/var/tmp/livetest-smoke \
  /usr/local/bin/smoke-binaries.sh all > "$OUT/smoke-run.log" 2>&1
log "smoke-binaries: done rc=$?"

# ---------- services ----------
systemctl --failed --no-legend > "$OUT/failed-units.txt" 2>&1
systemctl list-unit-files --state=enabled --no-legend 2>/dev/null | awk '{print $1}' > "$OUT/enabled-units.txt"
: > "$OUT/services.tsv"
while read -r u; do
  [ -z "$u" ] && continue
  printf '%s\t%s\n' "$u" "$(systemctl is-active "$u" 2>&1)" >> "$OUT/services.tsv"
done < "$OUT/enabled-units.txt"
systemctl list-timers --all --no-legend > "$OUT/timers.txt" 2>&1
systemd-analyze > "$OUT/boot-time.txt" 2>&1
systemd-analyze security --no-pager > "$OUT/security.txt" 2>&1

# ---------- desktop / GUI apps ----------
log "gui apps: start"
loginctl list-sessions --no-legend > "$OUT/loginctl.txt" 2>&1
ps -eo user,label,comm --sort=comm > "$OUT/processes.txt" 2>&1
for p in Xorg lightdm xfce4-session xfwm4 xfce4-panel xfdesktop Thunar; do
  pgrep -x "$p" >/dev/null 2>&1 && echo "$p running" || echo "$p NOT-RUNNING"
done > "$OUT/desktop-procs.txt"
: > "$OUT/gui.tsv"
grep -h '^Exec=' /usr/share/applications/*.desktop 2>/dev/null | sed 's/^Exec=//' | sort -u > "$OUT/gui-commands.txt"
while IFS= read -r cmd; do
  [ -z "$cmd" ] && continue
  case "$cmd" in
    *logout*|*shutdown*|*reboot*|*poweroff*|*suspend*|*hibernate*|*lock*|*screensaver*|*systemctl*|*loginctl*|*pkexec*|*sudo*|*"sh -c"*) continue;;
  esac
  c=$(printf '%s' "$cmd" | sed -E 's/%[a-zA-Z]//g; s/[[:space:]]+$//')
  [ -z "$c" ] && continue
  timeout 8 runuser -u tester -- env DISPLAY=:0 XAUTHORITY=/home/tester/.Xauthority \
    HOME=/home/tester USER=tester LOGNAME=tester \
    DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus \
    sh -c "$c" >/dev/null 2>>"$OUT/gui/stderr.log"
  rc=$?
  case $rc in
    0|124) f=OK;; 132) f=SIGILL;; 134) f=SIGABRT;; 135) f=SIGBUS;; 136) f=SIGFPE;; 139) f=SIGSEGV;; 127) f=MISSING;; *) f=RC$rc;;
  esac
  printf '%s\t%s\t%s\n' "$c" "$rc" "$f" >> "$OUT/gui.tsv"
done < "$OUT/gui-commands.txt"
log "gui apps: done $(wc -l < "$OUT/gui.tsv")"

# ---------- containers ----------
log "containers: start"
podman images --format '{{.Repository}}:{{.Tag}}' > "$OUT/containers/images.txt" 2>&1
: > "$OUT/containers/run.tsv"
while IFS= read -r img; do
  [ -z "$img" ] && continue
  f="$OUT/containers/$(printf '%s' "$img" | tr '/:' '__').log"
  timeout 10 podman run --rm --network none --memory 512m --pids-limit 128 "$img" --help >"$f" 2>&1
  rc=$?
  printf '%s\t%s\n' "$img" "$rc" >> "$OUT/containers/run.tsv"
done < "$OUT/containers/images.txt"
systemctl show hardarch-images -p ActiveState,SubState,Result,NRestarts,ExecMainStatus > "$OUT/containers/hardarch-images.txt" 2>&1
podman ps -a --format '{{.Names}} {{.Status}}' > "$OUT/containers/ps.txt" 2>&1
log "containers: done $(wc -l < "$OUT/containers/run.tsv")"

# ---------- network / security / status ----------
nft list tables > "$OUT/network-tables.txt" 2>&1
nft list ruleset > "$OUT/network-ruleset.txt" 2>&1
ss -Htulpn > "$OUT/sockets.txt" 2>&1
ip -br addr > "$OUT/ip-addr.txt" 2>&1
ip route > "$OUT/ip-route.txt" 2>&1
curl -sS --max-time 3 -o /dev/null http://1.1.1.1 >/dev/null 2>&1; echo "curl_1.1.1.1_rc=$?" >> "$OUT/network.txt"
getent hosts example.com > "$OUT/dns.txt" 2>&1; echo "getent_rc=$?" >> "$OUT/dns.txt"
getenforce > "$OUT/security.txt" 2>&1
sestatus >> "$OUT/security.txt" 2>&1
id -Z >> "$OUT/security.txt" 2>&1
auditctl -s > "$OUT/audit.txt" 2>&1
ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep -c 'avc:' > "$OUT/avc-count.txt" 2>&1
ausearch -m AVC,USER_AVC -ts boot 2>/dev/null | grep -oE 'scontext=[^ ]+ tcontext=[^ ]+ tclass=[^ ]+' | sort | uniq -c | sort -rn | head -40 > "$OUT/avc-top.txt" 2>&1
sysctl -a 2>/dev/null > "$OUT/sysctl-all.txt"
hardarch-status > "$OUT/status-root.txt" 2>&1
as_tester_sudo "hardarch-status" > "$OUT/status-sudo.txt" 2>&1
as_tester_sudo "nft list table inet hardarch; echo nft_rc=\$?" > "$OUT/nft-sudo.txt" 2>&1
as_tester_sudo "id -Z; getenforce" > "$OUT/sudo-context.txt" 2>&1
runuser -u tester -- cat /proc/sys/vm/mmap_min_addr > "$OUT/tester-mmap.txt" 2>&1; echo "rc=$?" >> "$OUT/tester-mmap.txt"
timeout 15 tetra --server-address unix:///run/tetragon/tetragon.sock tracingpolicy list > "$OUT/tetragon-policies.txt" 2>&1
hardarch-killswitch status > "$OUT/killswitch.txt" 2>&1
timeout 20 virsh -c qemu:///system list --all > "$OUT/virsh.txt" 2>&1
timeout 20 virsh -c qemu:///system net-list --all >> "$OUT/virsh.txt" 2>&1
command -v hardarch-vm >/dev/null 2>&1 && hardarch-vm --help > "$OUT/hardarch-vm.txt" 2>&1 || echo MISSING > "$OUT/hardarch-vm.txt"

# ---------- logs ----------
journalctl -b -p err --no-pager -q > "$OUT/journal-err.txt" 2>&1
dmesg > "$OUT/dmesg.txt" 2>&1
coredumpctl list > "$OUT/coredumps.txt" 2>&1

# ---------- report ----------
{
  echo "# Live full test"
  echo
  echo "- date: $(date -u +%FT%TZ)"
  echo "- kernel: $(uname -r)"
  echo "- cmdline: $(cat /proc/cmdline)"
  echo "- packages: $(wc -l < "$OUT/packages.txt")"
  echo "- executables: $(wc -l < "$OUT/executables.txt")"
  echo
  echo "## Smoke"
  tail -n 12 "$OUT/smoke/summary.txt" 2>/dev/null
  echo "flagged: $(wc -l < "$OUT/smoke/flagged.txt" 2>/dev/null || echo 0)"
  echo
  echo "## pacman -Qkk"
  echo "rc: $(tail -1 "$OUT/pacman-qkk.txt")"
  echo "warning/error lines: $(grep -cE 'warning:|error:' "$OUT/pacman-qkk.txt" 2>/dev/null || echo 0)"
  echo
  echo "## services"
  echo "failed: $(wc -l < "$OUT/failed-units.txt")"
  echo "enabled: $(wc -l < "$OUT/enabled-units.txt")"
  echo "not active:"; awk -F'\t' '$2!="active"{print "  "$1" "$2}' "$OUT/services.tsv" | head -60
  echo
  echo "## GUI"
  echo "commands: $(wc -l < "$OUT/gui.tsv")"
  echo "non-OK:"; awk -F'\t' '$3!="OK"{print "  "$3" "$2" "$1}' "$OUT/gui.tsv" | head -40
  echo
  echo "## containers"
  cat "$OUT/containers/run.tsv"
  echo
  echo "## network"
  echo "tables:"; cat "$OUT/network-tables.txt"
  echo "sockets non-local:"; awk '$5 !~ /^127\./ && $5 !~ /^\[::1\]/ {print}' "$OUT/sockets.txt" | head -20
  cat "$OUT/network.txt" "$OUT/dns.txt"
  echo
  echo "## SELinux/audit"
  cat "$OUT/security.txt"
  echo "AVC count: $(cat "$OUT/avc-count.txt")"
  head -20 "$OUT/avc-top.txt"
  echo
  echo "## status"
  echo "-- root"; head -40 "$OUT/status-root.txt"
  echo "-- sudo"; head -40 "$OUT/status-sudo.txt"
  echo
  echo "## desktop"
  cat "$OUT/desktop-procs.txt"
  echo
  echo "## errors"
  echo "journal-err lines: $(wc -l < "$OUT/journal-err.txt")"
  tail -20 "$OUT/journal-err.txt"
  echo "dmesg WARN/BUG: $(grep -cE 'WARNING:|BUG:|Oops|Kernel panic' "$OUT/dmesg.txt")"
  grep -E 'WARNING:|BUG:|Oops|Kernel panic' "$OUT/dmesg.txt" | head -10
} > "$OUT/report.md" 2>&1

log "report written; running sysimg-selftest"
sync
# The stock selftest covers monitoring/Tetragon/desktop and powers off at the end.
/usr/local/bin/sysimg-selftest
systemctl poweroff -f
