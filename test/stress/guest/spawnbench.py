# spawnbench.py CMD... COUNT [us|ms] : mean wall time of posix_spawn+wait (unit last arg only if us/ms)
import os, sys, time
a = sys.argv[1:]; unit = "ms"
if a[-1] in ("us", "ms"): unit = a.pop()
n = int(a.pop()); prog = a[0]
if "/" not in prog:
    for d in os.environ.get("PATH", "/usr/bin").split(":"):
        if os.access(os.path.join(d, prog), os.X_OK): prog = os.path.join(d, prog); break
env = {"PATH": "/usr/bin"}; devnull = os.open("/dev/null", os.O_RDWR)
fa = [(os.POSIX_SPAWN_DUP2, devnull, 1), (os.POSIX_SPAWN_DUP2, devnull, 2)]
for _ in range(max(10, n // 20)): os.waitpid(os.posix_spawn(prog, [prog] + a[1:], env, file_actions=fa), 0)
t = time.perf_counter()
for _ in range(n): os.waitpid(os.posix_spawn(prog, [prog] + a[1:], env, file_actions=fa), 0)
d = (time.perf_counter() - t) / n
print(round(d * (1e6 if unit == "us" else 1e3), 3))
