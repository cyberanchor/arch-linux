#!/bin/bash
# Run tools/archvm-browser-candidate.sh on the second builder ("testserver": 8 threads, 31 GB RAM, 4 GB swap, no other load).
# The candidate tool hard-codes `--memory 24g --memory-swap 36g` (sized for workserver with its large swap). On a 4 GB-swap
# host the Firefox LTO link (rustc gkrust ~19 GB RSS) plus 8 clang++ jobs exceeds 24g, the container sits at memory.max
# (memory.events max grows), I/O pressure goes to 95 % and rustc makes no progress. This wrapper runs a temporary copy of
# the tool with the limits taken from MEM (default 27g, leaves ~4 GB for the host) and SWAPX (default 4g); the original file is not changed.
# usage: RECIPE=/srv/hardarch/tmp-av/lw162/recipe [MEM=27g] [SWAPX=4g] tools/archvm-testserver-build.sh
set -euo pipefail
here=$(dirname "$(realpath "$0")")
src=$here/archvm-browser-candidate.sh
mem=${MEM:-27g}; swapx=${SWAPX:-4g}
[[ $(grep -c -- '--memory 24g --memory-swap 36g' "$src") == 1 ]] || { echo "candidate tool changed: memory options not found exactly once" >&2; exit 2; }
tmp=$(mktemp "$here/.archvm-candidate-mem.XXXXXX.sh")
trap 'rm -f "$tmp"' EXIT
sed "s/--memory 24g --memory-swap 36g/--memory $mem --memory-swap \$(( ${mem%g} + ${swapx%g} ))g/" "$src" >"$tmp"
bash "$tmp" "$@"
