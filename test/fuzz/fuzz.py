#!/usr/bin/env python3
"""hardarch mutational file fuzzer (stdlib only).
Seeds (valid real files) -> mutated inputs (bit flips, byte sets, inserts, deletes, splices, magic values, truncation,
chunk duplication/zeroing) -> run the target with rlimits and a timeout -> classify the outcome:
  FORTIFY (glibc "buffer overflow detected" / "*** ... terminated"), SSP (stack smashing), HEAP (glibc/hardened_malloc heap
  corruption message), ABORT (other SIGABRT), SEGV, BUS, FPE, ILL, TRAP, HANG (timeout), KILLED (SIGKILL: rlimit/OOM), SIGOTHER.
Crashes are de-duplicated by (target, class, signature) where the signature is the normalised abort message / last stderr
line; the first input of every signature is saved. Usage:
  fuzz.py --targets targets.json --seeds DIR --out DIR [--only a,b] [--seconds 300] [--runs N] [--jobs 4] [--timeout 10]
targets.json: {"name": {"cmd": ["prog","{f}"], "seeds": "glob under seeds dir", "stdin": false, "ext": ".x", "timeout": 10}}
"""
import os, sys, json, random, subprocess, time, hashlib, re, argparse, glob, resource, signal, shutil, multiprocessing as mp

MAGIC = [b"\x00", b"\xff", b"\x7f", b"\x80", b"\x00\x00", b"\xff\xff", b"\x7f\xff", b"\x80\x00", b"\x00\x00\x00\x00",
         b"\xff\xff\xff\xff", b"\x7f\xff\xff\xff", b"\x80\x00\x00\x00", b"\xff\xff\xff\x7f", b"\x00\x00\x00\x80",
         b"\xff\xff\xff\xff\xff\xff\xff\xff", b"\x7f\xff\xff\xff\xff\xff\xff\xff", b"\x00\x00\x00\x00\x00\x00\x00\x80",
         b"\x00\x01", b"\x01\x00", b"\x00\x00\x01\x00", b"%n%n%n%n", b"%s%s%s%s", b"../../../../etc/passwd", b"\x00\x00\x00\x00\x00\x00\x00\x00"]
MAXLEN = 8 << 20

def mutate(data, rng, others):
    d = bytearray(data)
    if not d:
        return bytes(rng.getrandbits(8) for _ in range(rng.randint(1, 64)))
    big = len(d) > (1 << 20)
    def pos(span=1):
        if rng.random() < 0.4: return rng.randrange(0, max(1, min(len(d), 64)))   # header bias
        return rng.randrange(0, max(1, len(d) - span + 1))
    for _ in range(rng.choice([1, 1, 1, 2, 2, 3, 5, 8])):
        if not d: d = bytearray(b'\x00')
        op = rng.randrange(11 if not big else 4)
        if op == 0:      # bit flips
            for _ in range(rng.choice([1, 1, 2, 4, 8])):
                p = pos(); d[p] ^= 1 << rng.randrange(8)
        elif op == 1:    # random byte
            p = pos(); d[p] = rng.getrandbits(8)
        elif op == 2:    # magic value
            m = rng.choice(MAGIC); p = pos(len(m)); d[p:p + len(m)] = m
        elif op == 3:    # add/sub small delta on a byte
            p = pos(); d[p] = (d[p] + rng.choice([-1, 1, -16, 16, 127, 128])) & 0xff
        elif op == 4:    # insert random bytes
            p = pos(); d[p:p] = bytes(rng.getrandbits(8) for _ in range(rng.choice([1, 2, 4, 8, 16, 64])))
        elif op == 5:    # delete chunk
            n = rng.choice([1, 2, 4, 8, 16, 64, 512]); p = pos(); del d[p:p + n]
        elif op == 6:    # splice from another seed
            o = rng.choice(others); n = rng.choice([4, 16, 64, 256, 1024])
            if len(o) > n:
                q = rng.randrange(0, len(o) - n); p = pos(n); d[p:p + n] = o[q:q + n]
        elif op == 7:    # truncate
            if len(d) > 4: del d[rng.randrange(1, len(d)):]
        elif op == 8:    # duplicate chunk
            n = rng.choice([4, 16, 64, 256]); p = pos(n); c = d[p:p + n]; d[p:p] = c * rng.choice([1, 2, 8])
        elif op == 9:    # zero chunk
            n = rng.choice([1, 4, 16, 64, 256]); p = pos(n); d[p:p + n] = bytes(n)
        elif op == 10:   # fill chunk with 0xff / random
            n = rng.choice([2, 8, 32]); p = pos(n); d[p:p + n] = bytes([0xff]) * n if rng.random() < .5 else bytes(rng.getrandbits(8) for _ in range(n))
        if len(d) > MAXLEN: del d[MAXLEN:]
    return bytes(d)

