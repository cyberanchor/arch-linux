# bounded fork/thread bomb as the unprivileged user (must be contained by the cgroup pids limit, not by the VM dying)
import os, sys, time, signal, threading, subprocess
CAP = 20000
def as_user_fork():
    kids = []; t0 = time.time(); err = None
    try:
        for i in range(CAP):
            pid = os.fork()
            if pid == 0:
                signal.pause(); os._exit(0)
            kids.append(pid)
            if len(kids) % 2000 == 0: print('forked', len(kids), 'in %.1fs' % (time.time() - t0), flush=True)
    except OSError as e: err = e
    n = len(kids); dt = time.time() - t0
    for p in kids:
        try: os.kill(p, signal.SIGKILL)
        except OSError: pass
    for p in kids:
        try: os.waitpid(p, 0)
        except OSError: pass
    return n, dt, err
def thr():
    ev = threading.Event(); n = 0; err = None
    try:
        for i in range(CAP):
            threading.Thread(target=ev.wait, daemon=True).start(); n += 1
    except Exception as e: err = e
    ev.set(); return n, err
tester = len(sys.argv) > 1
if os.geteuid() == 0:   # drop to uid 1000 (works from sysadm_t with CAP_SETUID)
    os.setgid(1000); os.setuid(1000)
print("uid", os.getuid(), "cgroup", open("/proc/self/cgroup").read().strip())
n, dt, err = as_user_fork(); print("fork bomb: %d children in %.1fs, stopped by: %r" % (n, dt, err))
n, err = thr(); print("thread bomb: %d threads, stopped by: %r" % (n, err))
print("system still responsive:", subprocess.run(["true"]).returncode == 0)
