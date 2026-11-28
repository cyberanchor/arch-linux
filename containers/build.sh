#!/bin/bash
# Build the VPN/DNS container images from verified upstream releases and save
# them as OCI archives in /build/work/images (inside hardarch-builder, root).
set -euo pipefail
SB_VER=1.14.6
SB_SHA=002ddb6a750f9de0b4d3b6bfc57e4df1e94a14462754e9f3475ed3d2df95f0ab   # GitHub release asset digest
DC_VER=2.1.21
DC_SHA=22561e748066de5a4a6fc383d7a6bb0826c895b50afe34077a5784eee5e238c0
DC_MINISIGN_KEY=RWTk1xXqcTODeYttYMCMLo0YJHaFEHn7a3akqHlb/7QvIQXHVPxKbjB5      # Frank Denis
W=/build/work/containers; OUT=/build/work/images; SRC=/build/containers
rm -rf $W; mkdir -p $W $OUT; cd $W
pacman -S --noconfirm --needed minisign ca-certificates podman >/dev/null 2>&1
# --- sing-box ---
f=sing-box-$SB_VER-linux-amd64-musl.tar.gz
curl -fsSL -o $f https://github.com/SagerNet/sing-box/releases/download/v$SB_VER/$f
echo "$SB_SHA  $f" | sha256sum -c -
tar xzf $f; mkdir -p sb; cp sing-box-$SB_VER-linux-amd64-musl/sing-box sb/; cp /etc/ssl/certs/ca-certificates.crt sb/
cp $SRC/sing-box/Containerfile sb/
file sb/sing-box
podman build -q --pull=never -t localhost/hardarch-sing-box:$SB_VER sb
podman save --format oci-archive -o $OUT/hardarch-sing-box.tar localhost/hardarch-sing-box:$SB_VER
# --- dnscrypt-proxy ---
f=dnscrypt-proxy-linux_x86_64-$DC_VER.tar.gz
curl -fsSL -o $f https://github.com/DNSCrypt/dnscrypt-proxy/releases/download/$DC_VER/$f
curl -fsSL -o $f.minisig https://github.com/DNSCrypt/dnscrypt-proxy/releases/download/$DC_VER/$f.minisig
echo "$DC_SHA  $f" | sha256sum -c -
minisign -Vm $f -P $DC_MINISIGN_KEY
tar xzf $f; mkdir -p dc; cp linux-x86_64/dnscrypt-proxy dc/; cp /etc/ssl/certs/ca-certificates.crt dc/
cp $SRC/dnscrypt-proxy/Containerfile dc/
file dc/dnscrypt-proxy
podman build -q --pull=never -t localhost/hardarch-dnscrypt-proxy:$DC_VER dc
podman save --format oci-archive -o $OUT/hardarch-dnscrypt-proxy.tar localhost/hardarch-dnscrypt-proxy:$DC_VER
ls -la $OUT
# --- LibreWolf (browser container; Debian base, LibreWolf signed apt repository)
cp -r $SRC/librewolf $W/lw
podman build -q --pull=always -t localhost/hardarch-librewolf:latest $W/lw
podman save --format oci-archive -o $OUT/hardarch-librewolf.tar localhost/hardarch-librewolf:latest
ls -la $OUT