SIGNAMES = {signal.SIGSEGV: "SEGV", signal.SIGBUS: "BUS", signal.SIGFPE: "FPE", signal.SIGILL: "ILL", signal.SIGTRAP: "TRAP",
            signal.SIGABRT: "ABORT", signal.SIGKILL: "KILLED", signal.SIGSYS: "SYS", signal.SIGXCPU: "CPULIM", signal.SIGPIPE: "PIPE"}
FORT = re.compile(rb"buffer overflow detected|\*\*\* .* terminated|\*\*\* %n in writable segment|stack smashing detected|detected source and destination buffer overlap|longjmp causes uninitialized stack frame")
HEAPR = re.compile(rb"free\(\): |malloc\(\): |corrupted (size|double|top)|double free|invalid pointer|munmap_chunk|realloc\(\): |hardened_malloc|fatal allocator error|invalid (free|size)", re.I)

def norm(b):
    s = b.decode("latin-1", "replace")
    s = re.sub(r"0x[0-9a-fA-F]+", "0xN", s); s = re.sub(r"\b\d+\b", "N", s)
    s = re.sub(r"/[\w./-]*/fuzz\w*/[\w.-]+", "<f>", s)
    return s.strip()[:160]

def setlim(mem, cpu):
    def f():
        os.setsid()
        resource.setrlimit(resource.RLIMIT_AS, (mem, mem))
        resource.setrlimit(resource.RLIMIT_CPU, (cpu, cpu))
        resource.setrlimit(resource.RLIMIT_FSIZE, (256 << 20, 256 << 20))
        resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    return f

def classify(rc, err, timed_out):
    if timed_out: return "HANG", "timeout"
    if rc >= 0: return None, None
    sig = -rc
    name = SIGNAMES.get(signal.Signals(sig) if sig in signal.Signals._value2member_map_ else sig, "SIG%d" % sig)
    tail = err[-1500:]
    m = FORT.search(tail)
    if m:
        lines = [l for l in tail.split(b"\n") if FORT.search(l)]
        return ("SSP" if b"stack smashing" in m.group(0) else "FORTIFY"), norm(lines[-1]) if lines else norm(m.group(0))
    if name == "ABORT":
        if HEAPR.search(tail):
            return "HEAP", norm([l for l in tail.split(b"\n") if HEAPR.search(l)][-1])
        last = [l for l in tail.split(b"\n") if l.strip()]
        return "ABORT", norm(last[-1]) if last else "silent"
    last = [l for l in tail.split(b"\n") if l.strip()]
    return name, norm(last[-1]) if last else "silent"

def run_one(cmd, f, stdin, timeout, mem, cpu, env):
    argv = [a.replace("{f}", f) for a in cmd]
    t0 = time.time(); timed = False
    try:
        p = subprocess.Popen(argv, stdin=open(f, "rb") if stdin else subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.PIPE, preexec_fn=setlim(mem, cpu), env=env)
    except OSError as e:
        return None, b"", False, 0, str(e)
    try:
        _, err = p.communicate(timeout=timeout)
    except subprocess.TimeoutExpired:
        timed = True
        try: os.killpg(p.pid, signal.SIGKILL)
        except OSError: pass
        _, err = p.communicate()
    try: os.killpg(p.pid, signal.SIGKILL)
    except OSError: pass
    return p.returncode, err, timed, time.time() - t0, None

