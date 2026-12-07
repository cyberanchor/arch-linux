#!/bin/bash
# Monitoring stack images: official upstream images pinned by digest, retagged and
# saved as OCI archives in /build/work/images-mon (inside hardarch-builder, root).
# build-rootfs.sh copies them next to the VPN/DNS images. Run:
#   OUT=... SRC=... W=... MON_STORAGE=/var/tmp/x bash build.sh   (all optional)
set -euo pipefail
OUT=${OUT:-/build/work/images-mon}; SRC=${SRC:-/build/containers}; W=${W:-/build/work/containers-mon}
if [ -n "${MON_STORAGE:-}" ]; then  # private podman storage (not the host's)
  podman() { command nice -n 10 podman --root "$MON_STORAGE/storage" --runroot "$MON_STORAGE/run" "$@"; }
fi
mkdir -p "$OUT" "$W"
# podman 6 in hardarch-builder (2026-12-07): the build puts an overlay over its context directory, and its upper dir cannot live on
# the container's own overlay /var/tmp ("invalid argument"); the RUN step (suricata-update) in a nested bridge network cannot resolve names. So:
# temporary files under $W, and the RUN steps use the network of hardarch-builder.
export TMPDIR=$W/tmp; mkdir -p "$TMPDIR"
mon() { # source-image(by digest) local-name version
  podman pull -q "$1" >/dev/null
  podman tag "$1" "localhost/hardarch-$2:$3"
  podman save --format oci-archive -o "$OUT/hardarch-$2.tar" "localhost/hardarch-$2:$3"
  echo "$2 $3 $(podman image inspect "$1" --format '{{.Digest}}')" >> "$OUT/monitoring-digests.txt"
}
: > "$OUT/monitoring-digests.txt"
mon docker.io/grafana/grafana-oss@sha256:b8f6abae513b839b2f3487343fa5e44d9c9d7871271fdd17689c4c452cb8098e grafana 13.0.2
mon docker.io/grafana/loki@sha256:a553c31d41ebd82bc676c87835bbfd6d7625b5382d1884fe124fc81de01c3461 loki 3.7.11
mon docker.io/grafana/alloy@sha256:f520f92be9ec37af83df426692d578411f039b0663e0456812c8f39015af8f8f alloy 1.22.0
mon quay.io/prometheus/prometheus@sha256:89c1a644817e9ad70fa2af76c84898e327c1de7063735f962e8313b1e28672c3 prometheus 3.16.0
mon quay.io/prometheus/node-exporter@sha256:011e2d12c5bff759b90804bda642664775d7b4b127bf5148539bb82d3f590bb7 node-exporter 1.13.1
# Suricata 8.0.8 with the ET Open rules baked in (works offline; rule updates = rebuild)
podman pull -q docker.io/jasonish/suricata@sha256:a8277a84662969927de6bf6fd1848f64f353e47dd498d1b7d11f75b89096be1f >/dev/null
rm -rf "$W/suricata"; cp -r "$SRC/monitoring/suricata" "$W/suricata"
podman build -q --pull=never --network host -t localhost/hardarch-suricata:8.0.8 "$W/suricata"
podman save --format oci-archive -o "$OUT/hardarch-suricata.tar" localhost/hardarch-suricata:8.0.8
echo "suricata 8.0.8 $(podman image inspect localhost/hardarch-suricata:8.0.8 --format '{{.Id}}')" >> "$OUT/monitoring-digests.txt"
ls -la "$OUT"
