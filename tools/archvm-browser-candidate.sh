#!/bin/bash
# Build against the frozen Arch snapshot. Never mount the production output
# tree into build-one.sh: it clears /out on entry. All runs have fresh paths.
set -euo pipefail
cd "$(dirname "$(realpath "$0")")/.."
W=${W:-/srv/hardarch/world}
base=${OUTBASE:-/srv/hardarch/tmp-av}
# RECIPE: an Arch librewolf packaging checkout (default: the world's). Its source tarball and .sig must be in $W/srcdest.
recipe=$(realpath -e "${RECIPE:-$W/pkg/librewolf}")
ver=$(cd "$recipe" && bash -c 'source ./PKGBUILD >/dev/null 2>&1; printf %s "$_pkgver"')
[[ $ver =~ ^[0-9][0-9.]*-[0-9]+$ ]] || { echo "cannot read _pkgver from $recipe/PKGBUILD" >&2; exit 2; }
img=localhost/hardarch-world:$(cat "$W/SNAPSHOT")
run=$(mktemp -d "$base/archvm-browser.XXXXXXXX")
echo "Candidate directory $run"
exec > >(tee -a "$run/run.log") 2>&1
trap 'echo "Exit $?"' EXIT
date -u
mkdir "$run"/{sources,out,shstk}
chown 1000:1000 "$run"/{sources,out,shstk}
cp --reflink=auto "$W/srcdest/librewolf-$ver.source.tar.gz"{,.sig} "$run/sources/"
cp -a "$recipe" "$run/recipe"
mkdir -p "$run/world/patches" "$run/test" "$run/overlay-archvm/rootfs/usr/local/bin" "$run/overlay-archvm/rootfs/usr/local/share/applications"
cp world/patches/librewolf* "$run/world/patches/"
cp world/build-one.sh "$run/world/"
cp test/archvm-browser-* "$run/test/"
# The x11 test runs the image overlay's launcher (KI-AV-029), relative to the run directory.
mkdir -p "$run/overlay-archvm/rootfs/usr/local/bin"
cp overlay-archvm/rootfs/usr/local/bin/librewolf-mode "$run/overlay-archvm/rootfs/usr/local/bin/"
chmod 755 "$run/overlay-archvm/rootfs/usr/local/bin/librewolf-mode"
# The x11 test installs the launcher from the image overlay (KI-AV-029); the package does not ship one.
cp overlay-archvm/rootfs/usr/local/bin/librewolf-mode "$run/overlay-archvm/rootfs/usr/local/bin/"
cp overlay-archvm/rootfs/usr/local/share/applications/{librewolf,archvm-strict,archvm-wasm}.desktop "$run/overlay-archvm/rootfs/usr/local/share/applications/"
chmod 755 "$run/world/build-one.sh" "$run/world/patches"
chmod 644 "$run/world/patches/"* "$run/test/"* "$run"/overlay-archvm/rootfs/usr/local/share/applications/*
chmod 755 "$run/overlay-archvm/rootfs/usr/local/bin/librewolf-mode"
cd "$run"
sha256sum recipe/PKGBUILD sources/* world/patches/* world/build-one.sh test/* overlay-archvm/rootfs/usr/local/bin/* overlay-archvm/rootfs/usr/local/share/applications/* > SHA256SUMS
cat SHA256SUMS
podman image inspect "$img" --format '{{.Id}}'
name=archvm-${run##*/}
echo "LibreWolf $ver from $recipe"
# Avoid running two Firefox PGO jobs on the same builder.
if podman container exists world-librewolf-main; then
  echo "Waiting for the active world build"
  podman wait world-librewolf-main || ! podman container exists world-librewolf-main
fi
date -u
sha256sum --check SHA256SUMS
podman run --rm --pull=never --network none --name "$name" --memory 24g --memory-swap 36g \
  -v "$W/snap:/snap:ro" -v "$run/recipe:/pkgsrc:ro" -v "$run/out:/out" \
  -v "$run/sources:/srcdest" -v "$run/shstk:/shstk" \
  -v "$PWD/world/build-one.sh:/world/build-one.sh:ro" -v "$PWD/world/patches:/world/patches:ro" \
  -e PIP_NO_INDEX=1 "$img" /world/build-one.sh librewolf main >"$run/build.log" 2>&1 || {
    tail -30 "$run/build.log"
    exit 1
  }
pkg=("$run"/out/librewolf-[0-9]*.pkg.tar.zst)
hm=(/srv/hardarch/own/out/hardened-malloc/hardened-malloc-[0-9]*.pkg.tar.zst)
[[ ${#pkg[@]} == 1 && -f ${pkg[0]} && ${#hm[@]} == 1 && -f ${hm[0]} ]]
sha256sum "${pkg[0]}"
failed=0
if [[ ! -f "$run/shstk/librewolf.unmarked" || -s "$run/shstk/librewolf.unmarked" ]]; then
  echo "FAIL SHSTK report absent or contains unmarked objects"
  if [[ -f "$run/shstk/librewolf.unmarked" ]]; then cat "$run/shstk/librewolf.unmarked"; fi
  failed=1
fi
# Exercise both independent fixtures even if an ELF check or one test fails.
for check in offline x11; do
  if ! PREBUILD=0 bash "test/archvm-browser-$check.sh" "${pkg[0]}" "${hm[0]}"; then
    echo "FAIL $check"
    failed=1
  fi
done
(( failed == 0 )) || exit 1
echo "Candidate package passed offline checks"
