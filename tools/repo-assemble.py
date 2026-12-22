#!/usr/bin/env python3
"""hardarch repo assembler (called by tools/repo-build.sh; runs on the build host).

Collects the packages of OUR repository in a staging directory <out>/x86_64 (hard links):
  (a) world rebuilds   /srv/hardarch/world/out/<pkgbase>/*.pkg.tar.zst  (status ok|fallback), newest per pkgname
  (b) our own packages: hardened rebuilds /srv/hardarch/own/out/<name>/ (tools/own-build.sh, pkgrel +.1, so they are the
      newest version of each name) plus the older stock-flag builds in /srv/hardarch/pkgbuilds/*/ and
      /srv/hardarch/src/selinux/*/  (wins over (a); per name the highest version is used)
      EXCEPT the kernel packages (linux-hardened-custom, -headers, lkrg-linux-hardened-custom): those come from
      /srv/hardarch/pkgs/<variant>/ with --kernel gcc (hardarch default), --kernel clang
      (experimental kCFI/RANDSTRUCT/ThinLTO kernel), --kernel hybrid (kernel-hybrid/README.md) or --kernel archvm
      (archvm default). The variants share package names, so pkgbuilds cannot identify the right pair.
  (c) arch=any packages of the frozen snapshot (until they are rebuilt too)
  (d) only with --test-fill: snapshot x86_64 binaries for everything the images need and (a)-(b) lack
Then it resolves the dependency closure of the system image and of the live ISO with pacman (scratch db,
inside the hardarch-builder container) and writes INVENTORY.txt and MISSING.txt.
Signing and repo-add --sign are done by repo-build.sh afterwards.
"""
import argparse, glob, os, re, shutil, subprocess, sys, tarfile, io, datetime, collections

WORK = os.environ.get("HARDARCH_WORK", "/srv/hardarch")
WORLD = f"{WORK}/world"
REPO = f"{WORK}/repo"
CONT = os.environ.get("HARDARCH_BUILDER", "hardarch-builder")
TOP = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
# packages the SELinux variant of the rootfs must not request by name (see rootfs/build-rootfs.sh)
SEL_REPLACED = "pam pambase coreutils findutils iproute2 logrotate openssh psmisc shadow sudo util-linux systemd dbus dbus-broker".split()

KERNEL_PKGS = ("linux-hardened-custom", "linux-hardened-custom-headers", "lkrg-linux-hardened-custom")
KERNEL_VARIANT = "gcc"

FN = re.compile(r"^(?P<name>.+)-(?P<ver>[^-]+)-(?P<rel>[^-]+)-(?P<arch>x86_64|any)\.pkg\.tar\.(zst|xz)$")


def parse_fn(path):
    m = FN.match(os.path.basename(path))
    if not m:
        return None
    return m["name"], f'{m["ver"]}-{m["rel"]}', m["arch"]


# ---- version comparison (port of libalpm's rpmvercmp / alpm_pkg_vercmp) ----
def _rpmvercmp(a, b):
    if a == b:
        return 0
    i = j = 0
    la, lb = len(a), len(b)
    isnum = False
    while i < la and j < lb:
        while i < la and not a[i].isalnum():
            i += 1
        while j < lb and not b[j].isalnum():
            j += 1
        if i >= la or j >= lb:
            break
        si, sj = i, j
        if a[i].isdigit():
            while i < la and a[i].isdigit():
                i += 1
            while j < lb and b[j].isdigit():
                j += 1
            isnum = True
        else:
            while i < la and a[i].isalpha():
                i += 1
            while j < lb and b[j].isalpha():
                j += 1
            isnum = False
        s1, s2 = a[si:i], b[sj:j]
        if not s1:
            return -1
        if not s2:
            return 1 if isnum else -1
        if isnum:
            s1, s2 = s1.lstrip("0"), s2.lstrip("0")
            if len(s1) != len(s2):
                return 1 if len(s1) > len(s2) else -1
        if s1 != s2:
            return 1 if s1 > s2 else -1
    if i >= la and j >= lb:
        return 0
    if (i >= la and not (j < lb and b[j].isalpha())) or (i < la and a[i].isalpha()):
        return -1
    return 1


