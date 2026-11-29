#!/bin/bash
# detect-selftest.sh [seconds-to-wait-for-Sigma, default 150]
# Run as root INSIDE the hardarch test image (after the desktop is up). Harmless simulations of attacker
# behaviour; each one must produce its alert in /var/log/hardarch/alerts.jsonl. Everything created is removed.
# Part 1 prints alerts of the NEW detection set that already exist (normal boot/session: must be empty).
# Part 2 prints the detection matrix. Exit code 1 if any simulation was not detected.
[ "$(id -u)" = 0 ] || { echo "run as root" >&2; exit 2; }
FEED=/var/log/hardarch/alerts.jsonl; WAIT=${1:-150}
T=$(mktemp -d /var/tmp/detect-selftest.XXXXXX); : > $T/cases
trap 'rm -rf $T /etc/sudoers.d/zz-detect-selftest /etc/cron.d/zz-detect-selftest /etc/systemd/system/zz-detect-selftest.* /tmp/zz-detect-*' EXIT

echo "=== part 1: alerts of the new detection set before the simulations (normal session; expect none)"
python3 -I - "$FEED" <<'PY'
import json, sys, collections
c = collections.Counter(); ex = {}
for ln in open(sys.argv[1]):
    try: a = json.loads(ln)
    except ValueError: continue
    s = a.get("source", "")
    if s.startswith(("sigma:", "loki:")) or s.startswith("tetragon:hardarch-lib-") or s == "tetragon:hardarch-ptrace-modules":
        c[s] += 1; ex.setdefault(s, a.get("message", "")[:150])
for s, n in c.most_common(): print("%5d %s  e.g. %s" % (n, s, ex[s]))
print("total: %d" % sum(c.values()))
PY

