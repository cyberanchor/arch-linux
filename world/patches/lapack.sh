#!/bin/bash
# SHSTK: Fortran objects get the GNU property note only with -fcf-protection (Arch's FFLAGS lack it).
# Pass it explicitly to both cmake configures (build/ and build64/).
set -euo pipefail
f=PKGBUILD
grep -q 'CMAKE_Fortran_FLAGS' "$f" && exit 0
n=$(grep -cxF '    -DCMAKE_Fortran_COMPILER=gfortran \' "$f" || true)
[ "$n" = 2 ] || { echo "lapack.sh: expected 2 CMAKE_Fortran_COMPILER lines, found $n" >&2; exit 1; }
sed -i '/^    -DCMAKE_Fortran_COMPILER=gfortran \\$/a\    -DCMAKE_Fortran_FLAGS="${FFLAGS:-} -fcf-protection" \\' "$f"
[ "$(grep -c 'CMAKE_Fortran_FLAGS' "$f")" = 2 ] || { echo "lapack.sh: edit failed" >&2; exit 1; }
