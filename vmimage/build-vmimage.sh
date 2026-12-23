#!/bin/bash
# Build the archvm guest image (inside hardarch-builder, as root), docs/archvm/PLAN.md phase P2.
# Steps: pacstrap packages/archvm-*.txt into $OUT/rootfs-$FLAVOUR, copy overlay-archvm/rootfs over it, run vmimage/customize.sh in
# the chroot, build the initramfs (hook vmimage/initcpio/*/archvm_live: ISO -> RAM -> overlay root), take mkinitcpio out of the
# image again, label for SELinux, pack $OUT/archvm-$TAG.sfs (TAG: release, debug, or with -local / -testfill when not from a
# release repo). Output next to it: vmlinuz-$TAG, initrd-$TAG.img, packages-$TAG.txt. vmimage/build-iso.sh makes the ISO of them.
# Usage: build-vmimage.sh [--flavour release|debug] [--repo NAME] [--no-selinux]
#   --repo NAME  pacstrap only from our signed repository $HR/NAME (for the guest: archvm-archvm).
#                Build it with tools/repo-build.sh --target archvm --kernel archvm.
#                Without --repo: the local repo $HR/x86_64 plus the Arch repos of the builder (test builds only).
# Environment: HB source tree, HW work dir, HR repo root, HL log dir (defaults as in rootfs/build-rootfs.sh).
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}
FLAVOUR=release; REPO=; SEL=1; TC=0
while [ $# -gt 0 ]; do case $1 in
  --flavour) FLAVOUR=$2; shift ;;
  --repo) REPO=$2; shift ;;
  --no-selinux) SEL=0 ;;
  --test-console) TC=1 ;;   # RELEASE-TEST image, never shipped: release plus a root console on ttyS0 (see customize.sh)
  *) echo "unknown option $1" >&2; exit 2 ;; esac; shift; done
case $FLAVOUR in release|debug) ;; *) echo "--flavour must be release or debug" >&2; exit 2 ;; esac
[ $TC = 0 ] || [ "$FLAVOUR" = release ] || { echo "--test-console only with --flavour release (the debug image has its console anyway)" >&2; exit 2; }
XS=; [ $TC = 1 ] && XS=-testconsole   # work tree, log and file names of the release-test image never collide with the release image
OUT=$HW/archvm; ROOT=$OUT/rootfs-$FLAVOUR$XS; LISTS=$HB/packages
mkdir -p "$OUT" "$HL"

# --- pacman configuration (same two modes as rootfs/build-rootfs.sh) -------------------------------------------------
if [ -n "$REPO" ]; then
  RD=$HR/$REPO/x86_64; GNUPG=$OUT/$REPO-gnupg
  [ -f "$RD/hardarch.db.sig" ] || { echo "signed $RD/hardarch.db missing (tools/repo-build.sh)" >&2; exit 1; }
  # tools/repo-assemble.py writes MODE; a test-fill repo (unmodified snapshot binaries) never makes a release image
  RMODE=$(cat "$HR/$REPO/MODE" 2>/dev/null || echo missing)
  if [ "$FLAVOUR" = release ] && [ "$RMODE" != release ]; then
    echo "a release image needs a release repository: $HR/$REPO/MODE is '$RMODE' (testfill is for tests only)" >&2; exit 1
  fi
  FPR=$(gpg --show-keys --with-colons "$RD/../hardarch-repo.asc" | awk -F: '$1=="fpr"{print $10; exit}')
  rm -rf "${GNUPG:?}"; mkdir -p "$GNUPG"; chmod 700 "$GNUPG"
  pacman-key --gpgdir "$GNUPG" --init >/dev/null 2>&1
  pacman-key --gpgdir "$GNUPG" --add "$RD/../hardarch-repo.asc" >/dev/null 2>&1
  pacman-key --gpgdir "$GNUPG" --lsign-key "$FPR" >/dev/null 2>&1
  rm -rf "${OUT:?}/cache"; mkdir -p "$OUT/cache"
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|$GNUPG|; s|@CACHEDIR@|$OUT/cache|" "$HB/conf/pacman-pacstrap.conf.in" > "$OUT/pacman.conf"
else
  [ -f "$HR/x86_64/hardarch.db" ] || { echo "run make repo first" >&2; exit 1; }
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file://'"$HR"'/$arch\n' \
    /etc/pacman.conf > "$OUT/pacman.conf"
fi
# see rootfs/build-rootfs.sh: the relabel hook breaks pacstrap on a build host without SELinux; setfiles labels below
RELABEL_HOOK=usr/share/libalpm/hooks/zzz-relabel-selinux.hook
# output names: release/debug only from a release repo; anything else carries its origin in the name
TAG=$FLAVOUR
if [ -z "$REPO" ]; then TAG=$FLAVOUR-local; elif [ "$RMODE" != release ]; then TAG=$FLAVOUR-$RMODE; fi
TAG=$TAG$XS
SFS=$OUT/archvm-$TAG.sfs
sed -i "/^\[options\]/a NoExtract = $RELABEL_HOOK" "$OUT/pacman.conf"

