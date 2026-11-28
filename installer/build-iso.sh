#!/bin/bash
# Build the hardarch installer ISO (inside hardarch-builder, root).
# Live system: archiso releng profile cut down to the install tools, booted with
# our kernel; it carries the prebuilt system image (work/rootfs.sfs) and starts
# hardarch-install on tty1. No network in the live system.
# Usage: build-iso.sh [--repo NAME]   NAME = hardarch | hardarch-testfill: the live system is installed ONLY from
#   our signed repo /srv/hardarch/repo/NAME (installer/iso-packages.txt) and carries work/rootfs-NAME.sfs;
#   the ISO is named hardarch[-testfill]-<date>-x86_64.iso. Without --repo: the old behaviour (Arch mirrors).
set -euo pipefail
REPO=; [ "${1:-}" = --repo ] && REPO=$2
SFS=/build/work/rootfs${REPO:+-$REPO}.sfs; ISO_NAME=${REPO:-hardarch}
P=/build/work/iso-profile${REPO:+-$REPO}; OUT=/build/iso; W=/build/work/iso-work${REPO:+-$REPO}
[ -f $SFS ] || { echo "make rootfs first ($SFS)" >&2; exit 1; }
if [ -n "$REPO" ]; then RD=/build/repo/$REPO/x86_64; [ -f $RD/hardarch.db.sig ] || { echo "signed repo missing: $RD" >&2; exit 1; }
else [ -f /build/repo/x86_64/hardarch.db ] || { echo "make repo first" >&2; exit 1; }; fi
pacman -S --noconfirm --needed archiso >/dev/null 2>&1
rm -rf "$P" "$W"; cp -r /usr/share/archiso/configs/releng "$P"

cat > "$P/profiledef.sh" <<'EOF'
#!/usr/bin/env bash
iso_name="@ISO_NAME@"
iso_label="HARDARCH_$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y%m)"
iso_publisher="hardarch"
iso_application="hardarch installer"
iso_version="$(date --date="@${SOURCE_DATE_EPOCH:-$(date +%s)}" +%Y.%m.%d)"
install_dir="arch"
buildmodes=('iso')
bootmodes=('bios.syslinux' 'uefi.grub')
arch="x86_64"
pacman_conf="pacman.conf"
airootfs_image_type="squashfs"
airootfs_image_tool_options=('-comp' 'zstd' '-Xcompression-level' '15' '-b' '1M')
bootstrap_tarball_compression=('zstd' '-c' '-T0' '--long' '-19')
file_permissions=(
  ["/etc/shadow"]="0:0:400"
  ["/root"]="0:0:750"
  ["/usr/local/bin/hardarch-install"]="0:0:755"
  ["/usr/share/hardarch/rootfs.sfs"]="0:0:644"
)
EOF
sed -i "s/@ISO_NAME@/$ISO_NAME/" "$P/profiledef.sh"

grep -vE '^\s*(#|$)' /build/installer/iso-packages.txt > "$P/packages.x86_64"

# pacman: legacy = our repo first (+ Arch); --repo = ONLY our signed repo and keyring (built by build-rootfs.sh --repo)
if [ -n "$REPO" ]; then
  [ -d /build/work/$REPO-gnupg ] || { echo "run build-rootfs.sh --repo $REPO first (keyring)" >&2; exit 1; }
  rm -rf /build/work/$REPO-cache; mkdir -p /build/work/$REPO-cache
  sed -e "s|@REPO@|$RD|; s|@GPGDIR@|/build/work/$REPO-gnupg|; s|@CACHEDIR@|/build/work/$REPO-cache|" /build/conf/pacman-pacstrap.conf.in > "$P/pacman.conf"
else
  sed -e '/^NoExtract/d' -e '/^\[core\]/i [hardarch]\nSigLevel = Optional TrustAll\nServer = file:///build/repo/$arch\n' /etc/pacman.conf > "$P/pacman.conf"
fi

