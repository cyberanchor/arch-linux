#!/bin/bash
# Build the archvm ISO (inside hardarch-builder, root), docs/archvm/PLAN.md phase P2. The medium of the guest: QEMU -cdrom.
# One image per flavour (release or debug); inputs are the files of vmimage/build-vmimage.sh in $HW/archvm:
#   archvm-$TAG.sfs (the system), vmlinuz-$TAG, initrd-$TAG.img. BIOS (syslinux) and UEFI (GRUB) boot.
# Same method as installer/build-iso.sh: mkarchiso on a stub profile (only to get syslinux, GRUB, El Torito and the ESP set up
# the archiso way, with packages from OUR signed repository), then xorriso replaces the stub payload by archvm.sfs and keeps
# the boot setup ("replay"). The boot menu is written here, not by archiso: one entry (plus one that checks the RAM copy).
# Usage: build-iso.sh [--flavour release|debug] [--repo NAME]   (same --repo as build-vmimage.sh)
# Output: $HO/archvm-$ARCHVM_VERSION[-debug][-testfill|-local]-<date>-x86_64.iso and its .sha256 (HO default /build/archvm/iso)
# Environment: HB HW HR HL as in build-vmimage.sh, HO output dir, SOURCE_DATE_EPOCH for the date,
#   ARCHVM_VERSION     release name in the ISO file name, default rc2 (the current release candidate; set it for every new candidate)
#   ARCHVM_ISO_APPEND  extra kernel parameters for a TEST ISO (name gets -test; test/archvm-iso-boot.sh adds the serial console
#                      to a release image this way instead of typing into the boot menu).
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}; HO=${HO:-/build/archvm/iso}
ARCHVM_VERSION=${ARCHVM_VERSION:-rc2}
case $ARCHVM_VERSION in *[!A-Za-z0-9._]*|'') echo "ARCHVM_VERSION: letters, digits, . and _ only" >&2; exit 2 ;; esac
FLAVOUR=release; REPO=; TC=0
while [ $# -gt 0 ]; do case $1 in
  --flavour) FLAVOUR=$2; shift ;;
  --repo) REPO=$2; shift ;;
  --test-console) TC=1 ;;   # ISO of the release-test image of build-vmimage.sh --test-console (never shipped)
  *) echo "unknown option $1" >&2; exit 2 ;; esac; shift; done
case $FLAVOUR in release|debug) ;; *) echo "--flavour must be release or debug" >&2; exit 2 ;; esac
[ $TC = 0 ] || [ "$FLAVOUR" = release ] || { echo "--test-console only with --flavour release" >&2; exit 2; }
XS=; [ $TC = 1 ] && XS=-testconsole
OUT=$HW/archvm
TAG=$FLAVOUR; RMODE=
if [ -z "$REPO" ]; then TAG=$FLAVOUR-local; else
  RMODE=$(cat "$HR/$REPO/MODE" 2>/dev/null || echo missing)
  [ "$RMODE" = release ] || TAG=$FLAVOUR-$RMODE
  if [ "$FLAVOUR" = release ] && [ "$RMODE" != release ]; then
    echo "a release ISO needs a release repository: $HR/$REPO/MODE is '$RMODE'" >&2; exit 1; fi
