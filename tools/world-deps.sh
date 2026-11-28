#!/bin/bash
# Collect depends+makedepends (version constraints stripped) of all fetched PKGBUILDs -> $W/tmp/deps.txt
W=${W:-/srv/hardarch/world}
podman run --rm --security-opt label=disable -v "$W/pkg:/pkg:ro" "localhost/hardarch-world:$(cat $W/SNAPSHOT)" bash -c '
  for d in /pkg/*/; do ( rm -rf /tmp/w; cp -a $d /tmp/w; cd /tmp/w && makepkg --printsrcinfo 2>/dev/null ); done |
  sed -n "s/^[[:space:]]*\(depends\|makedepends\) = //p" | sed "s/[<>=:].*//" | sort -u' > "$W/tmp/deps.txt"
wc -l "$W/tmp/deps.txt"
