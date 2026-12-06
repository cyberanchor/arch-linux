#!/usr/bin/python3 -I
"""Match package lists against the Arch security tracker (issues/all.json) and CISA KEV.

usage: scan_arch_tracker.py <tracker.json> <kev.json> <label>=<pkgfile> ...
pkgfile: lines "name version" (pacman -Q) or "name-ver-rel" (repo db dirs).
Logic follows arch-audit: a package is affected by an AVG unless the AVG is "Not affected"
or a fixed version exists and installed >= fixed. Extra column: installed < affected
(the tracker says the bug starts at "affected", so this is likely not vulnerable).
"""
import json, sys


def rpmvercmp(a, b):
    # port of libalpm rpmvercmp (lib/libalpm/version.c)
    if a == b:
        return 0
    one, two = a, b
    i = j = 0          # current positions
    p1 = p2 = 0        # segment starts
    while i < len(one) and j < len(two):
        while i < len(one) and not one[i].isalnum():
            i += 1
        while j < len(two) and not two[j].isalnum():
            j += 1
        if i >= len(one) or j >= len(two):
            break
        if (i - p1) != (j - p2):
            return -1 if (i - p1) < (j - p2) else 1
        p1, p2 = i, j
        if one[p1].isdigit():
            while p1 < len(one) and one[p1].isdigit():
                p1 += 1
            while p2 < len(two) and two[p2].isdigit():
                p2 += 1
            isnum = True
        else:
            while p1 < len(one) and one[p1].isalpha():
                p1 += 1
            while p2 < len(two) and two[p2].isalpha():
                p2 += 1
            isnum = False
        s1, s2 = one[i:p1], two[j:p2]
        if not s1:
            return -1
        if not s2:
            return 1 if isnum else -1
        if isnum:
            s1, s2 = s1.lstrip("0"), s2.lstrip("0")
            if len(s1) != len(s2):
                return 1 if len(s1) > len(s2) else -1
        if s1 != s2:
            return -1 if s1 < s2 else 1
        i, j = p1, p2
    r1, r2 = one[i:], two[j:]
    if not r1 and not r2:
        return 0
    if (not r1 and not (r2[:1].isalpha())) or r1[:1].isalpha():
        return -1
    return 1


def parse_evr(v):
    epoch = "0"
    if ":" in v:
        epoch, v = v.split(":", 1)
    if "-" in v:
        ver, rel = v.rsplit("-", 1)
    else:
        ver, rel = v, None
    return epoch, ver, rel


def vercmp(a, b):
    ea, va, ra = parse_evr(a)
    eb, vb, rb = parse_evr(b)
    r = rpmvercmp(ea, eb)
    if r:
        return r
    r = rpmvercmp(va, vb)
    if r:
        return r
    if ra is not None and rb is not None:
        return rpmvercmp(ra, rb)
    return 0


def load_pkgs(path):
    pk = {}
    for line in open(path):
        line = line.strip()
        if not line or line.startswith("#"):
            continue
        if " " in line:
            n, v = line.split()[:2]
        else:
            n, ver, rel = line.rsplit("-", 2)
            v = ver + "-" + rel
        pk[n] = v
    return pk


def main():
    tracker = json.load(open(sys.argv[1]))
    kev = {v["cveID"]: v for v in json.load(open(sys.argv[2]))["vulnerabilities"]}
    for arg in sys.argv[3:]:
        label, path = arg.split("=", 1)
        pk = load_pkgs(path)
        rows = []
        for g in tracker:
            if g["status"] == "Not affected":
                continue
            for n in g["packages"]:
                if n not in pk:
                    continue
                inst = pk[n]
                if g["fixed"] and vercmp(inst, g["fixed"]) >= 0:
                    continue
                before = bool(g["affected"]) and vercmp(inst, g["affected"]) < 0
                k = [c for c in g["issues"] if c in kev]
                rows.append(dict(label=label, pkg=n, installed=inst, avg=g["name"], status=g["status"],
                                 severity=g["severity"], type=g["type"], affected=g["affected"],
                                 fixed=g["fixed"], before_affected=before, cves=g["issues"], kev=k))
        json.dump(rows, open(f"result-{label}.json", "w"), indent=1)
        print(f"{label}: {len(pk)} packages, {len(rows)} AVG hits, "
              f"{len({r['pkg'] for r in rows})} packages, "
              f"{sum(1 for r in rows if not r['before_affected'])} not before 'affected', "
              f"KEV hits: {sorted({c for r in rows for c in r['kev']})}")


if __name__ == "__main__":
    main()