fi
TAG=$TAG$XS
for f in archvm-$TAG.sfs vmlinuz-$TAG initrd-$TAG.img; do [ -s "$OUT/$f" ] || { echo "missing $OUT/$f (build-vmimage.sh --flavour $FLAVOUR ${REPO:+--repo $REPO})" >&2; exit 1; }; done
# image name: release = archvm-$ARCHVM_VERSION-<date>, others carry their kind (a debug or test image must not look like a release)
DATE=$(date -u -d "@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m%d)
NAME=archvm-$ARCHVM_VERSION
[ "$FLAVOUR" = debug ] && NAME=$NAME-debug
[ $TC = 1 ] && NAME=$NAME-RELEASETEST-NEVERSHIP
case $TAG in *-local) NAME=$NAME-local ;; *-testfill) NAME=$NAME-testfill ;; esac
[ -n "${ARCHVM_ISO_APPEND:-}" ] && NAME=$NAME-test
ISO_NAME=$NAME-$DATE-x86_64
P=$HW/archvm/iso-profile-$TAG; W=$HW/archvm/iso-work-$TAG; STUB=$HW/archvm/iso-stub-$TAG; SD=$HW/archvm/iso-sums-$TAG
pacman -S --noconfirm --needed archiso >/dev/null 2>&1 || true
command -v mkarchiso >/dev/null || { echo "mkarchiso missing in the builder" >&2; exit 1; }
rm -rf "${P:?}" "${W:?}" "${STUB:?}" "${SD:?}"; cp -r /usr/share/archiso/configs/releng "$P"; mkdir -p "$STUB" "$SD" "$HO"

cat > "$P/profiledef.sh" <<EOP
#!/usr/bin/env bash
iso_name="$NAME"
iso_label="ARCHVM_$(date -u -d "@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m%d)"
iso_publisher="archvm"
iso_application="archvm live image ($FLAVOUR${XS:+, TEST CONSOLE, never ship})"
iso_version="$DATE"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '1' '-b' '256K')
file_permissions=()
EOP
# stub airootfs: only the boot loaders' files come from packages (list: packages/archvm-iso.txt); kernel and initramfs are ours
grep -hvE '^\s*(#|$)' "$HB/packages/archvm-iso.txt" | awk '{print $1}' > "$P/packages.x86_64"
if [ -n "$REPO" ]; then
  RD=$HR/$REPO/x86_64; GNUPG=$HW/archvm/$REPO-gnupg
  [ -d "$GNUPG" ] || { echo "run build-vmimage.sh --repo $REPO first (keyring $GNUPG)" >&2; exit 1; }
  rm -rf "${HW:?}/archvm/$REPO-cache-iso"; mkdir -p "$HW/archvm/$REPO-cache-iso"
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|$GNUPG|; s|@CACHEDIR@|$HW/archvm/$REPO-cache-iso|" "$HB/conf/pacman-pacstrap.conf.in" > "$P/pacman.conf"
else
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file://'"$HR"'/$arch\n' /etc/pacman.conf > "$P/pacman.conf"
fi
rm -rf "$P/airootfs" "$P/bootstrap_packages"*; mkdir -p "$P/airootfs/boot" "$P/airootfs/etc"
install -m644 "$OUT/vmlinuz-$TAG" "$P/airootfs/boot/vmlinuz-linux-hardened-custom"
install -m644 "$OUT/initrd-$TAG.img" "$P/airootfs/boot/initramfs-linux-hardened-custom.img"
mkdir -p "$P/airootfs/usr/lib/modules/stub"; : > "$P/airootfs/usr/lib/modules/stub/modules.alias"; echo archvm > "$P/airootfs/etc/hostname"
cp "$P/pacman.conf" "$P/airootfs/etc/pacman.conf"

# ---- boot menus: kernel command line = vmimage/cmdline (+ console and debug switches of the debug flavour) --------------------
BASE=$(cat "$HB/vmimage/cmdline")
X=; [ "$FLAVOUR" = debug ] && X='archvm.debug console=ttyS0,115200 console=tty0'
[ $TC = 1 ] && X='console=ttyS0,115200 console=tty0'
X="$X ${ARCHVM_ISO_APPEND:-}"
python3 - "$P" "$BASE" "$X" "$FLAVOUR" <<'PY'
import sys, re
P, base, x, flavour = sys.argv[1:5]
entries = [("archvm", "archvm (%s)" % flavour, ""),
           ("archvm-check", "archvm (%s), verify the RAM copy first" % flavour, "archvm.checksum=1")]
def params(extra):
    return " ".join(p for p in (base, extra, x) if p)
