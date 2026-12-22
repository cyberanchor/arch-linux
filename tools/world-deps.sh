#!/bin/bash
# Collect depends+makedepends (version constraints stripped) of fetched PKGBUILDs -> $W/tmp/deps.txt (or $OUT)
# env: SNAPSHOT (image tag, default $W/SNAPSHOT), PKGDIR (default $W/pkg), PKGS="a b c" (only these pkgbases), OUT
W=${W:-/srv/hardarch/world}
SNAPSHOT=${SNAPSHOT:-$(cat $W/SNAPSHOT)}; PKGDIR=${PKGDIR:-$W/pkg}; OUT=${OUT:-$W/tmp/deps.txt}
podman run --rm --security-opt label=disable -e "PKGS=${PKGS:-}" -v "$PKGDIR:/pkg:ro" "localhost/hardarch-world:$SNAPSHOT" bash -c '
  if [ -n "$PKGS" ]; then dirs=$(for p in $PKGS; do echo /pkg/$p/; done); else dirs=$(echo /pkg/*/); fi
  for d in $dirs; do ( rm -rf /tmp/w; cp -a $d /tmp/w; cd /tmp/w && makepkg --printsrcinfo 2>/dev/null ); done |
  sed -n "s/^[[:space:]]*\(depends\|makedepends\|checkdepends\) = //p" | sed "s/[<>=:].*//" | sort -u' > "$OUT"
wc -l "$OUT"