# --- package set -----------------------------------------------------------------------------------------------------
pkgs() { grep -hvE '^\s*(#|$)' "$@" | awk '{print $1}' | sort -u; }
lists=("$LISTS/archvm-base.txt" "$LISTS/archvm-network.txt" "$LISTS/archvm-desktop.txt" "$LISTS/archvm-apps.txt")
[ "$SEL" = 1 ] && lists+=("$LISTS/archvm-selinux.txt")
[ "$FLAVOUR" = debug ] && lists+=("$LISTS/archvm-debug.txt")
for l in "${lists[@]}"; do   # a missing list must stop the build: the reader below runs in a process substitution
  [ -r "$l" ] || { echo "package list missing or unreadable: $l" >&2; exit 1; }
done
mapfile -t P < <(pkgs "${lists[@]}")
[ "${#P[@]}" -gt 0 ] || { echo "the package lists are empty" >&2; exit 1; }
# ARCHVM_SKIP_PKGS="a b": leave these packages out (a package that is listed but not yet in the signed repository, e.g. while
# its phase is still being built); the image then lacks it, which build-vmimage.sh prints
if [ -n "${ARCHVM_SKIP_PKGS:-}" ]; then
  mapfile -t P < <(printf '%s\n' "${P[@]}" | grep -vxF -f <(printf '%s\n' $ARCHVM_SKIP_PKGS))
  echo "WARNING: image built WITHOUT: $ARCHVM_SKIP_PKGS"
fi
if [ "$SEL" = 1 ]; then
  rep='^(pam|pambase|coreutils|findutils|iproute2|logrotate|openssh|psmisc|shadow|util-linux|systemd|dbus|dbus-broker)$'
  mapfile -t P < <(printf '%s\n' "${P[@]}" | grep -vE "$rep")
fi
if [ "$FLAVOUR" = release ] && printf '%s\n' "${P[@]}" | grep -qxE 'sudo(-selinux)?'; then
  echo "sudo must not be in a release image (PLAN.md O7)" >&2; exit 1
fi

# --- pacstrap, overlay, customize ------------------------------------------------------------------------------------
if mountpoint -q "$ROOT"; then umount -R "$ROOT"; fi
rm -rf "${ROOT:?}"; mkdir -p "$ROOT"
cleanup() { for m in $(grep " $ROOT" /proc/mounts | awk '{print $2}' | sort -r); do umount -l "$m" || true; done; }
trap cleanup EXIT
echo "pacstrap ${#P[@]} packages (flavour=$FLAVOUR selinux=$SEL repo=${REPO:-local})"
PSFLAG="-K -c"; [ -n "$REPO" ] && PSFLAG=-G
# shellcheck disable=SC2086
pacstrap -C "$OUT/pacman.conf" $PSFLAG "$ROOT" "${P[@]}" > "$HL/archvm-pacstrap-$FLAVOUR$XS.log" 2>&1 \
  || { tail -30 "$HL/archvm-pacstrap-$FLAVOUR$XS.log"; exit 1; }
# overlay: explicit modes from overlay-archvm/files.list (a checkout made with umask 027 would otherwise give / and /etc
# mode 0750 in the image); new parent directories get 0755
OV=$HB/overlay-archvm
mapfile -t OVL < <(grep -vE '^\s*(#|$)' "$OV/files.list")
mapfile -t OVF < <(cd "$OV/rootfs" && find . -type f -printf '%P\n' | sort)
unlisted=$(comm -23 <(printf '%s\n' "${OVF[@]}") <(printf '%s\n' "${OVL[@]}" | awk '{print $2}' | sort))
[ -z "$unlisted" ] || { echo "files in overlay-archvm/rootfs missing from files.list: $unlisted" >&2; exit 1; }
for e in "${OVL[@]}"; do
  read -r mode path <<< "$e"
  ( umask 022; install -D -m "$mode" "$OV/rootfs/$path" "$ROOT/$path" )
