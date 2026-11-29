import time, re, json, random, hashlib, zlib
def t(name, f, n=1):
    s = time.perf_counter()
    for _ in range(n): f()
    print(name, round(time.perf_counter() - s, 4))
def nbody():
    x = [0.0] * 5000
    for i in range(300000): x[i % 5000] = x[(i * 7) % 5000] * 0.999 + i * 1e-6
def fib(n): return n if n < 2 else fib(n - 1) + fib(n - 2)
def regex():
    s = ("foo=%d bar=baz-%d; " * 2000) % tuple(range(4000)); [re.findall(r"(\w+)=(\d+)", s) for _ in range(20)]
def jsn():
    d = {"a": [1, 2.5, "x" * 20, {"k": list(range(20))}] * 50, "b": {str(i): i for i in range(300)}}
    for _ in range(300): json.loads(json.dumps(d))
def sortb():
    r = random.Random(1); l = [r.random() for _ in range(300000)]; l.sort(); sorted(map(str, l[:50000]))
def hashes():
    b = b"x" * 1000000
    for _ in range(30): hashlib.sha256(b).digest(); zlib.compress(b, 3)
def alloc():
    for _ in range(40):
        d = [dict(a=i, b=str(i), c=[i] * 5) for i in range(20000)]
        del d
t("nbody-loop", nbody); t("fib27", lambda: fib(27)); t("regex", regex); t("json", jsn); t("sort", sortb); t("hash-zlib", hashes); t("alloc-dicts", alloc)
