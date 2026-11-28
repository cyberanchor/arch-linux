#!/bin/bash
# OOM (memcg 3g light lane) while LTO-linking the server/tests/* binaries: the PKGBUILD calls plain `ninja -C build`
# (nproc+2 parallel jobs, ignores NINJAFLAGS), several lto1 ltrans processes at once exhaust the cgroup
# ("Killed signal terminated program lto1", then a half-written asm file). Cap ninja at 3 jobs; flags unchanged.
set -euo pipefail
f=PKGBUILD
grep -q 'ninja -j3 -C' "$f" && exit 0
sed -i '/^build() *{/,/^}/ s/\bninja -C /ninja -j3 -C /' "$f"
grep -q 'ninja -j3 -C' "$f" || { echo "spice.sh: edit failed" >&2; exit 1; }
