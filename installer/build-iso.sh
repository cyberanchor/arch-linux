#!/bin/bash
# Build the hardarch ISO (inside hardarch-builder, root): ONE image, two boot modes.
#   Live    the full system (rootfs.sfs = airootfs.sfs on the medium) + the live layer (live.sfs) as an overlay with a tmpfs upper layer
#   Install the same system, booted to hardarch-install.target (console, SELinux off) that runs the TUI installer, which copies
#           the system from the mounted airootfs.sfs (no second copy of the image on the medium)
# Steps: build-live-layer.sh (live.sfs + initramfs), mkarchiso on a stub profile (only to get syslinux/GRUB/El Torito/ESP
# set up the archiso way), then xorriso replaces the stub payload by airootfs.sfs + live.sfs and keeps the boot setup ("replay").
# Usage: build-iso.sh [--repo NAME]   NAME = hardarch | hardarch-testfill (needs build-rootfs.sh --repo NAME first)
# Environment: HB HW HR HL as in rootfs/build-rootfs.sh, HO output dir (default /build/iso),
#   ISO_SUFFIX  appended to the ISO name (e.g. -live-test),
#   ISO_TEST=1  test build: serial console on every entry + an extra "TEST unattended install" entry (answers disk label ANSWERS)
set -euo pipefail
HB=${HB:-/build}; HW=${HW:-/build/work}; HR=${HR:-/build/repo}; HL=${HL:-/build/logs}; HO=${HO:-/build/iso}
REPO=; [ "${1:-}" = --repo ] && REPO=$2
SFS=$HW/rootfs${REPO:+-$REPO}.sfs; ROOT=$HW/rootfs${REPO:+-$REPO}; ISO_NAME=${REPO:-hardarch}${ISO_SUFFIX:-}
LIVEW=$HW/live${REPO:+-$REPO}/out; P=$HW/iso-profile${REPO:+-$REPO}-live; W=$HW/iso-work${REPO:+-$REPO}-live; STUB=$HW/iso-stub${REPO:+-$REPO}
[ -f $SFS ] || { echo "make rootfs first ($SFS)" >&2; exit 1; }
LIVE_DEBUG_DONTAUDIT=${LIVE_DEBUG_DONTAUDIT:-0} ISO_TEST=${ISO_TEST:-0} HB=$HB HW=$HW HR=$HR HL=$HL bash $HB/installer/build-live-layer.sh ${REPO:+--repo $REPO}
for f in live.sfs initramfs-linux-hardened-custom.img vmlinuz-linux-hardened-custom; do [ -s $LIVEW/$f ] || { echo "missing $LIVEW/$f" >&2; exit 1; }; done
pacman -S --noconfirm --needed archiso >/dev/null 2>&1
rm -rf "${P:?}" "${W:?}" "${STUB:?}"; cp -r /usr/share/archiso/configs/releng "$P"; mkdir -p $STUB

cat > "$P/profiledef.sh" <<'EOP'
#!/usr/bin/env bash
iso_name="@ISO_NAME@"
iso_label="HARDARCH_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="hardarch"
iso_application="hardarch live and installer"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '1' '-b' '256K')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--long' '-19')
file_permissions=()
EOP
sed -i "s/@ISO_NAME@/$ISO_NAME/" "$P/profiledef.sh"
# stub airootfs: only the boot loaders' files (syslinux, grub) come from packages; kernel and initramfs are the real ones
printf 'syslinux\ngrub\n' > "$P/packages.x86_64"
if [ -n "$REPO" ]; then
  RD=$HR/$REPO/x86_64; GNUPG=$HW/$REPO-gnupg
  [ -d $GNUPG ] || { echo "run build-rootfs.sh --repo $REPO first (keyring)" >&2; exit 1; }
  rm -rf "${HW:?}/$REPO-cache-iso"; mkdir -p $HW/$REPO-cache-iso
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|$GNUPG|; s|@CACHEDIR@|$HW/$REPO-cache-iso|" $HB/conf/pacman-pacstrap.conf.in > "$P/pacman.conf"
else
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file://'$HR'/$arch\n' /etc/pacman.conf > "$P/pacman.conf"
fi
rm -rf "$P/airootfs" "$P/bootstrap_packages"*; mkdir -p "$P/airootfs/boot" "$P/airootfs/etc"
install -m644 $LIVEW/vmlinuz-linux-hardened-custom $LIVEW/initramfs-linux-hardened-custom.img "$P/airootfs/boot/"
mkdir -p "$P/airootfs/usr/lib/modules/stub"; : > "$P/airootfs/usr/lib/modules/stub/modules.alias"; echo hardarch > "$P/airootfs/etc/hostname"; cp "$P/pacman.conf" "$P/airootfs/etc/pacman.conf"

