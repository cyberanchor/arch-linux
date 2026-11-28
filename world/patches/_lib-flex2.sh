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