# kernel name: linux -> linux-hardened-custom everywhere in the boot configs
A="$P/airootfs"
mkdir -p "$A/etc/mkinitcpio.d"; rm -f "$A/etc/mkinitcpio.d/linux.preset"
cat > "$A/etc/mkinitcpio.d/linux-hardened-custom.preset" <<'EOF'
PRESETS=('archiso')
ALL_kver='/boot/vmlinuz-linux-hardened-custom'
archiso_config='/etc/mkinitcpio.conf.d/archiso.conf'
archiso_image="/boot/initramfs-linux-hardened-custom.img"
EOF
# boot menu entry "copy to RAM": the live system runs from RAM, the ISO stick is released and
# can then be chosen as the boot USB stick of the installation (2 devices instead of 3)
python3 - "$P" <<'PY'
import sys, re
P = sys.argv[1]
g = open(P + "/grub/grub.cfg").read()
m = re.search(r'^menuentry "Arch Linux install medium \(.*?^}\n', g, re.S | re.M)
e = m.group(0).replace('install medium (', 'install medium, copy to RAM (').replace("--id 'archlinux'", "--hotkey r --id 'archlinux-copytoram'").replace('%KERNEL_PARAMS%', 'copytoram %KERNEL_PARAMS%')
g = g[:m.end()] + "\n" + e + g[m.end():]
open(P + "/grub/grub.cfg", "w").write(g)
sl = open(P + "/syslinux/archiso_sys-linux.cfg").read()
m = re.search(r'^LABEL arch\n.*?(?=^\n|\Z)', sl, re.S | re.M)
e = m.group(0).replace('LABEL arch', 'LABEL archram').replace('(%ARCH%, BIOS)', '(%ARCH%, BIOS), copy to ^RAM').replace('%KERNEL_PARAMS%', 'copytoram %KERNEL_PARAMS%')
sl = sl[:m.end()] + "\n" + e + sl[m.end():]
open(P + "/syslinux/archiso_sys-linux.cfg", "w").write(sl)
PY
grep -q copytoram "$P/grub/grub.cfg" && grep -q copytoram "$P/syslinux/archiso_sys-linux.cfg" || { echo "copytoram menu entries not generated" >&2; exit 1; }

LIVE="lockdown=integrity module.sig_enforce=1 ipv6.disable=1 selinux=0 slab_nomerge init_on_alloc=1 init_on_free=1 randomize_kstack_offset=on"
for f in $(grep -rl 'vmlinuz-linux\|initramfs-linux' "$P/syslinux" "$P/grub" "$P/efiboot" 2>/dev/null); do
  sed -i 's/vmlinuz-linux\b/vmlinuz-linux-hardened-custom/g; s/initramfs-linux\.img/initramfs-linux-hardened-custom.img/g' "$f"
  sed -i "s|archisosearchuuid=%ARCHISO_UUID%|archisosearchuuid=%ARCHISO_UUID% $LIVE|g" "$f"
done
# initramfs of the live system: no PXE/NFS/NBD hooks (not in our kernel)
sed -i 's/^HOOKS=.*/HOOKS=(base udev microcode modconf kms memdisk archiso archiso_loop_mnt block filesystems keyboard)/' "$A/etc/mkinitcpio.conf.d/archiso.conf"
# root shell is bash (releng uses zsh, which we do not ship)
sed -i 's#^root:x:0:0:root:/root:/usr/bin/zsh#root:x:0:0:root:/root:/bin/bash#' "$A/etc/passwd"
rm -rf "$A/etc/systemd/system/multi-user.target.wants/"{sshd.service,iwd.service,systemd-networkd.service,systemd-resolved.service,reflector.service,choose-mirror.service,livecd-talk.service,pacman-init.service,qemu-guest-agent.service,vboxservice.service,vmware-vmblock-fuse.service,vmtoolsd.service,hv_fcopy_daemon.service,hv_kvp_daemon.service,hv_vss_daemon.service} 2>/dev/null || true
rm -rf "$A/etc/systemd/network" "$A/etc/systemd/system/systemd-networkd-wait-online.service.d" "$A/etc/xdg/reflector" "$A/root/.automated_script.sh" "$A/etc/ssh" 2>/dev/null || true

# installer + system image
install -Dm755 /build/installer/hardarch-install "$A/usr/local/bin/hardarch-install"
install -Dm644 $SFS "$A/usr/share/hardarch/rootfs.sfs"
# start the installer on tty1 (autologin root is part of releng)
rm -f "$A/root/.zlogin"
cat > "$A/root/.bash_profile" <<'EOF'
if [ "$(tty)" = /dev/tty1 ]; then
  /usr/local/bin/hardarch-install
  echo; echo "hardarch-install finished. Remove the installation stick and reboot: systemctl reboot"
fi
EOF

mkdir -p "$OUT"
mkarchiso -v -r -w "$W" -o "$OUT" "$P" > /build/logs/mkarchiso${REPO:+-$REPO}.log 2>&1 || { tail -30 /build/logs/mkarchiso${REPO:+-$REPO}.log; exit 1; }
ls -la "$OUT"
cd "$OUT" && sha256sum $ISO_NAME-[0-9]*.iso | tee $ISO_NAME.sha256