# ---- boot menus ---------------------------------------------------------------------------------------------------------
# Kernel command line = the hardened line of the installed system (usr/lib/hardarch/cmdline) + the live parameters.
BASE=$(cat $ROOT/usr/lib/hardarch/cmdline)
MED='archisobasedir=%INSTALL_DIR% archisosearchuuid=%ARCHISO_UUID%'
TESTX=; [ "${ISO_TEST:-0}" = 1 ] && TESTX='console=ttyS0,115200 console=tty0 vga=0x318'
# id|title|extra parameters
ENTRIES=(
  "live|hardarch Live|hardarch.mode=live copytoram=n"
  "liveram|hardarch Live, copy to RAM (the stick can be removed)|hardarch.mode=live copytoram=y"
  "liveshstk|hardarch Live, without shadow stack (clearcpuid=user_shstk)|hardarch.mode=live copytoram=n clearcpuid=user_shstk"
  "install|hardarch Install (installer, SELinux off)|hardarch.mode=install systemd.unit=hardarch-install.target selinux=0 copytoram=n"
  "installram|hardarch Install, copy to RAM (the stick can be the boot stick)|hardarch.mode=install systemd.unit=hardarch-install.target selinux=0 copytoram=y"
)
[ "${ISO_TEST:-0}" = 1 ] && ENTRIES+=("testinstall|TEST unattended install (answers disk ANSWERS)|hardarch.mode=install systemd.unit=hardarch-install.target selinux=0 copytoram=n hardarch.answers=ANSWERS")
python3 - "$P" "$BASE" "$MED" "$TESTX" "${ENTRIES[@]}" <<'PY'
import sys, re
P, base, med, testx = sys.argv[1:5]; entries = [e.split("|", 2) for e in sys.argv[5:]]
def params(extra, bios=False):
    # test build: the last console= is /dev/console: the screen for live, the serial line for install
    # (the installer reports on /dev/console in the unattended mode)
    tx = testx
    if tx and "hardarch.mode=install" in extra: tx = "console=tty0 console=ttyS0,115200"
    # vga=0x318 (VESA 1024x768, 24 bit) on the BIOS Live entries: syslinux starts the kernel in VGA text mode, so without it
    # there is no framebuffer for simpledrm, and the kernel has no KMS driver for QEMU/VM graphics: X did not start and the
    # Live session stopped at the console (KI-LIVE-006). GRUB (UEFI) hands over the GOP framebuffer (gfxpayload=keep).
    vga = "vga=0x318" if bios and "hardarch.mode=live" in extra and "vga=" not in tx else ""
    return " ".join(x for x in (base, med, extra, vga, tx) if x)
g = open(P + "/grub/grub.cfg").read()
head = g[:g.index("# Menu entries")]
head = re.sub(r"default=\S+", "default=live", head); head = re.sub(r"timeout=\d+", "timeout=10", head)
out = head + "# Menu entries\n\n"
for i, (eid, title, extra) in enumerate(entries):
    out += ("menuentry \"%s (%%ARCH%%, ${archiso_platform})\" --class arch --class gnu-linux --class gnu --class os --id '%s' {\n"
            "    set gfxpayload=keep\n    linux /%%INSTALL_DIR%%/boot/%%ARCH%%/vmlinuz-linux-hardened-custom %s\n"
            "    initrd /%%INSTALL_DIR%%/boot/%%ARCH%%/initramfs-linux-hardened-custom.img\n}\n\n") % (title, eid, params(extra))
