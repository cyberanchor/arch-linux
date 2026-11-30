#!/bin/bash
# Build the LibreWolf browser container image and save it as an OCI archive (called by containers/build.sh; also standalone).
#   OUT=/build/work/images SRC=/build/containers W=/build/work/containers LW_STORAGE=/var/tmp/x bash containers/librewolf/build.sh
# LW_STORAGE: private podman storage (not the host's), like MON_STORAGE of containers/monitoring/build.sh.
# Debian stable-slim is pinned by digest (BASE_DIGEST); bump it on purpose. The browser itself is NOT pinned: apt installs the current
# LibreWolf of the signed repository (a browser must be updated, not frozen); the version lands in $OUT/hardarch-librewolf.version.
set -euo pipefail
OUT=${OUT:-/build/work/images}; SRC=${SRC:-/build/containers}; W=${W:-/build/work/containers}
BASE_DIGEST=${BASE_DIGEST:-}
if [ -n "${LW_STORAGE:-}" ]; then
  podman() { command nice -n 10 podman --root "$LW_STORAGE/storage" --runroot "$LW_STORAGE/run" "$@"; }
fi
mkdir -p "$OUT" "$W"; rm -rf "$W/lw"; cp -r "$SRC/librewolf" "$W/lw"
base=docker.io/library/debian:stable-slim
if [ -n "$BASE_DIGEST" ]; then base=docker.io/library/debian@$BASE_DIGEST; fi
podman pull -q "$base" >/dev/null
echo "base $(podman image inspect "$base" --format '{{.Digest}}')" > "$OUT/hardarch-librewolf.version"
podman build -q --pull=never --build-arg "BASE=$base" -t localhost/hardarch-librewolf:latest "$W/lw" >/dev/null
podman run --rm --entrypoint cat localhost/hardarch-librewolf:latest /usr/share/hardarch-librewolf.version >> "$OUT/hardarch-librewolf.version"
podman save --format oci-archive -o "$OUT/hardarch-librewolf.tar" localhost/hardarch-librewolf:latest
cat "$OUT/hardarch-librewolf.version"; ls -la "$OUT/hardarch-librewolf.tar"
