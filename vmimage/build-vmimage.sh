#!/bin/bash
# Build the archvm guest image (inside hardarch-builder, as root). SKELETON (phase P0 of docs/archvm/PLAN.md): the
# package, overlay, customize, label and squashfs steps are written; the initrd that carries the squashfs into RAM is
# phase P2 and not written yet. Nothing here has been run yet.
#
# Steps: pacstrap packages/archvm-*.txt into $OUT/rootfs, copy overlay-archvm/rootfs over it, run vmimage/customize.sh in
# the chroot, label for SELinux, pack $OUT/archvm-$TAG.sfs (TAG: release, debug, or with -local / -testfill when not from a release repo), copy the kernel next to it.
# Usage: build-vmimage.sh [--flavour release|debug] [--repo NAME] [--no-selinux]
#   --repo NAME  pacstrap only from our signed repository $HR/NAME (for archvm: hardarch-hybrid, PLAN.md A10).
#                That repo does not yet carry the archvm-only packages (docs/archvm/KNOWN-ISSUES.md KI-AV-006).
#                Without --repo: the local repo $HR/x86_64 plus the Arch repos of the builder (test builds only).
# Environment: HB source tree, HW work dir, HR repo root, HL log dir (defaults as in rootfs/build-rootfs.sh).
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}
FLAVOUR=release; REPO=; SEL=1
while [ $# -gt 0 ]; do case $1 in
  --flavour) FLAVOUR=$2; shift ;;
  --repo) REPO=$2; shift ;;
  --no-selinux) SEL=0 ;;
  *) echo "unknown option $1" >&2; exit 2 ;; esac; shift; done
case $FLAVOUR in release|debug) ;; *) echo "--flavour must be release or debug" >&2; exit 2 ;; esac
OUT=$HW/archvm; ROOT=$OUT/rootfs-$FLAVOUR; LISTS=$HB/packages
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
pacstrap -C "$OUT/pacman.conf" $PSFLAG "$ROOT" "${P[@]}" > "$HL/archvm-pacstrap-$FLAVOUR.log" 2>&1 \
  || { tail -30 "$HL/archvm-pacstrap-$FLAVOUR.log"; exit 1; }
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
cp "$HB/vmimage/customize.sh" "$ROOT/root/customize.sh"
arch-chroot "$ROOT" /bin/bash /root/customize.sh "$FLAVOUR" "$SEL" > "$HL/archvm-customize-$FLAVOUR.log" 2>&1 \
  || { tail -40 "$HL/archvm-customize-$FLAVOUR.log"; exit 1; }
rm -f "$ROOT/root/customize.sh"
# finalise generated files BEFORE the label pass, so that setfiles sees the files the image will carry
rm -rf "${ROOT:?}"/var/cache/pacman/pkg/* "${ROOT:?}"/var/log/pacman.log "${ROOT:?}"/var/lib/systemd/random-seed
rm -f "$ROOT/etc/machine-id"; : > "$ROOT/etc/machine-id"
if [ "$SEL" = 1 ]; then
  arch-chroot "$ROOT" setfiles -F /etc/selinux/hardarch/contexts/files/file_contexts / > "$HL/archvm-setfiles-$FLAVOUR.log" 2>&1 \
    || { tail -5 "$HL/archvm-setfiles-$FLAVOUR.log"; echo "labelling the image failed" >&2; exit 1; }
fi
cleanup; trap - EXIT
# resolv.conf: arch-chroot bind-mounts the builder's file over it, so the pass above labelled that one. Write and label the
# image's file from outside (as rootfs/build-rootfs.sh does). DNS goes to 127.0.0.1, where nftables sends it to Tor's DNSPort
# (overlay-archvm torrc/archvm.nft); NetworkManager must leave the file alone (dns=none, P4).
rm -f "$ROOT/etc/resolv.conf"; printf 'nameserver 127.0.0.1\n' > "$ROOT/etc/resolv.conf"; chmod 0644 "$ROOT/etc/resolv.conf"
[ "$SEL" = 1 ] && setfattr -n security.selinux -v system_u:object_r:net_conf_t:s0 "$ROOT/etc/resolv.conf"

# --- kernel and squashfs ---------------------------------------------------------------------------------------------
# the kernel of the package linux-hardened-custom (each Arch kernel writes its pkgbase next to its modules); exactly one
KPKG=linux-hardened-custom
mapfile -t K < <(for d in "$ROOT"/usr/lib/modules/*/; do
  [ "$(cat "$d/pkgbase" 2>/dev/null)" = "$KPKG" ] && [ -f "$d/vmlinuz" ] && basename "$d"; done)
[ "${#K[@]}" = 1 ] || { echo "expected one $KPKG kernel in the image, found ${#K[@]}: ${K[*]}" >&2; exit 1; }
cp "$ROOT/usr/lib/modules/${K[0]}/vmlinuz" "$OUT/vmlinuz-$TAG"
echo "kernel ${K[0]}"
rm -f "$SFS"
mksquashfs "$ROOT" "$SFS" -comp zstd -Xcompression-level 15 -b 1M -processors 12 -noappend -quiet -xattrs
pacman -r "$ROOT" -Q > "$OUT/packages-$TAG.txt"
du -sh "$SFS"; wc -l < "$OUT/packages-$TAG.txt"

# --- initrd (P2) -----------------------------------------------------------------------------------------------------
echo "P2 not written yet: the initrd that unpacks $SFS into RAM (overlay with a tmpfs upper layer) and switches root." >&2
echo "kernel: $OUT/vmlinuz-$TAG  image: $SFS"