sim() { # name  alert-regex(source+message)  function
  echo "$(date +%s) $1" >> $T/starts; printf '%s\t%s\n' "$1" "$2" >> $T/cases
  ( "$3" ) >/dev/null 2>&1 </dev/null; sleep 1   # subshell: own pid per simulation (hardarch-alertd de-duplicates by pid+text)
}
py() { python3 -I -c "$1"; }
# --- Tetragon policies (ours and imported) --------------------------------------------------------------
s_sudoers()  { printf '# detect-selftest\n' >> /etc/sudoers.d/zz-detect-selftest; rm -f /etc/sudoers.d/zz-detect-selftest; }
s_cron()     { printf '# detect-selftest\n' > /etc/cron.d/zz-detect-selftest; rm -f /etc/cron.d/zz-detect-selftest; }
s_timer()    { mkdir -p $T/u; printf '[Timer]\nOnBootSec=1h\n' > $T/u/zz-detect.timer; }
s_revshell() { bash -c 'exec 3<>/dev/tcp/127.0.0.1/9'; }
s_shm()      { for d in /home /dev/shm; do cp /usr/bin/true $d/zz-detect-true; $d/zz-detect-true; rm -f $d/zz-detect-true; done; }  # /dev/shm is noexec: the mount stops it (audit exec_tmp); /home is where policy 10 acts
s_memfd()    { py 'import os; fd=os.memfd_create("zz"); os.write(fd,open("/usr/bin/true","rb").read()); os.execv("/proc/self/fd/%d"%fd,["zz"])'; }
s_shadow()   { cat /etc/shadow; }
s_ptrace()   { sleep 20 & p=$!; py "import ctypes,time; l=ctypes.CDLL(None,use_errno=True); l.ptrace(16,$p,0,0); time.sleep(0.5); l.ptrace(17,$p,0,0)"; kill $p; }
s_suid()     { cp /usr/bin/true /tmp/zz-detect-suid; chmod u+s /tmp/zz-detect-suid; rm -f /tmp/zz-detect-suid; }
s_unshare()  { unshare -m bash -c 'echo x >> /etc/sudoers.d/zz-detect-selftest'; rm -f /etc/sudoers.d/zz-detect-selftest; }
s_insmod()   { insmod "$(find /usr/lib/modules -name 'vfat.ko*' | head -1)"; }
s_secret()   { mkdir -p /var/tmp/zz-detect-k; ssh-keygen -q -t ed25519 -N '' -f /var/tmp/zz-detect-k/id_ed25519; cat /var/tmp/zz-detect-k/id_ed25519; rm -rf /var/tmp/zz-detect-k; }
s_authkeys() { mkdir -p /var/tmp/zz-detect-k/.ssh; echo '# x' > /var/tmp/zz-detect-k/.ssh/authorized_keys; rm -rf /var/tmp/zz-detect-k; }
s_vmwrite()  { py 'import ctypes,os; l=ctypes.CDLL(None); l.syscall(311,os.getpid(),0,0,0,0,0)'; }
s_poke()     { py 'import ctypes; ctypes.CDLL(None).ptrace(5,1,0,0)'; }
s_symlink()  { ln -s /etc/shadow /tmp/zz-detect-link; rm -f /tmp/zz-detect-link; }
s_setuid0()  { setpriv --reuid=nobody --regid=nobody --clear-groups python3 -I -c 'import os; os.setuid(0)'; }
s_bpf()      { py 'import ctypes; ctypes.CDLL(None).syscall(321,28,ctypes.create_string_buffer(128),128)'; }
s_mount()    { py 'import ctypes; ctypes.CDLL(None).mount(b"none",b"/nonexistent-zz-detect",b"tmpfs",0,None)'; }
s_memfdc()   { perl -e 'my $n="zz"; syscall(319, $n, 0)'; }
s_listen()   { py 'import socket; s=socket.socket(); s.bind(("127.0.0.1",0)); s.listen(1)'; }
s_logtamper(){ echo '{}' >> /var/log/tetragon/tetragon.log; }
s_sysctl()   { echo "$(cat /proc/sys/vm/mmap_min_addr)" > /proc/sys/vm/mmap_min_addr; }
s_selinux()  { echo "$(cat /sys/fs/selinux/enforce)" > /sys/fs/selinux/enforce; }
s_modreq()   { py 'import socket; socket.socket(9,1)'; }
s_exploit()  { py 'import ctypes; l=ctypes.CDLL(None); l.syscall(304,-1,0,0); l.syscall(323,0)'; }
s_kexec()    { py 'import ctypes; ctypes.CDLL(None).syscall(246,0,0,0,0)'; }
# --- Sigma (process_exec events, evaluated by the Loki ruler) ------------------------------------------------
x_pty()      { python3 -I -c 'import pty; pty.spawn("/usr/bin/true")'; }
x_find()     { cd /var/tmp && find . -maxdepth 0 -exec /bin/sh -c true \; ; }
x_awk()      { awk 'BEGIN {system("/bin/sh -c true")}'; }
x_chattr()   { : > $T/f; chattr -i $T/f; }
x_auditctl() { auditctl -D; }
x_mask()     { systemctl mask suspend.target; }

