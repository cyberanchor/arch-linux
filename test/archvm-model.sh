#!/bin/bash
# Offline measurement of the P0 image builder. Run as a regular user on Linux.
# Requires standard GNU utilities and squashfs-tools with zstd.
# By default report observations. Use --check to fail on build discrepancies.
set -Eeuo pipefail   # -E: the ERR trap below must also fire inside build()
if (( EUID == 0 )); then echo "Run as a regular user." >&2; exit 2; fi
cd "$(dirname "$0")/.."
unset EXTRA_KERNEL
export LC_ALL=C
umask 022
tmp=$(mktemp -d /tmp/archvm-model.XXXXXXXX)
trap 'rm -rf "${tmp:?}"' EXIT
export HB=$tmp/src HW=$tmp/work HR=$tmp/repo HL=$tmp/logs
mkdir -p "$HB" "$HR/hardarch-hybrid/x86_64"
cp -R packages vmimage overlay-archvm conf "$HB/"
touch "$HR/hardarch-hybrid/x86_64/hardarch.db.sig"
echo release > "$HR/hardarch-hybrid/MODE"
out=$HW/archvm
findings=0
issue() { echo "CHECK $*"; findings=$((findings+1)); }

# Start a fresh shell per run to preserve the builder's errexit and EXIT trap.
# Stub repository, package, mount and chroot operations. Keep the actual overlay
# copy, kernel selection, pacman.conf generation and SquashFS packing.
build() {
  bash -s -- --repo hardarch-hybrid "$@" > "$tmp/build.log" 2>&1 <<'MODEL'
gpg() { echo 'fpr:::::::::fixture:'; }
pacman-key() { :; }
mountpoint() { return 1; }
umount() { echo "Unexpected mount" >&2; exit 1; }
pacstrap() {
  local root=$4
  [[ $1 == -C && $3 == -G && $root == "$HW/archvm/rootfs-$FLAVOUR" ]] || return 1
  shift 4
  printf '%s\n' "$@" > "$root/requested"
  mkdir -p "$root"/{root,etc/ssh,usr/lib/modules/7-hybrid}
  echo hybrid > "$root/usr/lib/modules/7-hybrid/vmlinuz"
  echo linux-hardened-custom > "$root/usr/lib/modules/7-hybrid/pkgbase"
  if [[ ${EXTRA_KERNEL:-0} == 1 ]]; then
    mkdir -p "$root/usr/lib/modules/6-other"
    echo other > "$root/usr/lib/modules/6-other/vmlinuz"
    echo other > "$root/usr/lib/modules/6-other/pkgbase"
  fi
}
arch-chroot() { echo "$2" >> "$1/steps"; }
setfattr() { echo "setfattr $4" >> "${5%/etc/resolv.conf}/steps"; }
pacman() { cat "$2/requested"; }
source "$HB/vmimage/build-vmimage.sh"
MODEL
}
trap 'cat "$tmp/build.log" >&2' ERR
# The source modes in a Git checkout depend on the checkout umask.
chmod -R u=rwX,go=rX "$HB/overlay-archvm/rootfs"
for flavour in release debug; do
  for sel in 1 0; do
    args=(--flavour "$flavour")
    if (( !sel )); then args+=(--no-selinux); fi
    build "${args[@]}"
    root=$out/rootfs-$flavour
    list=$out/packages-$flavour.txt
    echo "$flavour selinux=$sel requested=$(wc -l < "$list") steps=$(paste -sd, "$root/steps")"
    sort -cu "$list"
    grep -qx /bin/bash "$root/steps"
    if (( sel )); then
      grep -qx setfiles "$root/steps"
      grep -qx openssh-selinux "$list"
      if grep -qx openssh "$list"; then issue "Both OpenSSH variants requested"; fi
    else
      grep -qx openssh "$list"
      if grep -qx setfiles "$root/steps"; then issue "Unexpected setfiles"; fi
    fi
    if [[ $flavour == debug ]]; then
      for pkg in strace lsof tcpdump; do grep -qx "$pkg" "$list"; done
    elif grep -qxE 'strace|lsof|tcpdump|sudo(-selinux)?' "$list"; then
      issue "Unexpected release request"
    fi
    dest=$tmp/$flavour-$sel
    unsquashfs -no-xattrs -no-progress -d "$dest" "$out/archvm-$flavour.sfs" >/dev/null
    cmp "$dest/etc/tor/torrc" "$HB/overlay-archvm/rootfs/etc/tor/torrc"
    grep -qx 'nameserver 127.0.0.1' "$dest/etc/resolv.conf"
    if (( sel )); then grep -qx 'setfattr system_u:object_r:net_conf_t:s0' "$root/steps"; fi
  done
done

mv "$HB/packages/archvm-apps.txt" "$tmp/apps"
if build; then
  issue "Missing apps list accepted ($(wc -l < "$out/packages-release.txt") requests)"
else
  grep -Fq archvm-apps.txt "$tmp/build.log"
fi
mv "$tmp/apps" "$HB/packages/archvm-apps.txt"

echo testfill > "$HR/hardarch-hybrid/MODE"
if build; then
  issue "Release build accepted a testfill repository"
else
  grep -iq testfill "$tmp/build.log"
fi
echo release > "$HR/hardarch-hybrid/MODE"

if EXTRA_KERNEL=1 build; then
  if [[ $(<"$out/vmlinuz-release") != hybrid ]]; then
    issue "Selected $(<"$out/vmlinuz-release") instead of hybrid with two kernels"
  fi
else
  grep -Eiq 'kernel|vmlinuz' "$tmp/build.log"
fi

chmod -R o-rwx "$HB/overlay-archvm/rootfs"
build
unsquashfs -no-xattrs -no-progress -d "$tmp/unpacked" "$out/archvm-release.sfs" >/dev/null
for path in . etc etc/ssh/ssh_config.d/50-archvm-tor.conf; do
  mode=$(stat -c %a "$tmp/unpacked/$path")
  want=755
  if [[ -f $tmp/unpacked/$path ]]; then want=644; fi
  if [[ $mode != "$want" ]]; then issue "Packed $path mode $mode (expected $want)"; fi
done

# The RAM root is a zstd SquashFS with SELinux labels. Filesystem registration
# alone does not guarantee that the guest can read this image.
config=kconfig/generated/final-archvm.config
for symbol in VIRTIO_PCI VIRTIO_CONSOLE VIRTIO_NET VIRTIO_INPUT DRM_VIRTIO_GPU HW_RANDOM_VIRTIO \
              BLK_DEV_LOOP OVERLAY_FS SQUASHFS SQUASHFS_ZSTD SQUASHFS_XATTR; do
  grep -qx "CONFIG_$symbol=y" "$config" || issue "Guest kernel needs CONFIG_$symbol=y"
done
echo "$findings build discrepancies."
if [[ ${1:-} == --check && $findings != 0 ]]; then exit 1; fi