def worker(args):
    name, spec, seeds, wid, deadline, maxruns, seedbase, outdir, workdir, defto, mem = args
    rng = random.Random(seedbase * 1000 + wid)
    datas = [open(s, "rb").read() for s in seeds]
    to = spec.get("timeout", defto)
    env = dict(os.environ); env.update(spec.get("env", {})); env["LC_ALL"] = "C"
    stats = {"runs": 0, "rc_ok": 0, "rc_err": 0, "classes": {}, "crashes": {}, "slow": 0, "spawnerr": 0}
    ext = spec.get("ext", ".bin")
    f = os.path.join(workdir, "w%d-%d%s" % (wid, os.getpid(), ext))
    n = 0
    while time.time() < deadline and (maxruns is None or n < maxruns):
        n += 1
        i = rng.randrange(len(datas))
        inp = datas[i] if (n == 1 and wid == 0) else mutate(datas[i], rng, datas)   # first run of worker 0: the pristine seed
        with open(f, "wb") as fh: fh.write(inp)
        if spec.get("chmod"): os.chmod(f, spec["chmod"])
        rc, err, timed, dt, oserr = run_one(spec["cmd"], f, spec.get("stdin", False), to, mem, spec.get("cpu", 30), env)
        if oserr: stats["spawnerr"] += 1; stats["lasterr"] = oserr; time.sleep(0.01); continue
        stats["runs"] += 1
        if dt > to * 0.8: stats["slow"] += 1
        cls, sig = classify(rc, err, timed)
        if cls is None:
            stats["rc_ok" if rc == 0 else "rc_err"] += 1; continue
        stats["classes"][cls] = stats["classes"].get(cls, 0) + 1
        key = cls + "|" + sig
        c = stats["crashes"].setdefault(key, {"count": 0, "rc": rc, "stderr": err[-400:].decode("latin-1", "replace"), "seed": seeds[i]})
        c["count"] += 1
        if c["count"] == 1 and len(inp) <= 16 << 20:
            h = hashlib.sha1(key.encode()).hexdigest()[:10]
            d = os.path.join(outdir, "crashes", name); os.makedirs(d, exist_ok=True)
            p = os.path.join(d, "%s-%s%s" % (cls, h, ext)); open(p, "wb").write(inp); c["file"] = p
    try: os.unlink(f)
    except OSError: pass
    return stats

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--targets", required=True); ap.add_argument("--seeds", required=True); ap.add_argument("--out", required=True)
    ap.add_argument("--only"); ap.add_argument("--seconds", type=float, default=300); ap.add_argument("--runs", type=int)
    ap.add_argument("--jobs", type=int, default=4); ap.add_argument("--timeout", type=float, default=10)
    ap.add_argument("--mem-mb", type=int, default=1536); ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--work", default="/tmp/fuzzwork")
    a = ap.parse_args()
    T = json.load(open(a.targets)); os.makedirs(a.out, exist_ok=True); os.makedirs(a.work, exist_ok=True)
    only = a.only.split(",") if a.only else list(T)
    res = {}
    rpath = os.path.join(a.out, "results.json")
    if os.path.exists(rpath): res = json.load(open(rpath))
    for name in only:
        spec = T[name]
        seeds = sorted(glob.glob(os.path.join(a.seeds, spec["seeds"])))
        if not seeds: print("%-14s NO SEEDS (%s)" % (name, spec["seeds"]), flush=True); res[name] = {"skipped": "no seeds"}; continue
        t0 = time.time(); dl = t0 + a.seconds
        jobs = [(name, spec, seeds, w, dl, (a.runs // a.jobs if a.runs else None), a.seed, a.out, a.work, a.timeout, a.mem_mb << 20) for w in range(a.jobs)]
        with mp.Pool(a.jobs) as pool: parts = pool.map(worker, jobs)
        tot = {"runs": 0, "rc_ok": 0, "rc_err": 0, "classes": {}, "crashes": {}, "slow": 0, "seeds": len(seeds), "secs": round(time.time() - t0, 1), "cmd": spec["cmd"]}
        for p in parts:
            for k in ("runs", "rc_ok", "rc_err", "slow"): tot[k] += p[k]
            for k, v in p["classes"].items(): tot["classes"][k] = tot["classes"].get(k, 0) + v
            for k, v in p["crashes"].items():
                t = tot["crashes"].setdefault(k, dict(v, count=0)); t["count"] += v["count"]
            if p.get("spawnerr"): tot["spawnerr"] = tot.get("spawnerr", 0) + p["spawnerr"]; tot["lasterr"] = p.get("lasterr")
        res[name] = tot
        print("%-14s runs=%-7d ok=%-6d err=%-7d classes=%s uniq=%d %ss" % (name, tot["runs"], tot["rc_ok"], tot["rc_err"], json.dumps(tot["classes"]), len(tot["crashes"]), tot["secs"]), flush=True)
        json.dump(res, open(rpath, "w"), indent=1)
    print("done ->", rpath)

if __name__ == "__main__":
    main()