sim "sudoers.d append"            'tetragon:hardarch-system-writes|audit:sudoers'   s_sudoers
sim "cron.d persistence"          'tetragon:hardarch-lib-persistence-writes'        s_cron
sim "systemd timer persistence"   'tetragon:hardarch-lib-persistence-writes'        s_timer
sim "authorized_keys write"       'tetragon:hardarch-lib-persistence-writes'        s_authkeys
sim "reverse shell (bash /dev/tcp)" 'tetragon:hardarch-reverse-shell'               s_revshell
sim "memfd_create by perl"        'tetragon:hardarch-lib-memfd-create'              s_memfdc
sim "bind/listen by interpreter"  'tetragon:hardarch-lib-listen-interpreters'       s_listen
sim "exec from /home, /dev/shm"   'tetragon:hardarch-exec-from-writable|audit:exec_tmp' s_shm
sim "memfd exec (python)"         'tetragon:hardarch-fileless-exec|loki:HardarchFilelessExec' s_memfd
sim "read /etc/shadow (cat)"      'tetragon:hardarch-credential-files'              s_shadow
sim "ptrace attach"               'tetragon:hardarch-ptrace-modules'                s_ptrace
sim "ptrace POKEDATA"             'tetragon:hardarch-lib-process-memory'            s_poke
sim "process_vm_writev"           'tetragon:hardarch-lib-process-memory'            s_vmwrite
sim "chmod u+s in /tmp"           'tetragon:hardarch-lib-setuid-bit'                s_suid
sim "setuid(0) by python"         'tetragon:hardarch-lib-setuid-root'               s_setuid0
sim "unshare -m + write"          'tetragon:hardarch-lib-(namespace|mount)-ops'     s_unshare
sim "mount() by python"           'tetragon:hardarch-lib-mount-ops'                 s_mount
sim "insmod (modules_disabled)"   'tetragon:hardarch-(ptrace-modules|lib-module-load)|audit:modules' s_insmod
sim "kexec_load"                  'tetragon:hardarch-lib-module-load'               s_kexec
sim "module autoload request"     'tetragon:hardarch-ptrace-modules'                s_modreq
sim "private key read"            'tetragon:hardarch-lib-secret-reads'              s_secret
sim "symlink to /etc/shadow"      'tetragon:hardarch-lib-credential-links'          s_symlink
sim "bpf(LINK_CREATE)"            'tetragon:hardarch-lib-bpf-attach'                s_bpf
sim "open_by_handle_at/userfaultfd" 'tetragon:hardarch-lib-exploit-primitives'      s_exploit
sim "tetragon log tamper"         'tetragon:hardarch-lib-tamper-writes'             s_logtamper
sim "sysctl write"                'tetragon:hardarch-lib-tamper-writes'             s_sysctl
sim "selinux enforce write"       'tetragon:hardarch-lib-tamper-writes'             s_selinux
sim "Sigma: python pty.spawn"     'sigma:Sigma_Python_Spawning_Pretty_TTY'          x_pty
sim "Sigma: find -exec sh"        'sigma:Sigma_Shell_Execution_via_Find'            x_find
sim "Sigma: awk system()"         'sigma:Sigma_Suspicious_Invocation_of_Shell_via_AWK'             x_awk
sim "Sigma: chattr -i"            'sigma:Sigma_Remove_Immutable_File_Attribute'     x_chattr
sim "Sigma: auditctl -D"          'sigma:Sigma_Audit_Rules_Deleted_Via_Auditctl'  x_auditctl
sim "Sigma: mask suspend.target"  'sigma:Sigma_Mask_System_Power_Settings'                 x_mask

echo; echo "=== part 2: detection matrix (waiting up to ${WAIT}s for the Loki ruler)"
python3 -I - "$FEED" "$T" "$WAIT" <<'PY'
import json, re, sys, time
feed, T, wait = sys.argv[1], sys.argv[2], int(sys.argv[3])
starts = {}
for ln in open(T + "/starts"):
    t, n = ln.rstrip("\n").split(" ", 1); starts[n] = int(t)
cases = [ln.rstrip("\n").split("\t") for ln in open(T + "/cases")]
def load():
    out = []
    for ln in open(feed):
        try: a = json.loads(ln)
        except ValueError: continue
        try: ts = time.mktime(time.strptime(a["time"][:19], "%Y-%m-%dT%H:%M:%S"))
        except Exception: continue
        out.append((ts, a))
    return out
deadline = time.time() + wait; res = {}
while True:
    al = load()
    for n, rx in cases:
        if n in res: continue
        for ts, a in al:
            if ts >= starts[n] - 1 and re.search(rx, a.get("source", "") + " " + a.get("message", "")):
                res[n] = (a["source"], a["severity"], max(0, int(ts - starts[n]))); break
    if len(res) == len(cases) or time.time() > deadline: break
    time.sleep(5)
bad = 0
for n, rx in cases:
    if n in res: print("PASS  %-34s %-46s %-8s +%ds" % (n, res[n][0][:46], res[n][1], res[n][2]))
    else: print("FAIL  %-34s expected /%s/" % (n, rx)); bad += 1
print("%d/%d detected" % (len(cases) - bad, len(cases)))
sys.exit(1 if bad else 0)
PY
