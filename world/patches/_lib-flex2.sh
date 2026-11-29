# sourced by per-package patch scripts: relax only -fstrict-flex-arrays=3 -> =2 for the build.
# Level 3 treats trailing `T x[0]` / `T x[1]` members as real arrays, so old-style flexible arrays trip
# -Werror=array-bounds. Level 2 keeps `x[]` and `x[0]` flexible and still enforces the rest (all other hardening stays on).
# Inserts an export at the top of the first build() in PKGBUILD.
flex2() {
  local f=${1:-PKGBUILD}
  grep -q 'strict-flex-arrays=2' "$f" && return 0
  grep -q '^build() *{' "$f" || { echo "flex2: no build() in $f" >&2; return 1; }
  sed -i '0,/^build() *{/ s//build() {\n  export CFLAGS="${CFLAGS\/\/-fstrict-flex-arrays=3\/-fstrict-flex-arrays=2}" CXXFLAGS="${CXXFLAGS\/\/-fstrict-flex-arrays=3\/-fstrict-flex-arrays=2}"/' "$f"
  grep -q 'strict-flex-arrays=2' "$f" || { echo "flex2: edit failed" >&2; return 1; }
}

# addcflags '-Wno-error=foo': append warning flags to CFLAGS/CXXFLAGS at the top of build() (after flex2 or alone)
addcflags() {
  local fl=$1 f=PKGBUILD
  grep -qF -- "$fl" "$f" && return 0
  grep -q '^build() *{' "$f" || { echo "addcflags: no build() in $f" >&2; return 1; }
  sed -i "0,/^build() *{/ s//build() {\n  export CFLAGS=\"\$CFLAGS $fl\" CXXFLAGS=\"\$CXXFLAGS $fl\"/" "$f"
  grep -qF -- "$fl" "$f" || { echo "addcflags: edit failed" >&2; return 1; }
}

# flex1: like flex2 but -fstrict-flex-arrays=1: trailing `[1]` (the old struct hack `char name[1]` + malloc(sizeof *p + strlen(s)))
# also stays a flexible array. Level 2 still treats `[1]` as a real 1-byte array, so FORTIFY aborts in strcpy/memcpy into it.
# Use only where the code base has dozens of struct-hack members whose allocations rely on the +1 slack of sizeof (audit infeasible).
flex1() {
  local f=${1:-PKGBUILD}
  grep -q 'strict-flex-arrays=1' "$f" && return 0
  grep -q '^build() *{' "$f" || { echo "flex1: no build() in $f" >&2; return 1; }
  sed -i '0,/^build() *{/ s//build() {\n  export CFLAGS="${CFLAGS\/\/-fstrict-flex-arrays=3\/-fstrict-flex-arrays=1}" CXXFLAGS="${CXXFLAGS\/\/-fstrict-flex-arrays=3\/-fstrict-flex-arrays=1}"/' "$f"
  grep -q 'strict-flex-arrays=1' "$f" || { echo "flex1: edit failed" >&2; return 1; }
}
