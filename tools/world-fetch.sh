#!/bin/bash
# Fetch Arch PKGBUILD repos (tag == snapshot version) for all pkgbases in $W/bases.txt
# usage: world-fetch.sh [pkgbase ...]   (default: all missing/failed)
W=${W:-/srv/hardarch/world}
JOBS=${JOBS:-8}
BASES=${BASES:-$W/bases.txt}   # lines: pkgbase version arch
GITPX=; [ -n "${TORPROXY:-}" ] && GITPX="http.proxy=socks5h://f-$$:x@$TORPROXY"   # all clones through Tor
mkdir -p "$W/pkg" "$W/fetch"
: > "$W/fetch/failures.txt.new"

proj() {  # pkgctl-style project name
  local n=$1
  [ "$n" = tree ] && { echo unix-tree; return; }
  n=${n//+/plus}
  echo "${n//[^A-Za-z0-9_.-]/-}"
}

fetch_one() {
  local base=$1 ver=$2 tag dir=$W/pkg/$1 try
  tag=${ver//:/-}
  if [ -f "$dir/PKGBUILD" ] && [ "$(cat "$dir/.fetched-version" 2>/dev/null)" = "$ver" ]; then echo "ok $base (cached)"; return 0; fi
  for try in 1 2 3 4; do
    rm -rf "$dir"
    if git ${GITPX:+-c "$GITPX"} clone -q --depth 1 --branch "$tag" "https://gitlab.archlinux.org/archlinux/packaging/packages/$(proj "$base").git" "$dir" 2>"$W/fetch/$base.err"; then
      # verify version
      local e r v
      e=$(sed -n 's/^epoch=\(.*\)/\1/p' "$dir/PKGBUILD" | head -1 | tr -d "\"'")
      v=$(sed -n 's/^pkgver=\(.*\)/\1/p' "$dir/PKGBUILD" | head -1 | tr -d "\"'")
      r=$(sed -n 's/^pkgrel=\(.*\)/\1/p' "$dir/PKGBUILD" | head -1 | tr -d "\"'")
      local full="${e:+$e:}$v-$r"
      if [ "$full" = "$ver" ] || [ -z "$v" ] || [[ "$v" == *'$'* ]]; then
        # (pkgver using shell expansion is validated by the tag itself)
        echo "$ver" > "$dir/.fetched-version"; echo "ok $base"; return 0
      fi
      echo "$base $ver MISMATCH PKGBUILD=$full" >> "$W/fetch/failures.txt.new"; echo "mismatch $base $full != $ver"; return 1
    fi
    sleep $((try*3))
  done
  echo "$base $ver CLONE-FAILED $(tail -1 "$W/fetch/$base.err")" >> "$W/fetch/failures.txt.new"
  echo "fail $base"; return 1
}
export -f fetch_one proj; export W GITPX

if [ $# -gt 0 ]; then
  for b in "$@"; do grep "^$b " "$BASES"; done
else cat "$BASES"; fi | awk '{print $1" "$2}' | xargs -P "$JOBS" -L1 bash -c 'fetch_one "$0" "$1"' > "$W/fetch/fetch.log"
mv "$W/fetch/failures.txt.new" "$W/fetch/failures.txt"
echo "fetched: $(ls -d $W/pkg/*/ 2>/dev/null | wc -l) dirs; failures: $(wc -l < $W/fetch/failures.txt)"