done
# archvm SELinux modules (selinux/modules/archvm_*.te, synced to $HB/selinux-archvm): compiled against the image's own policy
# headers. The image has no make or m4, so the builder's two binaries are borrowed for the build and removed again.
if [ "$SEL" = 1 ] && ls "$HB"/selinux-archvm/archvm_*.te >/dev/null 2>&1; then
  mkdir -p "$ROOT/root/archvm-sel" "$ROOT/root/bt"
  cp "$HB"/selinux-archvm/archvm_* "$ROOT/root/archvm-sel/"
  cp "$(command -v make)" "$(command -v m4)" "$ROOT/root/bt/"
  mkdir -p "$ROOT/root/bt/lib"   # make links libguile and friends, which the image does not have
  for l in $(ldd "$ROOT/root/bt/make" "$ROOT/root/bt/m4" | awk '/=> \//{print $3}' | sort -u); do
    [ -e "$ROOT$l" ] || cp -L "$l" "$ROOT/root/bt/lib/"; done
  arch-chroot "$ROOT" /bin/bash -c 'cd /root/archvm-sel && LD_LIBRARY_PATH=/root/bt/lib PATH=/root/bt:$PATH make -B -f /usr/share/selinux/hardarch/include/Makefile $(ls archvm_*.te | sed "s/\.te$/.pp/")' \
    > "$HL/archvm-selinux-modules-$FLAVOUR$XS.log" 2>&1 || { tail -30 "$HL/archvm-selinux-modules-$FLAVOUR$XS.log"; echo "archvm SELinux modules do not build" >&2; exit 1; }
  rm -rf "$ROOT/root/bt"
fi
cp "$HB/vmimage/customize.sh" "$ROOT/root/customize.sh"
arch-chroot "$ROOT" /bin/bash /root/customize.sh "$FLAVOUR" "$SEL" "$TC" > "$HL/archvm-customize-$FLAVOUR$XS.log" 2>&1 \
  || { tail -40 "$HL/archvm-customize-$FLAVOUR$XS.log"; exit 1; }
rm -f "$ROOT/root/customize.sh"; rm -rf "$ROOT/root/archvm-sel"
# P7 applications: the prebuilt qTox image store (containers/archvm-qtox/build.sh -> $OUT/tox-store, read-only additional store of
# podman) and vmimage/customize-apps.sh. ARCHVM_SKIP_TOX=1 builds an image without qTox (debug builds that do not test it).
if [ -f "$HB/vmimage/customize-apps.sh" ]; then
  if [ -d "$OUT/tox-store/overlay-images" ]; then
    mkdir -p "$ROOT/usr/lib/containers/storage"
    cp -a "$OUT/tox-store/." "$ROOT/usr/lib/containers/storage/"
    rm -rf "$ROOT/usr/lib/containers/storage/libpod" "$ROOT/usr/lib/containers/storage/overlay-containers"
  elif [ "${ARCHVM_SKIP_TOX:-0}" = 1 ]; then
    echo "WARNING: image built WITHOUT the qTox image store (ARCHVM_SKIP_TOX=1)"
  else
    echo "qTox image store $OUT/tox-store missing: run containers/archvm-qtox/build.sh (or ARCHVM_SKIP_TOX=1)" >&2; exit 1
  fi
  cp "$HB/vmimage/customize-apps.sh" "$ROOT/root/customize-apps.sh"
  arch-chroot "$ROOT" /bin/bash /root/customize-apps.sh "$FLAVOUR" "$SEL" > "$HL/archvm-customize-apps-$FLAVOUR$XS.log" 2>&1 \
    || { tail -40 "$HL/archvm-customize-apps-$FLAVOUR$XS.log"; exit 1; }
  rm -f "$ROOT/root/customize-apps.sh"
fi
# build-time assertions of the no-root model (P3); the build stops if the image breaks them
bash "$HB/vmimage/assert-image.sh" "$ROOT" "$FLAVOUR" "$SEL" "$TC" || { echo "image assertions failed" >&2; exit 1; }

