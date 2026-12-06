#!/usr/bin/python3 -I
"""pkgname -> {base, version} from an uncompressed pacman repo db tar.
usage: repo_meta.py hardarch.db.tar > repo-meta.json   (zstd -dc < hardarch.db > hardarch.db.tar)"""
import json, sys, tarfile

meta = {}
with tarfile.open(sys.argv[1]) as t:
    for m in t.getmembers():
        if not m.name.endswith("/desc"):
            continue
        d = {}
        for block in t.extractfile(m).read().decode().split("\n\n"):
            lines = block.strip().split("\n")
            if lines and lines[0].startswith("%"):
                d[lines[0].strip("%")] = lines[1:]
        meta[d["NAME"][0]] = {"base": d.get("BASE", d["NAME"])[0], "version": d["VERSION"][0]}
json.dump(meta, sys.stdout)