def _evr(v):
    e = "0"
    if ":" in v and v.split(":")[0].isdigit():
        e, v = v.split(":", 1)
    r = None
    if "-" in v:
        v, r = v.rsplit("-", 1)
    return e, v, r


def vercmp(a, b):
    ea, va, ra = _evr(a)
    eb, vb, rb = _evr(b)
    c = _rpmvercmp(ea, eb)
    if c == 0:
        c = _rpmvercmp(va, vb)
    if c == 0 and ra is not None and rb is not None:
        c = _rpmvercmp(ra, rb)
    return c


class Pkg:
    __slots__ = ("name", "ver", "arch", "path", "src", "detail", "base")

    def __init__(self, name, ver, arch, path, src, detail="", base=""):
        self.name, self.ver, self.arch, self.path, self.src, self.detail, self.base = name, ver, arch, path, src, detail, base


def newest(cands):
    best = {}
    for p in cands:
        o = best.get(p.name)
        if o is None or vercmp(p.ver, o.ver) > 0:
            best[p.name] = p
    return best


def read_snapshot():
    """name -> dict from snap/{core,extra}/os/x86_64/<repo>.db"""
    snap = {}
    for repo in ("core", "extra"):
        d = f"{WORLD}/snap/{repo}/os/x86_64"
        with tarfile.open(f"{d}/{repo}.db") as t:
            for m in t.getmembers():
                if not m.name.endswith("/desc"):
                    continue
                txt = t.extractfile(m).read().decode()
                f, key = {}, None
                for line in txt.splitlines():
                    if line.startswith("%") and line.endswith("%"):
                        key = line.strip("%")
                        f[key] = []
                    elif line and key:
                        f[key].append(line)
                n = f["NAME"][0]
                snap[n] = dict(name=n, ver=f["VERSION"][0], arch=f["ARCH"][0], fn=f["FILENAME"][0],
                               base=(f.get("BASE") or [n])[0], repo=repo, path=f"{d}/{f['FILENAME'][0]}")
    return snap


BASES = set(l.split()[0] for l in open(f"{WORLD}/bases.txt") if l.strip())


def world_status(base):
    try:
        return open(f"{WORLD}/status/{base}").read().split()
    except OSError:
        return []


def collect_world():
    out = []
    for d in sorted(glob.glob(f"{WORLD}/out/*/")):
        base = os.path.basename(d.rstrip("/"))
        st = world_status(base)
        if not st or st[0] not in ("ok", "fallback"):
            continue
        for f in glob.glob(d + "*.pkg.tar.*"):
            if f.endswith(".sig"):
                continue
            r = parse_fn(f)
            if not r or r[0].endswith("-debug") or r[0].startswith("lib32-"):
                continue  # 32-bit multilib outputs (glibc, libtool) are not part of any image: keep them out of the repo
            unm = st[2] if len(st) > 2 else "?"
            out.append(Pkg(r[0], r[1], r[2], f, "world-fallback" if st[0] == "fallback" else "world",
                           f"base={base} shstk-unmarked={unm}", base))
    return out


def collect_own():
    out = []
    for pat, tag in ((f"{WORK}/pkgbuilds/*/", "pkgbuilds"), (f"{WORK}/src/selinux/*/", "selinux"),
                     (f"{WORK}/own/out/*/", "own-hardened")):
        for d in sorted(glob.glob(pat)):
            for f in glob.glob(d + "*.pkg.tar.*"):
                if f.endswith(".sig"):
                    continue
                r = parse_fn(f)
                if not r or r[0].endswith("-debug") or r[0] in KERNEL_PKGS:
                    continue
                out.append(Pkg(r[0], r[1], r[2], f, "own", f"{tag}/{os.path.basename(d.rstrip('/'))}"))
    # kernel + LKRG of the chosen variant (a pair is only valid together: module vermagic and signing key)
    kd = f"{WORK}/pkgs/{KERNEL_VARIANT}"
    found = set()
    for f in glob.glob(kd + "/*.pkg.tar.*"):
        if f.endswith(".sig"):
            continue
        r = parse_fn(f)
        if r and r[0] in KERNEL_PKGS:
            out.append(Pkg(r[0], r[1], r[2], f, "own", f"pkgs/{KERNEL_VARIANT}"))
            found.add(r[0])
    for n in ("linux-hardened-custom", "lkrg-linux-hardened-custom"):
        if n not in found:
            sys.exit(f"repo-assemble: {n} missing in {kd} (kernel variant {KERNEL_VARIANT})")
    return out


