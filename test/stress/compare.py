#!/usr/bin/env python3
"""compare.py HARD.tsv STOCK.tsv -> markdown table: mean per bench, and % difference hardarch vs stock
(positive = hardarch is better/faster, negative = slower; time-like units are inverted)."""
import sys, collections, statistics
def load(p):
    d = collections.defaultdict(list); unit = {}
    for l in open(p):
        if l.startswith("#"): continue
        f = l.rstrip("\n").split("\t")
        if len(f) < 5: continue
        try: v = float(f[3])
        except ValueError: continue
        d[(f[0], f[1])].append(v); unit[(f[0], f[1])] = f[4]
    return d, unit
h, uh = load(sys.argv[1]); s, us = load(sys.argv[2])
print("| group | benchmark | unit | hardarch | stock Arch | diff % (+ = hardarch better) |\n|---|---|---|---|---|---|")
for k in sorted(set(h) | set(s)):
    u = uh.get(k) or us.get(k); a = statistics.mean(h[k]) if k in h else None; b = statistics.mean(s[k]) if k in s else None
    if a is None or b is None or b == 0: print("| %s | %s | %s | %s | %s | n/a |" % (k[0], k[1], u, "%.4g" % a if a else "-", "%.4g" % b if b else "-")); continue
    lower_better = u in ("s", "ms", "us") or k[1].endswith("lat_p99")
    diff = (b - a) / b * 100 if lower_better else (a - b) / b * 100
    print("| %s | %s | %s | %.4g | %.4g | %+.1f |" % (k[0], k[1], u, a, b, diff))