out += """if [ "${grub_platform}" == 'efi' ]; then
    menuentry 'UEFI Firmware Settings' --id 'uefi-firmware' {
        fwsetup
    }
fi

menuentry 'System shutdown' --class shutdown --class poweroff {
    echo 'System shutting down...'
    halt
}

menuentry 'System restart' --class reboot --class restart {
    echo 'System rebooting...'
    reboot
}
"""
open(P + "/grub/grub.cfg", "w").write(out)
s = ""
for i, (eid, title, extra) in enumerate(entries):
    s += ("LABEL %s\nMENU LABEL %s (%%ARCH%%, BIOS)\nLINUX /%%INSTALL_DIR%%/boot/%%ARCH%%/vmlinuz-linux-hardened-custom\n"
          "INITRD /%%INSTALL_DIR%%/boot/%%ARCH%%/initramfs-linux-hardened-custom.img\nAPPEND %s\n\n") % (eid, title, params(extra, True))
open(P + "/syslinux/archiso_sys-linux.cfg", "w").write(s)
import glob
for f in [P + "/syslinux/archiso_sys.cfg"]:
    t = open(f).read()
    t2 = re.sub(r"(?m)^DEFAULT .*$", "DEFAULT live", t); t2 = re.sub(r"(?m)^TIMEOUT .*$", "TIMEOUT 100", t2)
    if t2 != t: open(f, "w").write(t2)
h = open(P + "/syslinux/archiso_head.cfg").read().replace("MENU TITLE Arch Linux", "MENU TITLE hardarch")
open(P + "/syslinux/archiso_head.cfg", "w").write(h)
PY
# the stock archiso_tail.cfg offers "boot from next disk", the accessibility entry is gone with archiso_sys-linux.cfg
grep -q 'LABEL live' "$P/syslinux/archiso_sys-linux.cfg" && grep -q "id 'live'" "$P/grub/grub.cfg" || { echo "boot menus not generated" >&2; exit 1; }

# ---- stub ISO (boot loaders) + payload ------------------------------------------------------------------------------------
mkdir -p "$HO"
mkarchiso -v -r -w "$W" -o "$STUB" "$P" > $HL/mkarchiso-live${REPO:+-$REPO}.log 2>&1 || { tail -30 $HL/mkarchiso-live${REPO:+-$REPO}.log; exit 1; }
STUBISO=$(ls $STUB/*.iso)
ISOOUT=$HO/$(basename "$STUBISO")
SD=$HW/iso-sums${REPO:+-$REPO}; rm -rf "${SD:?}"; mkdir -p $SD
( cd $HW && cp -l $SFS $SD/airootfs.sfs 2>/dev/null || cp $SFS $SD/airootfs.sfs; cp -l $LIVEW/live.sfs $SD/live.sfs 2>/dev/null || cp $LIVEW/live.sfs $SD/live.sfs
  cd $SD && sha512sum airootfs.sfs > airootfs.sha512 && sha512sum live.sfs > live.sha512 )
rm -f "$ISOOUT"
xorriso -indev "$STUBISO" -outdev "$ISOOUT" -boot_image any replay \
  -rm_r /arch/x86_64 -- \
  -map $SD/airootfs.sfs /arch/x86_64/airootfs.sfs -map $SD/live.sfs /arch/x86_64/live.sfs \
  -map $SD/airootfs.sha512 /arch/x86_64/airootfs.sha512 -map $SD/live.sha512 /arch/x86_64/live.sha512 \
  -commit > $HL/xorriso-live${REPO:+-$REPO}.log 2>&1 || { tail -20 $HL/xorriso-live${REPO:+-$REPO}.log; exit 1; }
rm -rf "${SD:?}" "${STUB:?}"
ls -la "$ISOOUT"
xorriso -indev "$ISOOUT" -report_el_torito plain 2>&1 | grep -E "El Torito|boot img" | head
cd "$HO" && sha256sum $(basename "$ISOOUT") | tee ${ISO_NAME}.sha256