TARGET = "hardarch"


def lists(kind):
    def rd(p):
        out = []
        for l in open(p):
            l = l.split("#")[0].strip()
            if l:
                out.append(l.split()[0])
        return out
    if kind == "live" and TARGET == "archvm":
        # archvm's ISO is built by vmimage/build-iso.sh: the system comes from the lists below (vmimage/build-vmimage.sh), the
        # stub profile that sets up the boot loaders needs only packages/archvm-iso.txt
        return sorted(set(rd(f"{TOP}/packages/archvm-iso.txt")))
    if kind == "system":
        names = []
        # archvm: the lists build-vmimage.sh reads for the SELinux debug image (the superset of all flavours)
        group = ("archvm-base", "archvm-network", "archvm-desktop", "archvm-apps", "archvm-selinux", "archvm-debug") \
            if TARGET == "archvm" else ("base", "security", "network", "virt", "desktop", "selinux")
        for n in group:
            names += rd(f"{TOP}/packages/{n}.txt")
        names = sorted(set(names))
        return [n for n in names if n not in SEL_REPLACED]
    return sorted(set(rd(f"{TOP}/installer/iso-packages.txt") + rd(f"{TOP}/installer/live-packages.txt")))


def sh(args, **kw):
    return subprocess.run(args, capture_output=True, text=True, **kw)


def cexec(cmd):
    return sh(["podman", "exec", CONT, "bash", "-c", cmd])