# --- kernel ----------------------------------------------------------------------------------------------------------
# the kernel of the package linux-hardened-custom (each Arch kernel writes its pkgbase next to its modules); exactly one, and it
# must be the archvm guest build (release suffix -archvm, tools/archvm-kernel.sh)
KPKG=linux-hardened-custom
mapfile -t K < <(for d in "$ROOT"/usr/lib/modules/*/; do
  [ "$(cat "$d/pkgbase" 2>/dev/null)" = "$KPKG" ] && [ -f "$d/vmlinuz" ] && basename "$d"; done)
[ "${#K[@]}" = 1 ] || { echo "expected one $KPKG kernel in the image, found ${#K[@]}: ${K[*]}" >&2; exit 1; }
case ${K[0]} in *-archvm) ;; *) echo "kernel ${K[0]} is not an archvm guest kernel (release suffix -archvm)" >&2; exit 1 ;; esac
echo "kernel ${K[0]}"

# --- initramfs (P2) --------------------------------------------------------------------------------------------------
# built in the finished image with its own kernel version, then mkinitcpio and its hooks leave the image (build-time tool; the
# initramfs is the only copy of the hook, on the ISO). The package manager's own run of mkinitcpio (kernel install hook) left
# /boot files that nothing uses.
install -Dm644 "$HB/vmimage/initcpio/install/archvm_live" "$ROOT/usr/lib/initcpio/install/archvm_live"
install -Dm644 "$HB/vmimage/initcpio/hooks/archvm_live" "$ROOT/usr/lib/initcpio/hooks/archvm_live"
install -Dm644 "$HB/vmimage/mkinitcpio-archvm.conf" "$ROOT/root/mkinitcpio-archvm.conf"
arch-chroot "$ROOT" mkinitcpio -c /root/mkinitcpio-archvm.conf -k "${K[0]}" -g /root/initrd.img > "$HL/archvm-mkinitcpio-$FLAVOUR$XS.log" 2>&1 \
  || echo "mkinitcpio returned non-zero (see $HL/archvm-mkinitcpio-$FLAVOUR$XS.log); checking the image"
[ -s "$ROOT/root/initrd.img" ] || { tail -30 "$HL/archvm-mkinitcpio-$FLAVOUR$XS.log"; echo "no initramfs" >&2; exit 1; }
arch-chroot "$ROOT" lsinitcpio -l /root/initrd.img > "$OUT/initrd-$TAG.files"
for need in archvm_live losetup setfattr blockdev sha512sum eject; do
  grep -q "$need" "$OUT/initrd-$TAG.files" || { echo "initramfs lacks $need" >&2; exit 1; }
done
mv "$ROOT/root/initrd.img" "$OUT/initrd-$TAG.img"
cp "$ROOT/usr/lib/modules/${K[0]}/vmlinuz" "$OUT/vmlinuz-$TAG"
rm -f "$ROOT/root/mkinitcpio-archvm.conf" "$ROOT/usr/lib/initcpio/install/archvm_live" "$ROOT/usr/lib/initcpio/hooks/archvm_live"
rm -rf "${ROOT:?}"/boot/*
arch-chroot "$ROOT" pacman -Rdd --noconfirm mkinitcpio > "$HL/archvm-rm-mkinitcpio-$FLAVOUR$XS.log" 2>&1 \
  || { tail -10 "$HL/archvm-rm-mkinitcpio-$FLAVOUR$XS.log"; echo "cannot remove mkinitcpio" >&2; exit 1; }
rm -rf "${ROOT:?}"/etc/mkinitcpio* "${ROOT:?}"/usr/lib/initcpio

# finalise generated files BEFORE the label pass, so that setfiles sees the files the image will carry
rm -rf "${ROOT:?}"/var/cache/pacman/pkg/* "${ROOT:?}"/var/log/pacman.log "${ROOT:?}"/var/lib/systemd/random-seed
rm -f "$ROOT/etc/machine-id"; : > "$ROOT/etc/machine-id"
if [ "$SEL" = 1 ]; then
  arch-chroot "$ROOT" setfiles -F /etc/selinux/hardarch/contexts/files/file_contexts / > "$HL/archvm-setfiles-$FLAVOUR$XS.log" 2>&1 \
    || { tail -5 "$HL/archvm-setfiles-$FLAVOUR$XS.log"; echo "labelling the image failed" >&2; exit 1; }
fi
cleanup; trap - EXIT
# resolv.conf: arch-chroot bind-mounts the builder's file over it, so the pass above labelled that one. Write and label the
# image's file from outside (as rootfs/build-rootfs.sh does). DNS goes to 127.0.0.1, where nftables sends it to Tor's DNSPort
# (overlay-archvm torrc/archvm.nft); no-aaaa: Tor automaps AAAA queries to fe80::/10 addresses that the IPv6-less guest cannot reach, so programs must ask for A only; NetworkManager must leave the file alone (dns=none, P4).
rm -f "$ROOT/etc/resolv.conf"; printf 'nameserver 127.0.0.1\noptions no-aaaa\n' > "$ROOT/etc/resolv.conf"; chmod 0644 "$ROOT/etc/resolv.conf"
[ "$SEL" = 1 ] && setfattr -n security.selinux -v system_u:object_r:net_conf_t:s0 "$ROOT/etc/resolv.conf"

# --- squashfs --------------------------------------------------------------------------------------------------------
rm -f "$SFS"
mksquashfs "$ROOT" "$SFS" -comp zstd -Xcompression-level 15 -b 1M -processors 12 -noappend -quiet -xattrs
pacman -r "$ROOT" -Q > "$OUT/packages-$TAG.txt"
du -sh "$SFS"; wc -l < "$OUT/packages-$TAG.txt"
( cd "$OUT" && sha512sum "archvm-$TAG.sfs" > "archvm-$TAG.sha512" )
echo "kernel: $OUT/vmlinuz-$TAG  initrd: $OUT/initrd-$TAG.img  image: $SFS"
