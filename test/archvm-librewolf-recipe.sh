#!/bin/bash
# Usage: test/archvm-librewolf-recipe.sh /path/to/pristine/PKGBUILD
# Only run on the trusted Arch recipe. Exercise package() with placeholder files.
set -euo pipefail
patcher=$(realpath "$(dirname "$0")/../world/patches/librewolf.sh")
recipe=$(realpath -e "${1:?expected the pristine LibreWolf PKGBUILD}")
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
(
  startdir=$tmp/recipe
  srcdir=$startdir/src
  pkgdir=$startdir/pkg
  mkdir -p "$srcdir" "$pkgdir"
  cd "$startdir"
  cp "$recipe" PKGBUILD
  bash "$patcher"
  bash -n PKGBUILD
  cp PKGBUILD expected
  bash "$patcher"
  cmp PKGBUILD expected
  sed -i '/archvm-lock.cfg/d' PKGBUILD
  if bash "$patcher" 2>/dev/null; then echo "accepted partial patch" >&2; exit 1; fi
  cp expected PKGBUILD
  source ./PKGBUILD
  cd "$srcdir"
  mkdir "librewolf-$_pkgver"
  touch librewolf.desktop
  (
    cd "librewolf-$_pkgver"
    mkdir -p obj/dist/librewolf/distribution browser/branding/librewolf/content
    touch obj/dist/librewolf/librewolf.cfg
    echo '{"policies":{"DisableTelemetry":true}}' >obj/dist/librewolf/distribution/policies.json
    touch browser/branding/librewolf/default{16,32,48,64,128,256}.png
    touch browser/branding/librewolf/content/about-logo{,@2x}.png
  )
  package >"$startdir/package.log"
  cd "$pkgdir"
  cmp usr/lib/librewolf/librewolf.cfg "$startdir/archvm-lock.cfg"
  jq -e '.policies | .DisableTelemetry and .Proxy.Locked and .Proxy.UseProxyForDNS and
    .Proxy.SOCKSProxy == "127.0.0.1:9150" and .DNSOverHTTPS.Locked and .DNSOverHTTPS.Enabled == false' \
    usr/lib/librewolf/distribution/policies.json >/dev/null
  test -x usr/bin/librewolf-mode
  grep -Fxq 'Exec=/usr/bin/librewolf-mode hardened %u' usr/share/applications/librewolf.desktop
  grep -Fxq 'Exec=/usr/bin/librewolf-mode hardened-wasm %u' usr/share/applications/archvm-wasm.desktop
  grep -Fxq 'Exec=/usr/bin/librewolf-mode strict %u' usr/share/applications/archvm-strict.desktop
  [[ $(grep -l MimeType usr/share/applications/*.desktop) == usr/share/applications/librewolf.desktop ]]
  if usr/bin/librewolf-mode invalid 2>/dev/null; then exit 1; fi
  if grep -q 'librewolf-isolation\|disable-jit' "$startdir/PKGBUILD"; then echo "isolation or no-JIT left in the recipe" >&2; exit 1; fi
  echo "PASS recipe and package fixture"
)
