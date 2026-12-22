#!/usr/bin/env python3
"""Build test/onion-sites.tsv from the real-world-onion-sites list (github.com/alecmuffett/real-world-onion-sites).

usage: python3 -I test/onion-sites-update.py master.csv COMMIT > test/onion-sites.tsv
Fetch master.csv through Tor, e.g.
  curl -x socks5h://127.0.0.1:9050 -O https://raw.githubusercontent.com/alecmuffett/real-world-onion-sites/master/master.csv
Every onion host is kept. Hosts that carry many sections of one site (BBC World Service, Deutsche Welle: one onion
service, dozens of language paths) keep at most three paths, Russian first, so the run tests services, not paths.
Each address must pass the v3 checksum; the script stops otherwise.
"""
import base64, csv, hashlib, re, sys

src, commit = sys.argv[1], sys.argv[2]
rows = list(csv.DictReader(open(src, encoding="utf-8")))


def v3_ok(host):
    h = host[:-6].split(".")[-1]
    if len(h) != 56: return False
    raw = base64.b32decode(h.upper())
    pk, ck, ver = raw[:32], raw[32:34], raw[34:]
    return ver == b"\x03" and hashlib.sha3_256(b".onion checksum" + pk + ver).digest()[:2] == ck


groups = {}
for r in rows:
    url = r["onion_url"].strip()
    host = re.match(r"^https?://([^/]+)", url).group(1)
    if not v3_ok(host): sys.exit("bad v3 checksum: " + url)
    groups.setdefault(host, []).append(r)

out = []
for host, rs in groups.items():
    if len(rs) > 3:
        ru = [r for r in rs if re.search(r"russian|/ru(/|$)", r["onion_url"])]
        rs = (ru[:1] + [r for r in rs if r not in ru[:1]])[:3]
    out.extend(rs)

print("# Onion sites for test/archvm-librewolf-onion.sh, from github.com/alecmuffett/real-world-onion-sites")
print("# master.csv at commit %s (%d rows, %d hosts, %d kept); regenerate with test/onion-sites-update.py." % (commit, len(rows), len(groups), len(out)))
print("# name\turl\tcategory\tflaky(upstream)\tproof_url")
seen = set()
for r in out:
    base = re.sub(r"[^a-z0-9]+", "-", r["site_name"].lower()).strip("-")[:40] or "site"
    name, n = base, 2
    while name in seen: name, n = "%s-%d" % (base, n), n + 1
    seen.add(name)
    print("\t".join([name, r["onion_url"].strip(), r["category"].strip(), "flaky" if r["flaky"].strip() else "",
                     r["proof_url"].strip()]))
