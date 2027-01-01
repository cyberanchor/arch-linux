#!/bin/bash
# Rebuild OUR packages (tools/own-packages.txt) with the world hardening flags, one fresh container at a time.
#   tools/own-build.sh [--side] [--check|--nocheck] [--no-repo] [name ...]     (no name = the whole list, in order)
# Same container image, makepkg flags (world/makepkg-hardarch.conf), build script (world/build-one.sh: key import, patch hook,
# pkgrel += .1, SHSTK check) as the world rebuild. Differences: the PKGBUILD comes from the own source dirs, a local repo
# of our own outputs ([hardarch-own], first in pacman.conf) supplies our packages as makedepends, and conflicting
# installs (pam-selinux over pam, ...) are answered with yes (PACMAN_OPTS --ask=4, as the selinux tree's own build script does).
# State dir O=/srv/hardarch/own: out/<name>/*.pkg.tar.zst (read by tools/repo-assemble.py), logs/, status/, shstk/, srcdest/,
# repo/ (repo-add db for the containers), stage/, pacman.conf.
#   --side     output to out-side/<name>, status/logs suffixed .side, local repo untouched (e.g. a long check() run)
#   --check    force check() for every package of this run (marker file in srcdest), --nocheck ignore the list's "check"
# Patches: world/patches/<name>.sh of this worktree (mounted /world/patches), as for the world rebuild.
#   TORPROXY=127.0.0.1:9050  send every download of the build through Tor (always set it on the build server)
# No renice anywhere except nice 10 for our own podman process.
set -u
WT=$(cd "$(dirname "$0")/.." && pwd)
O=${O:-/srv/hardarch/own}; W=${W:-/srv/hardarch/world}
IMG=${IMG:-localhost/hardarch-world:$(cat "$W/SNAPSHOT")}
LIST=$WT/tools/own-packages.txt
SIDE=0; FORCECHECK=0; NOCHECK=0; NOREPO=0; names=()
while [ $# -gt 0 ]; do case $1 in
  --side) SIDE=1; NOREPO=1;; --check) FORCECHECK=1;; --nocheck) NOCHECK=1;; --no-repo) NOREPO=1;;
  -h|--help) sed -n '2,15p' "$0"; exit 0;; -*) echo "unknown option $1" >&2; exit 2;; *) names+=("$1");; esac; shift; done
SFX=""; OUTD=out; [ $SIDE = 1 ] && { SFX=.side; OUTD=out-side; }
mkdir -p "$O"/{out,out-side,logs,status,shstk,srcdest,repo,stage}; chmod 1777 "$O"/{srcdest,shstk}
say() { echo "$(date -u +%FT%TZ) [own] $*" | tee -a "$O/run.log"; }

# pacman.conf: our local repo first, the frozen snapshot behind it
sed 's#^\[core\]#[hardarch-own]\nSigLevel = Never\nServer = file:///own\n\n[core]#' "$WT/world/pacman.conf" > "$O/pacman.conf"
printf '# own packages: answer pacman conflict questions with yes (pam-selinux replaces pam, ...), like build_hardarch.sh\nPACMAN_OPTS+=(--ask=4)\n' > "$O/zz-own.conf"

