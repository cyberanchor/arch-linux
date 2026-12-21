#!/bin/bash
# OOM in a 6g light lane: the PKGBUILD runs plain `make -C build`, i.e. one job per CPU (-j12 on the build server), and the
# template-heavy src/rpc and src/wallet translation units (boost serialization, epee) take 1.5-2 GB each with -flto=auto
# ("c++: fatal error: Killed signal terminated program cc1plus", world/logs/monero.log). Cap the job count; flags unchanged.
set -euo pipefail
grep -q '^  make -C build -j3$' PKGBUILD && exit 0
grep -q '^  make -C build$' PKGBUILD || { echo "monero.sh: anchor not found" >&2; exit 1; }
sed -i 's/^  make -C build$/  make -C build -j3/' PKGBUILD
grep -q '^  make -C build -j3$' PKGBUILD
