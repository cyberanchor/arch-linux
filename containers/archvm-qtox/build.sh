#!/bin/bash
# Build the archvm qTox image into a containers-storage tree (an "additional image store" of the guest), on the build host.
#   containers/archvm-qtox/build.sh [OUTDIR]        default OUTDIR /srv/hardarch/work/archvm/tox-store
# 1. the Alpine minirootfs is fetched THROUGH TOR (SOCKS $TORSOCKS, default 127.0.0.1:9050, a new circuit per file) unless the files
#    are already in $CACHE, then checked: sha256 against the .sha256 of the release and the detached GPG signature against the
#    pinned Alpine release key (fingerprint below, key file keys/alpine-release.asc). Any mismatch stops the build.
# 2. podman builds the Containerfile (apk through the HTTP-to-Tor bridge tools/tor-http-bridge.py, $BRIDGE default 127.0.0.1:8118)
#    into its own graphroot OUTDIR, so the tree contains only this image. The package versions are written into the image
#    (/etc/archvm-qtox-packages.txt) and to OUTDIR/../tox-packages.txt.
# The result is copied into the guest at /usr/lib/containers/storage (vmimage/customize-apps.sh, read-only additional store).
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd); TOP=$(cd "$HERE/../.." && pwd)
OUT=${1:-/srv/hardarch/work/archvm/tox-store}
CACHE=${CACHE:-/srv/hardarch/p7/alpine}
TORSOCKS=${TORSOCKS:-127.0.0.1:9050}; BRIDGE=${BRIDGE:-127.0.0.1:8118}
VER=${ALPINE_VERSION:-3.25.1}; FPR=0482D84022F52DF1C4E7CD43293ACD0907D9495A
F=alpine-minirootfs-$VER-x86_64.tar.gz
U=https://dl-cdn.alpinelinux.org/alpine/v${VER%.*}/releases/x86_64
mkdir -p "$CACHE"
for f in "$F" "$F.asc" "$F.sha256"; do
  [ -s "$CACHE/$f" ] || curl -sS -m 600 --proxy "socks5h://qtox-$RANDOM-$$:x@$TORSOCKS" -o "$CACHE/$f" "$U/$f"
done
( cd "$CACHE" && sha256sum -c "$F.sha256" )
G=$(mktemp -d); trap 'rm -rf "$G"' EXIT; chmod 700 "$G"
gpg --homedir "$G" --batch --import "$TOP/keys/alpine-release.asc" 2>/dev/null
[ "$(gpg --homedir "$G" --with-colons --list-keys | awk -F: '$1=="fpr"{print $10; exit}')" = "$FPR" ] || { echo "pinned key file has the wrong fingerprint" >&2; exit 1; }
gpg --homedir "$G" --batch --status-fd 1 --verify "$CACHE/$F.asc" "$CACHE/$F" 2>/dev/null | grep -q "^\[GNUPG:\] VALIDSIG $FPR " \
  || { echo "signature of $F is not valid for key $FPR" >&2; exit 1; }
echo "minirootfs $F: sha256 and GPG signature of $FPR verified"
rm -rf "${OUT:?}"; mkdir -p "$OUT"; CTX=$(mktemp -d); trap 'rm -rf "$G" "$CTX"' EXIT
cp "$HERE/Containerfile" "$HERE/entrypoint.sh" "$CTX/"; cp "$CACHE/$F" "$CTX/"
RUNROOT=$(mktemp -d /tmp/archvm-qtox-run.XXXXXX)
podman --root "$OUT" --runroot "$RUNROOT" --storage-driver overlay build --network host --no-cache --timestamp 0 \
  --build-arg ROOTFS="$F" --build-arg http_proxy="http://$BRIDGE" --build-arg https_proxy="http://$BRIDGE" \
  -t localhost/archvm-qtox:latest "$CTX"
podman --root "$OUT" --runroot "$RUNROOT" --storage-driver overlay run --rm --network none --entrypoint cat localhost/archvm-qtox:latest /etc/archvm-qtox-packages.txt > "$OUT/../tox-packages.txt"
podman --root "$OUT" --runroot "$RUNROOT" --storage-driver overlay images --format '{{.Repository}}:{{.Tag}} {{.ID}} {{.Size}}'
rm -rf "$RUNROOT"
du -sh "$OUT"; grep -E '^(qtox|toxcore|socat)-' "$OUT/../tox-packages.txt"