g = open(P + "/grub/grub.cfg").read()
head = g[:g.index("# Menu entries")]
head = re.sub(r"default=\S+", "default=archvm", head); head = re.sub(r"timeout=\d+", "timeout=5", head)
out = head + "# Menu entries\n\n"
for eid, title, extra in entries:
    out += ("menuentry \"%s\" --class arch --class gnu-linux --class gnu --class os --id '%s' {\n"
            "    set gfxpayload=keep\n    linux /%%INSTALL_DIR%%/boot/%%ARCH%%/vmlinuz-linux-hardened-custom %s\n"
            "    initrd /%%INSTALL_DIR%%/boot/%%ARCH%%/initramfs-linux-hardened-custom.img\n}\n\n") % (title, eid, params(extra))
out += """if [ "${grub_platform}" == 'efi' ]; then
    menuentry 'UEFI Firmware Settings' --id 'uefi-firmware' {
        fwsetup
    }
fi

menuentry 'System shutdown' --class shutdown --class poweroff {
    halt
}

menuentry 'System restart' --class reboot --class restart {
    reboot
}
"""
open(P + "/grub/grub.cfg", "w").write(out)
s = ""
for eid, title, extra in entries:
    s += ("LABEL %s\nMENU LABEL %s\nLINUX /%%INSTALL_DIR%%/boot/%%ARCH%%/vmlinuz-linux-hardened-custom\n"
          "INITRD /%%INSTALL_DIR%%/boot/%%ARCH%%/initramfs-linux-hardened-custom.img\nAPPEND %s\n\n") % (eid, title, params(extra))
open(P + "/syslinux/archiso_sys-linux.cfg", "w").write(s)
f = P + "/syslinux/archiso_sys.cfg"
t = open(f).read()
t = re.sub(r"(?m)^DEFAULT .*$", "DEFAULT archvm", t); t = re.sub(r"(?m)^TIMEOUT .*$", "TIMEOUT 50", t)
open(f, "w").write(t)
h = open(P + "/syslinux/archiso_head.cfg").read().replace("MENU TITLE Arch Linux", "MENU TITLE archvm (%s)" % flavour)
open(P + "/syslinux/archiso_head.cfg", "w").write(h)
PY
grep -q 'LABEL archvm' "$P/syslinux/archiso_sys-linux.cfg" && grep -q "id 'archvm'" "$P/grub/grub.cfg" || { echo "boot menus not generated" >&2; exit 1; }

# ---- stub ISO (boot loaders), then the payload -----------------------------------------------------------------------------
mkarchiso -v -r -w "$W" -o "$STUB" "$P" > "$HL/archvm-mkarchiso-$TAG.log" 2>&1 || { tail -30 "$HL/archvm-mkarchiso-$TAG.log"; exit 1; }
STUBISO=$(ls "$STUB"/*.iso)
ISOOUT=$HO/$ISO_NAME.iso
cp -l "$OUT/archvm-$TAG.sfs" "$SD/archvm.sfs" 2>/dev/null || cp "$OUT/archvm-$TAG.sfs" "$SD/archvm.sfs"
( cd "$SD" && sha512sum archvm.sfs > archvm.sha512 )
rm -f "$ISOOUT"
xorriso -indev "$STUBISO" -outdev "$ISOOUT" -boot_image any replay \
  -rm_r /arch/x86_64 -- \
  -map "$SD/archvm.sfs" /arch/x86_64/archvm.sfs -map "$SD/archvm.sha512" /arch/x86_64/archvm.sha512 \
  -commit > "$HL/archvm-xorriso-$TAG.log" 2>&1 || { tail -20 "$HL/archvm-xorriso-$TAG.log"; exit 1; }
rm -rf "${SD:?}" "${STUB:?}" "${W:?}"
ls -la "$ISOOUT"
xorriso -indev "$ISOOUT" -report_el_torito plain 2>&1 | grep -E "El Torito|boot img" | head
( cd "$HO" && sha256sum "$ISO_NAME.iso" | tee "$ISO_NAME.iso.sha256" )
