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
# podman 6 in hardarch-builder (2026-12-07): the build puts an overlay over its context directory, and its upper dir cannot live on
# the container's own overlay /var/tmp ("invalid argument"); RUN steps in a nested bridge network cannot resolve names. So:
# temporary files under $W, and the RUN steps use the network of hardarch-builder.
export TMPDIR=$W/tmp; mkdir -p "$TMPDIR"
base=docker.io/library/debian:stable-slim
if [ -n "$BASE_DIGEST" ]; then base=docker.io/library/debian@$BASE_DIGEST; fi
podman pull -q "$base" >/dev/null
echo "base $(podman image inspect "$base" --format '{{.Digest}}')" > "$OUT/hardarch-librewolf.version"
podman build -q --pull=never --network host --build-arg "BASE=$base" -t localhost/hardarch-librewolf:latest "$W/lw" >/dev/null
podman run --rm --network none --entrypoint cat localhost/hardarch-librewolf:latest /usr/share/hardarch-librewolf.version >> "$OUT/hardarch-librewolf.version"
podman save --format oci-archive -o "$OUT/hardarch-librewolf.tar" localhost/hardarch-librewolf:latest
# the PaX flag of the Containerfile must be in the saved layers: without it the hybrid kernel kills LibreWolf at start
python3 -I - "$OUT/hardarch-librewolf.tar" <<'PY'
import sys, tarfile
want, found = {"usr/share/librewolf/librewolf", "usr/share/librewolf/librewolf-bin"}, {}
with tarfile.open(sys.argv[1]) as outer:
    for m in outer.getmembers():
        if not m.name.startswith("blobs/sha256/"): continue
        try:
            with tarfile.open(fileobj=outer.extractfile(m), mode="r|*") as layer:
                for e in layer:
                    n = e.name[2:] if e.name.startswith("./") else e.name
                    if n in want: found[n] = e.pax_headers.get("SCHILY.xattr.user.pax.flags")
        except tarfile.ReadError: pass       # config and manifest blobs
bad = sorted(f for f in want if found.get(f) != "m")
if bad: sys.exit("user.pax.flags=m missing in the saved image: " + ", ".join(bad))
print("user.pax.flags=m on " + ", ".join(sorted(want)))
PY
cat "$OUT/hardarch-librewolf.version"; ls -la "$OUT/hardarch-librewolf.tar"
