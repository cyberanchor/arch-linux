#!/usr/bin/env python3
"""SHSTK closure check of an installed image tree (see docs/SHADOW-STACK.md).

glibc enables the user shadow stack for a process only if the executable and EVERY object of its DT_NEEDED
closure (including the dynamic loader) carry GNU_PROPERTY_X86_FEATURE_1_SHSTK. One unmarked object silently turns it off.

usage: shstk-closure.py <rootfs-dir> [--inventory /srv/hardarch/repo/INVENTORY.txt] [--jobs 4]
Prints: summary, unmarked objects by package, executables whose closure contains unmarked objects grouped by package.
"""
import argparse, collections, concurrent.futures as cf, os, re, subprocess, sys


def is_elf(path):
    try:
        with open(path, "rb") as f:
            h = f.read(20)
    except OSError:
        return None
    if len(h) < 20 or h[:4] != b"\x7fELF":
        return None
    if h[4] != 2:  # ELFCLASS32 (lib32-*): the Linux user shadow stack is x86-64 only, out of scope
        return None
    et = int.from_bytes(h[16:18], "little" if h[5] == 1 else "big")
    return et  # 1 REL, 2 EXEC, 3 DYN


def readelf(path):
    """-> (marked_shstk, [needed], [runpath])"""
    n = subprocess.run(["readelf", "-nW", path], capture_output=True, text=True).stdout
    d = subprocess.run(["readelf", "-dW", path], capture_output=True, text=True).stdout
    marked = bool(re.search(r"x86 feature: .*SHSTK", n))
    need = re.findall(r"\(NEEDED\)\s+Shared library: \[(.+?)\]", d)
    rp = re.findall(r"\((?:RUNPATH|RPATH)\)\s+Library (?:runpath|rpath): \[(.+?)\]", d)
    return marked, need, [x for r in rp for x in r.split(":")]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("root")
    ap.add_argument("--inventory")
    ap.add_argument("--jobs", type=int, default=4)
    a = ap.parse_args()
    root = os.path.realpath(a.root)

    # file -> package from the pacman db of the image
    owner = {}
    ldb = f"{root}/var/lib/pacman/local"
    for d in os.listdir(ldb):
        fl = f"{ldb}/{d}/files"
        if not os.path.exists(fl):
            continue
        name = d.rsplit("-", 2)[0]
        sec = False
        for line in open(fl):
            line = line.rstrip("\n")
            if line == "%FILES%":
                sec = True
            elif line.startswith("%"):
                sec = False
            elif sec and line and not line.endswith("/"):
                owner["/" + line] = name
    src = {}
    if a.inventory and os.path.exists(a.inventory):
        for line in open(a.inventory):
            f = line.split()
            if len(f) >= 4 and f[2] in ("own", "world", "world-fallback", "any-snapshot", "MISSING"):
                src[f[0]] = f[2]
        try:
            if os.path.exists(f"{root}/usr/share/hardarch/TESTFILL"):
                src["_testfill"] = True
        except OSError:
            pass

    elfs = {}  # abs path in image -> et
    for top in ("usr", "opt", "boot", "etc"):
        for dp, dn, fn in os.walk(f"{root}/{top}", followlinks=False):
            if "/usr/lib/modules" in dp or "/usr/share/hardarch/images" in dp:
                dn[:] = []
                continue
            for f in fn:
                p = f"{dp}/{f}"
                if os.path.islink(p) or not os.path.isfile(p):
                    continue
                et = is_elf(p)
                if et in (2, 3):
                    elfs[p] = et
    print(f"ELF files (EXEC/DYN) scanned: {len(elfs)}", file=sys.stderr)
    info = {}
    with cf.ThreadPoolExecutor(a.jobs) as ex:
        for p, r in zip(elfs, ex.map(readelf, list(elfs))):
            info[p] = r

    # soname index
    byname = collections.defaultdict(list)
    for p in info:
        byname[os.path.basename(p)].append(p)
    # symlinked sonames (libfoo.so.1 -> libfoo.so.1.2.3)
    for dp in ("usr/lib", "usr/lib64"):
        base = f"{root}/{dp}"
        if not os.path.isdir(base):
            continue
        for dd, dn, fn in os.walk(base):
            for f in fn:
                p = f"{dd}/{f}"
                if os.path.islink(p):
                    t = os.path.realpath(p)
                    if t in info:
                        byname[f].append(t)

    def pkg_of(p):
        rel = "/" + os.path.relpath(p, root)
        for cand in (rel, "/" + os.path.relpath(os.path.realpath(p), root)):
            if cand in owner:
                return owner[cand]
        # /lib -> usr/lib merged-usr aliases
        return owner.get(rel.replace("/usr/lib64/", "/usr/lib/"), "?")

    def resolve(need, user):
        c = byname.get(need)
        if not c:
            return None
        if len(c) == 1:
            return c[0]
        ud = os.path.dirname(user)
        for x in c:
            if os.path.dirname(x) == ud:
                return x
        for x in c:
            if os.path.dirname(x).endswith(("/usr/lib",)):
                return x
        return c[0]

    memo = {}

    def closure(exe):
        seen, stack, unres = {exe}, [exe], set()
        while stack:
            o = stack.pop()
            for n in info[o][1]:
                t = resolve(n, o)
                if t is None:
                    unres.add(n)
                elif t not in seen:
                    seen.add(t)
                    stack.append(t)
        return seen, unres

    unmarked_objs = {p for p, (m, _, _) in info.items() if not m}
    # unmarked objects by package
    by_pkg = collections.defaultdict(list)
    for p in sorted(unmarked_objs):
        by_pkg[pkg_of(p)].append(os.path.relpath(p, root))
    # executables: exec bit, not a shared object by name
    exes = [p for p in info if os.access(p, os.X_OK) and ".so" not in os.path.basename(p)
            and ("/bin/" in p or "/sbin/" in p or "/libexec/" in p or "/lib/systemd/" in p or "/lib/" in p)]
    # ld.so (dynamic loader) is in every closure of a dynamically linked program
    ld = [p for p in info if os.path.basename(p).startswith("ld-linux")]
    bad = {}
    exe_total = 0
    for e in sorted(exes):
        if not info[e][1] and e not in unmarked_objs:
            exe_total += 1
            continue
        exe_total += 1
        seen, unres = closure(e)
        seen |= set(ld)
        u = sorted(x for x in seen if x in unmarked_objs)
        if u:
            bad[e] = u
    print("== SHSTK closure report for", root)
    print(f"ELF objects scanned: {len(info)}; unmarked (no SHSTK property): {len(unmarked_objs)} in {len(by_pkg)} package(s)")
    print(f"executables scanned: {exe_total}; with an unmarked object in their DT_NEEDED closure (or themselves unmarked): {len(bad)}")
    print()
    print("== unmarked objects by package (source = INVENTORY source of the package)")
    for pk in sorted(by_pkg, key=lambda k: -len(by_pkg[k])):
        print(f"{pk}  [{src.get(pk, '-')}]  {len(by_pkg[pk])} object(s)")
        for f in by_pkg[pk][:12]:
            print("    " + f)
        if len(by_pkg[pk]) > 12:
            print(f"    ... +{len(by_pkg[pk]) - 12}")
    print()
    print("== executables with SHSTK silently off, grouped by the package of the executable")
    g = collections.defaultdict(list)
    for e, u in bad.items():
        g[pkg_of(e)].append((os.path.relpath(e, root), u))
    for pk in sorted(g, key=lambda k: -len(g[k])):
        print(f"{pk}  [{src.get(pk, '-')}]  {len(g[pk])} executable(s)")
        for e, u in g[pk][:15]:
            cause = sorted({pkg_of(x) + ":" + os.path.basename(x) for x in u})
            print(f"    {e}  <- " + ", ".join(cause[:6]) + (" ..." if len(cause) > 6 else ""))
        if len(g[pk]) > 15:
            print(f"    ... +{len(g[pk]) - 15}")
    unresolved = collections.Counter()
    for e in exes:
        for n in info[e][1]:
            if resolve(n, e) is None:
                unresolved[n] += 1
    if unresolved:
        print()
        print("== DT_NEEDED not found inside the image (resolved by ld.so at run time or really missing)")
        for n, c in unresolved.most_common(20):
            print(f"  {n}  ({c} executables)")


if __name__ == "__main__":
    main()
