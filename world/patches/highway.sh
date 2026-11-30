#!/bin/bash
# OOM even in an 8g container: `cmake --build build` runs make -j12 and every heavily templated SIMD test TU
# (cc1plus with -O2 + LTO) takes 1-2 GB. Cap the parallelism; flags unchanged.
set -euo pipefail
grep -q 'cmake --build build -j4' PKGBUILD && exit 0
grep -q '^    cmake --build build$' PKGBUILD || { echo "highway.sh: anchor not found" >&2; exit 1; }
sed -i 's/^    cmake --build build$/    cmake --build build -j4/' PKGBUILD
grep -q 'cmake --build build -j4' PKGBUILD