def link(src, dst):
    src = os.path.realpath(src)
    if os.path.lexists(dst):
        os.unlink(dst)
    try:
        os.link(src, dst)
    except OSError:
        shutil.copy2(src, dst)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True, help="repo base dir, e.g. /srv/hardarch/repo/hardarch")
    ap.add_argument("--test-fill", action="store_true")
    ap.add_argument("--inventory-only", action="store_true")
    ap.add_argument("--target", choices=("hardarch", "archvm"), default="hardarch",
                    help="package lists whose closure the repo must cover (archvm: packages/archvm-*.txt, boot loader set packages/archvm-iso.txt)")
    ap.add_argument("--kernel", choices=("gcc", "clang", "hybrid", "archvm"),
                    help="kernel variant whose kernel+LKRG packages go into the repo (from /srv/hardarch/pkgs/<variant>/)")
    a = ap.parse_args()
    if a.kernel is None:
        a.kernel = "archvm" if a.target == "archvm" else "gcc"
    if a.kernel == "archvm" and a.target != "archvm":
        ap.error("--kernel archvm requires --target archvm")
    global KERNEL_VARIANT, TARGET
    KERNEL_VARIANT = a.kernel
    TARGET = a.target
    print(f"kernel variant: {a.kernel} ({WORK}/pkgs/{a.kernel})", file=sys.stderr)
    os.makedirs(REPO, exist_ok=True)

    snap = read_snapshot()
    own = newest(collect_own())
    world = newest(collect_world())
    # world rebuilds that are known to be broken at run time stay out of the repo (tools/repo-quarantine.txt)
    quarantine = {}
    qf = f"{TOP}/tools/repo-quarantine.txt"
    if os.path.exists(qf):
        for l in open(qf):
            l = l.strip()
            if l and not l.startswith("#"):
                n, _, why = l.partition(" ")
                quarantine[n] = why.strip()
    for n in quarantine:
        world.pop(n, None)
    anys = {n: Pkg(n, s["ver"], "any", s["path"], "any-snapshot", f"base={s['base']}", s["base"])
            for n, s in snap.items() if s["arch"] == "any" and os.path.exists(s["path"])}
    sel = {}
    for n, p in anys.items():
        sel[n] = p
    for n, p in world.items():
        sel[n] = p
    for n, p in own.items():
        sel[n] = p
    shadowed = [(n, world[n].ver, own[n].ver) for n in own if n in world]

    def fetch(names):
        """download snapshot package files that the local mirror lacks (tools/world-snap-download.sh, additive)"""
        lst = f"{WORLD}/tmp/repo-fetch.txt"
        os.makedirs(os.path.dirname(lst), exist_ok=True)
        open(lst, "w").write("\n".join(sorted(names)) + "\n")
        sys.stderr.write("fetching %d snapshot package(s) missing from the local mirror: %s\n" % (len(names), " ".join(sorted(names))))
        r = sh(["bash", f"{TOP}/tools/world-snap-download.sh", lst])
        sys.stderr.write(r.stdout[-600:] + r.stderr[-600:])

    def resolve():
        # scratch db (unsigned, hard links) of the repo as it stands + the snapshot dbs behind it
        scr = f"{REPO}/.scratch"
        shutil.rmtree(scr, ignore_errors=True)
        for d in ("x86_64", "db", "cache"):
            os.makedirs(f"{scr}/{d}")
        for p in sel.values():
            link(p.path, f"{scr}/x86_64/{os.path.basename(p.path)}")
        r = cexec("cd /build/repo/.scratch/x86_64 && nice -n 10 repo-add -q hardarch.db.tar.zst *.pkg.tar.zst 2>&1 | tail -5")
        sys.stderr.write(r.stdout + r.stderr)
        open(f"{scr}/pacman.conf", "w").write(
            "[options]\nArchitecture = x86_64\nDBPath = /build/repo/.scratch/db\nCacheDir = /build/repo/.scratch/cache\n"
            "LogFile = /build/repo/.scratch/pacman.log\nSigLevel = Never\nLocalFileSigLevel = Never\n"
            "[hardarch]\nServer = file:///build/repo/.scratch/x86_64\n"
            "[core]\nServer = file:///build/world/snap/core/os/x86_64\n"
            "[extra]\nServer = file:///build/world/snap/extra/os/x86_64\n")
        r = cexec("pacman --config /build/repo/.scratch/pacman.conf -Sy 2>&1 | tail -5")
        sys.stderr.write(r.stdout)

        def closure(targets):
            if not targets:
                return {}, []
            rr = cexec("pacman --config /build/repo/.scratch/pacman.conf -Sp --noconfirm --print-format '%r %n %v' "
                       + " ".join(targets) + " 2>&1")
            res, errs = {}, []
            for l in rr.stdout.splitlines():
                f = l.split()
                if len(f) == 3 and f[0] in ("hardarch", "core", "extra"):
                    res[f[1]] = (f[0], f[2])
                elif l.strip() and not l.startswith(("warning", ":: ")):
                    errs.append(l)
            return res, errs
        sysC, sysE = closure(sysT)
        liveC, liveE = closure(liveT)
        return sysC, sysE, liveC, liveE

    sysT, liveT = lists("system"), lists("live")
    for attempt in (1, 2):
        sysC, sysE, liveC, liveE = resolve()
        miss_files = sorted({n for C in (sysC, liveC) for n, (repo, ver) in C.items()
                             if repo != "hardarch" and not os.path.exists(snap[n]["path"])
                             and (snap[n]["arch"] == "any" or a.test_fill)})
        if not miss_files or attempt == 2:
            break
        fetch(miss_files)
        for n in miss_files:
            s_ = snap[n]
            if os.path.exists(s_["path"]) and s_["arch"] == "any":
                sel[n] = Pkg(n, s_["ver"], "any", s_["path"], "any-snapshot", f"base={s_['base']}", s_["base"])
    scr = f"{REPO}/.scratch"

    # ---- classify ----
    rows = {}
    for setname, C in (("system", sysC), ("live", liveC)):
        for n, (repo, ver) in C.items():
            r = rows.setdefault(n, dict(name=n, ver=ver, repo=repo, sets=set()))
            r["sets"].add(setname)
    missing = {}
    for n, r in rows.items():
        if r["repo"] == "hardarch":
            p = sel[n]
            r["source"], r["detail"], r["ver"] = p.src, p.detail, p.ver
        else:
            s = snap[n]
            st = world_status(s["base"])
            if n in quarantine:
                why = "QUARANTINE: " + quarantine[n]
            elif st:
                why = f"world status '{st[0]}'" + (f" ({st[1]}s)" if st[0] != "building" and len(st) > 1 else "")
            else:
                why = ("queued in bases.txt, no world status yet" if s["base"] in BASES
                       else "pkgbase not in bases.txt (not rebuilt by design)")
            r["source"] = "MISSING"
            r["detail"] = f"base={s['base']}; {why}"
            r["ver"] = s["ver"]
            missing[n] = dict(s=s, why=why)

    cnt = collections.Counter(r["source"] for r in rows.values())

    now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
    lines = [f"hardarch repo inventory, {now}",
             f"snapshot: {open(WORLD + '/SNAPSHOT').read().strip()}   world out dir: {WORLD}/out",
             f"targets: system={len(sysT)} names (SELinux variant), live ISO={len(liveT)} names",
             f"closure: {len(rows)} distinct packages (system {len(sysC)}, live {len(liveC)})", ""]
    for k in ("own", "world", "world-fallback", "any-snapshot", "MISSING"):
        lines.append(f"  {k:<16}{cnt.get(k, 0):>5}")
    lines.append("")
    if sysE or liveE:
        lines.append("RESOLUTION ERRORS:")
        lines += ["  " + e for e in (sysE + liveE)[:40]]
        lines.append("")
    if shadowed:
        lines.append("own packages that shadow a world rebuild of the same name: " + ", ".join(f"{n} ({o} over {w})" for n, w, o in shadowed))
        lines.append("")
    lines.append(f"{'package':<42}{'version':<26}{'source':<16}{'set':<12}detail")
    for n in sorted(rows):
        r = rows[n]
        lines.append(f"{n:<42}{r['ver']:<26}{r['source']:<16}{'+'.join(sorted(r['sets'])):<12}{r['detail']}")
    lines.append("")
    lines.append("not required by the images (info): world rebuilds %d, own %d" % (
        len([n for n in world if n not in rows]), len([n for n in own if n not in rows])))
    inv = f"{REPO}/INVENTORY.txt" if TARGET == "hardarch" else f"{REPO}/INVENTORY-{TARGET}.txt"  # never overwrite hardarch's
    open(inv, "w").write("\n".join(lines) + "\n")
    print("\n".join(lines[:14]))
    print(f"INVENTORY: {inv}")

    ml = [f"{n} {m['s']['ver']} {m['s']['repo']} base={m['s']['base']} | {m['why']}" for n, m in sorted(missing.items())]
    if a.inventory_only:
        shutil.rmtree(scr, ignore_errors=True)
        return

    # ---- final staging dir ----
    final = f"{a.out}/x86_64"
    os.makedirs(final, exist_ok=True)
    keep = {}
    for n, p in sel.items():
        keep[os.path.basename(p.path)] = p.path
    if a.test_fill:
        for n, m in missing.items():
            keep[m["s"]["fn"]] = m["s"]["path"]
    for f in os.listdir(final):  # drop stale files (older versions, packages no longer selected)
        if f.endswith((".pkg.tar.zst", ".pkg.tar.zst.sig")):
            if f.removesuffix(".sig") not in keep:
                os.unlink(f"{final}/{f}")
    for fn, path in keep.items():
        dst = f"{final}/{fn}"
        if not os.path.exists(dst) or os.stat(dst).st_ino != os.stat(os.path.realpath(path)).st_ino:
            link(path, dst)
    with open(f"{a.out}/MISSING.txt", "w") as f:
        f.write(("# TEST-FILL repo: the packages below are UNMODIFIED SNAPSHOT BINARIES (no hardening rebuild).\n"
                 "# This repo and every image built from it are for tests only.\n") if a.test_fill else
                "# Packages the images need that are NOT in this repo (x86_64, not rebuilt yet). Images cannot be built until empty.\n")
        f.write("\n".join(ml) + ("\n" if ml else ""))
    open(f"{a.out}/MODE", "w").write("testfill\n" if a.test_fill else "release\n")
    shutil.rmtree(scr, ignore_errors=True)
    print(f"staged {len(keep)} packages in {final}; MISSING {len(missing)} ({'filled from snapshot' if a.test_fill else 'NOT in repo'})")


if __name__ == "__main__":
    main()