update_repo() { # hard-link the newest build of every name into repo/, rebuild the db (throw-away root container)
  ( cd "$O/repo" && rm -f ./*.pkg.tar.zst ./hardarch-own.db* ./hardarch-own.files*
    for f in "$O"/out/*/*.pkg.tar.zst; do [ -e "$f" ] && ln -f "$f" . ; done ) 
  ls "$O"/repo/*.pkg.tar.zst >/dev/null 2>&1 || { empty_db; return 0; }
  podman run --rm --security-opt label=disable --user root -v "$O/repo:/repo" "$IMG" \
    bash -c 'cd /repo && repo-add -q hardarch-own.db.tar.zst *.pkg.tar.zst' >> "$O/run.log" 2>&1
}
empty_db() { [ -e "$O/repo/hardarch-own.db.tar.zst" ] || tar -C /tmp --zstd -cf "$O/repo/hardarch-own.db.tar.zst" -T /dev/null; }

stage() { # copy the PKGBUILD dir, minus build trees, packages and downloaded sources (those go to srcdest)
  local n=$1 src=$2 st=$O/stage/$1 e b
  rm -rf "$st"; mkdir -p "$st"
  for e in "$src"/* "$src"/.[!.]*; do
    [ -e "$e" ] || continue; b=$(basename "$e")
    case $b in src|pkg|*.pkg.tar.*) continue;; esac
    if { [ -d "$e" ] && [ -f "$e/HEAD" ] && [ -d "$e/objects" ]; } || \
       { [ -f "$e" ] && case $b in *.tar.*|*.tgz|*.tar|*.sig|*.asc|*.sign|*.patch.zst) true;; *) false;; esac; }; then
      [ -e "$O/srcdest/$b" ] || cp -al "$e" "$O/srcdest/$b" 2>/dev/null || cp -a "$e" "$O/srcdest/$b"   # makepkg's SRCDEST
    else cp -a "$e" "$st/"; fi
  done
  chmod -R a+rX "$st"; chmod 777 "$O/srcdest"
}

build_one() { # name srcdir flags...
  local n=$1 s=$2; shift 2; local chk=0 mem=6g ver rc t0 secs unm
  for f in "$@"; do case $f in check) chk=1;; mem=*) mem=${f#mem=};; esac; done
  [ $FORCECHECK = 1 ] && chk=1; [ $NOCHECK = 1 ] && chk=0
  case $s in pkgbuilds/*) if [ -f "$WT/$s/PKGBUILD" ]; then s=$WT/$s; else s=/opt/arch-linux/$s; fi;; selinux/*) s=/srv/hardarch/src/$s;; esac   # this worktree first, so branch-only pkgbuilds build
  [ -f "$s/PKGBUILD" ] || { say "$n: no PKGBUILD in $s"; return 1; }
  stage "$n" "$s" || return 1
  # Keep the pinned SELinux checkout untouched. Apply ArchVM's source
  # version and checksum updates only to the disposable copy.
  local delta="$WT/pkgbuilds/selinux-upstream/archvm/$n.patch"
  if [ -f "$delta" ]; then
    patch -d "$O/stage/$n" -p1 --fuzz=0 --batch --forward < "$delta" || {
      say "$n: source update does not match the pinned recipe"
      return 1
    }
  fi
  rm -rf "$O/$OUTD/$n"; mkdir -p "$O/$OUTD/$n"; chmod 777 "$O/$OUTD/$n"
  [ $chk = 1 ] && { : > "$O/srcdest/_check-$n"; chmod 666 "$O/srcdest/_check-$n"; }
  : > "$O/logs/$n$SFX.log"; rm -f "$O/shstk/$n.unmarked" "$O/shstk/$n.noibt"
  echo "building 0 0 - $(date +%s)" > "$O/status/$n$SFX"
  say "start $n (check=$chk mem=$mem side=$SIDE)"; t0=$(date +%s)
  local extra=(); [ -d "$WT/world/patches" ] && extra+=(-v "$WT/world/patches:/world/patches:ro")
  if [ -n "${TORPROXY:-}" ]; then # all downloads of the build through Tor (same as tools/world-run.sh), own circuit per build
    local px="socks5h://own-$n-$RANDOM:x@$TORPROXY"
    [ -f "$WT/world/dirmngr-tor.conf" ] && extra+=(-v "$WT/world/dirmngr-tor.conf:/etc/gnupg/dirmngr.conf:ro")
    extra+=(--network host -e "ALL_PROXY=$px" -e "all_proxy=$px" -e "HTTPS_PROXY=$px" -e "https_proxy=$px" -e "HTTP_PROXY=$px" -e "http_proxy=$px" -e "NO_PROXY=localhost,127.0.0.1" -e "no_proxy=localhost,127.0.0.1")
  fi
  nice -n 10 podman run --rm --name "own-$n$SFX" --security-opt label=disable --memory "$mem" --memory-swap "$((${mem%g}+4))g" \
    -v "$W/snap:/snap:ro" -v "$O/stage/$n:/pkgsrc:ro" -v "$O/$OUTD/$n:/out" -v "$O/srcdest:/srcdest" -v "$O/shstk:/shstk" \
    -v "$O/repo:/own:ro" -v "$O/repo/hardarch-own.db.tar.zst:/var/lib/pacman/sync/hardarch-own.db:ro" \
    -v "$O/pacman.conf:/etc/pacman.conf:ro" -v "$WT/world/makepkg-hardarch.conf:/etc/makepkg.conf.d/zz-hardarch.conf:ro" \
    -v "$O/zz-own.conf:/etc/makepkg.conf.d/zz-own.conf:ro" -v "$WT/world/build-one.sh:/world/build-one.sh:ro" "${extra[@]}" \
    "$IMG" /world/build-one.sh "$n" main >> "$O/logs/$n$SFX.log" 2>&1 < /dev/null
  rc=$?; secs=$(( $(date +%s)-t0 )); rm -f "$O/srcdest/_check-$n"
  unm=$(wc -l < "$O/shstk/$n.unmarked" 2>/dev/null) || unm=0
  ver=$(ls "$O/$OUTD/$n"/*.pkg.tar.zst 2>/dev/null | head -1 | sed -E 's#.*/##; s/-(x86_64|any)\.pkg\.tar\.zst$//; s/^.*-([^-]+-[^-]+)$/\1/')
  if [ $rc -eq 0 ] && ls "$O/$OUTD/$n"/*.pkg.tar.zst >/dev/null 2>&1; then
    echo "ok $secs $unm $ver" > "$O/status/$n$SFX"; say "ok $n $ver ${secs}s shstk-unmarked=$unm"
    [ $NOREPO = 0 ] && update_repo
  else echo "fail $secs 0 ${ver:--} rc=$rc" > "$O/status/$n$SFX"; say "FAIL $n rc=$rc ${secs}s (log $O/logs/$n$SFX.log)"; return 1; fi
}

update_repo
rc=0; while read -r n s fl; do
  case $n in ''|'#'*) continue;; esac
  if [ ${#names[@]} -gt 0 ]; then case " ${names[*]} " in *" $n "*) ;; *) continue;; esac; fi
  build_one "$n" "$s" $fl || rc=1
done < "$LIST"
say "finished rc=$rc"; exit $rc
