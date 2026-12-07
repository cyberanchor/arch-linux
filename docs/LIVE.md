# hardarch: one ISO, two boot modes (Live and Install)

The ISO carries ONE copy of the system: `arch/x86_64/airootfs.sfs`, the full hardarch image (`work/rootfs-NAME.sfs`, built by
`rootfs/build-rootfs.sh`). The boot menu starts it in one of two ways.

| Menu entry | What runs | SELinux | Persistence |
|---|---|---|---|
| hardarch Live | full desktop (LightDM + XFCE), LKRG, Tetragon, nftables kill switch, podman containers (sing-box, dnscrypt-proxy, monitoring), as installed | Enforcing (see "SELinux in live") | none, everything is in RAM |
| hardarch Live, copy to RAM | the same, the two squashfs files are copied to RAM first; the stick can be removed | same | none |
| hardarch Live, without shadow stack | Live with `clearcpuid=user_shstk` (docs/SHADOW-STACK.md, emergency exit) | same | none |
| hardarch Install | console only (`hardarch-install.target`): the TUI installer on tty1, a root shell on tty2 | off (`selinux=0`), nothing else runs | none |
| hardarch Install, copy to RAM | the same from RAM: the ISO stick can be chosen as the boot USB stick of the installation | off | none |

Kernel command line of every entry: the hardened line of the installed system (`usr/lib/hardarch/cmdline`, read from the image at
build time) plus `archisobasedir=arch archisosearchuuid=... hardarch.mode=live|install copytoram=y|n`. Install entries add
`systemd.unit=hardarch-install.target selinux=0`. `lockdown=integrity module.sig_enforce=1` stay in both modes.

## Design

* **Image.** `rootfs.sfs` is SELinux-labelled at build time (`setfiles` on the image directory before `mksquashfs -xattrs`), so
  the overlay root and the installer copy get the labels as they are. The container images are preloaded: a read-only
  containers/storage tree packed as `usr/share/hardarch/containers.sfs`, mounted by `var-lib-hardarch-imagestore.mount` at
  `/var/lib/hardarch/imagestore` and given to podman as `additionalimagestores` (`etc/containers/storage.conf.d`). The writable
  graph root stays `/var/lib/containers/storage` (a tmpfs in live, because overlay layers cannot sit on the overlay root). No image
  is loaded at boot (`hardarch-images.service` is skipped: no archives in `usr/share/hardarch/images`; it only orders the mount
  for the quadlets). The installed system gets the same files and the same mount.
* **Live layer.** What exists only in the live session is NOT in the image but in `arch/x86_64/live.sfs` (7 MB), built by
  `installer/build-live-layer.sh` as the difference of a chroot over an overlay of the image: user `live` (staff_u, groups wheel,
  hmon-view and autologin, password `live`), `/etc/fstab` (tmpfs), volatile journald, the LightDM autologin drop-in, the
  install target, the installer and its tools (dialog, gptfdisk, arch-install-scripts, taken from the signed repo
  with the signature checked, not in the pacman database). The installer copies from the mounted `airootfs.sfs` only, so the
  installed system has none of it.
* **Why an initramfs hook of our own** (`installer/live/initcpio/hooks/hardarch_live`) and not archiso's: archiso mounts exactly
  one image, and the live layer must be a second lower layer of the overlay. The hook is archiso's hook trimmed (no dm-snapshot,
  PXE, signatures) with two images, and keeps its names (`/run/archiso/{bootmnt,airootfs,cowspace,copytoram}`, `archisobasedir`,
  `archisosearchuuid`, `copytoram`, `cow_spacesize`, `checksum=y`), so the installer's live-disk detection is unchanged. The boot
  loaders, El Torito and ESP are still made by `mkarchiso` on a stub profile; `xorriso -boot_image any replay` then swaps in the
  real payload.
* **Root.** overlayfs(lower = live.sfs : airootfs.sfs, upper = tmpfs `cowspace`, size `cow_spacesize`, default 50% of RAM, a limit,
  RAM is used on demand). Size-capped tmpfs for the busy directories: `/var/log/audit` 64 M, `/var/log/tetragon` 128 M,
  `/var/lib/hardarch-mon` 768 M, `/var/lib/containers/storage` 3 G (all mounted by the initramfs hook), `/tmp` 25% (noexec). journald is volatile (96 M),
  AIDE is skipped (`ConditionPathExists=/boot/hardarch/aide.db.gz`, there is no baseline in live).
* **Login.** LightDM logs the user `live` in by itself: the greeter starts and logs `live` in after 2 s
  (`autologin-user-timeout=2`; with 0 the session died at once, see `95-hardarch-live.conf`). LightDM's autologin PAM service
  requires the group `autologin`. The password is `live`, for sudo, the screen locker and the greeter after a logout. Root stays
  locked. Until RC4 the password was asked on the console at every boot (`hardarch-live-passwd.service`); the owner dropped the
  prompt on 2026-12-07. Consequence: whoever sits at a running live session has root through sudo. sshd is not enabled, so the
  known password is not reachable over the network.

## Security properties: live vs installed

| | Installed | Live |
|---|---|---|
| Disk | LUKS2 with a detached header on the stick | nothing on disk, RAM only; nothing is written to any disk |
| Kernel hardening, lockdown, modules_disabled, LKRG, Tetragon, nftables kill switch, containers | yes | yes, same image, same `late-lockdown` |
| SELinux | enforcing | see below |
| AIDE | baseline on the stick | none |
| Journal | persistent, sealed | volatile, 96 M |
| Passwords | chosen at install | `live`, public; LightDM autologin |
| Persistence of anything (VPN configs, browser profile) | yes | none: enter VPN configs again every boot |

## SELinux in live

The Live entries boot **Enforcing** (policy of the image, labels from the squashfs xattrs). What the initramfs hook
(`installer/live/initcpio/hooks/hardarch_live`) does for that, in this order:

1. mounts both squashfs files (optionally from RAM) and loads the policy of the image with `load_policy -i` (chroot into the lower
   image, like dracut's `selinux-loadpolicy`), then switches the kernel to permissive for the rest of the hook: the initramfs runs in
   `kernel_t` and the policy does not let it associate labels;
2. mounts the tmpfs upper layer and gives its root directory the label `root_t` with `setfattr` (util-linux `mount` silently drops
   `rootcontext=` in an initramfs). Without that the root of the overlay is `tmpfs_t` and every confined domain (kmod, nftables,
   sysctl, userdbd, ...) is denied `search` on `/`: the boot died with "libzstd.so.1: Permission denied";
3. mounts the overlay, then the size-capped tmpfs for `/var/lib/containers/storage` (3 G), `/var/log/audit` (64 M),
   `/var/log/tetragon` (128 M), `/var/lib/hardarch-mon` (768 M) on it and labels each root (`container_var_lib_t`, `auditd_log_t`,
   `tetragon_log_t`, `container_file_t`). The same mounts from fstab were refused with EBUSY ("already mounted on /dev/shm") in an
   enforcing boot, from a confined domain;
4. switches the kernel back to enforcing and lets `switch_root` exec init: PID 1 is `init_t` from the first instruction.

systemd still logs "Failed to transition into init label ... Permission denied": it asks for `init_t -> init_t` dyntransition, which
the policy does not allow and which is not needed. The policy gaps that an enforcing session showed are in the local modules
`selinux/modules/hardarch_podman.te` (crun/conmon/userdb, kmod, journal flush, tetragon, ip; `/var/lib/hardarch-mon` as
`container_file_t`) and `hardarch_session.te` (per-user dbus-broker), shipped by the package `selinux-hardarch-local` 1.0-3.

Known gaps (KNOWN-ISSUES KI-LIVE-008, -009): in an enforcing Live session XFCE has no panel and no wallpaper (the SVG loader in its
bubblewrap sandbox exits early, no AVC is visible), and alloy and grafana do not start. `sudo -r sysadm_r -t sysadm_t setenforce 0`
gives the full desktop. How to see denials: build with `LIVE_DEBUG_DONTAUDIT=1` (disables dontaudit rules and prints a report on the
console), `sysctl kernel.printk_ratelimit=0`, `journalctl -b -g "avc: "` and the audit log of the sysadm_r session. Install mode runs with
SELinux off (`selinux=0`) as the installer environment always did.

## RAM

Measured in QEMU (6 GB for Live, 8 GB for copy to RAM, desktop idle, containers up): plain Live uses about 1.4 GB (+2.2 GB page
cache of the squashfs), upper layer 0.9 MB, `cow_spacesize` limit 2.9 GB (50% of RAM, a limit, not an allocation). Copy to RAM:
1.8 GB in the `copytoram` tmpfs (both images), 3.4 GB used in total, the ISO device was ejected and the session kept running. So:
4 GB is the practical minimum for Live, 6 GB comfortable, 8 GB or more for copy to RAM. Install mode (console and installer): 2 GB,
copy to RAM 4 GB. Reports: `reports/live-*.txt`.

## Running Live in QEMU

The packages are built for x86-64-v3, so QEMU needs KVM and `-cpu host`: QEMU's default CPU model has no AVX2 and the other v3
instructions. RAM: see above, 6 GB. The kernel has no KMS driver for QEMU graphics: X runs on the firmware framebuffer through
simpledrm, so keep a VGA-compatible display device (`-vga std`, QEMU's default). The UEFI menu (GRUB) hands the framebuffer to the
kernel, and the BIOS Live entries (syslinux) carry `vga=0x318` since RC4 (KI-LIVE-006).

UEFI (OVMF; Arch: package edk2-ovmf, files below; Debian/Ubuntu: package ovmf, `/usr/share/OVMF/OVMF_CODE_4M.fd` and
`OVMF_VARS_4M.fd`):

```
cp /usr/share/edk2/x64/OVMF_VARS.4m.fd /tmp/hardarch-vars.fd
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6G \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/edk2/x64/OVMF_CODE.4m.fd \
  -drive if=pflash,format=raw,file=/tmp/hardarch-vars.fd \
  -cdrom hardarch-rc4-2026.12.07-x86_64.iso -vga std
```

BIOS (SeaBIOS):

```
qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 4 -m 6G -cdrom hardarch-rc4-2026.12.07-x86_64.iso -vga std
```

The default entry "hardarch Live" ends in the XFCE desktop of `live` without a question (the greeter shows for 2 s); the password
is `live`. RC2 and RC3 ask for a password on the console first; in BIOS mode they also need `vga=0x318`: press Tab on the entry
and append ` vga=0x318`.

## Persistence (plan, not implemented)

An encrypted persistent partition on the same stick, opened in the initramfs hook (a new step before the overlay is mounted):

1. A GPT partition `hardlive` after the ISO (appended partition), LUKS2 (argon2id), passphrase asked on the console in the hook,
   `cryptsetup` is added to the initramfs.
2. The overlay upper layer moves from tmpfs to a directory on that filesystem (`cow_device`-style, as archiso does with
   `cow_label`), with an own `workdir`; the live layer and the image stay read-only, so updates of the ISO keep the data.
3. SELinux labels come from xattrs on the ext4 partition; `/home/live`, `/etc/NetworkManager/system-connections` and
   `/etc/sing-box` are the candidates for a narrower bind-mounted persistence instead of the whole upper layer.
4. No passwordless unlock of the partition; its passphrase may also replace the public `live` password for the session.
5. Tails-like clean mode stays the default entry; the persistent entry is a separate menu item.

## Build

```
make rootfs           # rootfs/build-rootfs.sh --repo hardarch: image, preloaded images, labels
installer/build-iso.sh --repo hardarch    # live layer, initramfs, ISO (ISO_TEST=1 ISO_SUFFIX=-live-test for the test build)
```
`rootfs/overlay-patch.list` lists the overlay files that are copied over the image until the hardarch-config package is rebuilt
(its pkgrel is bumped to 3); empty the list after the repo has the new package (KNOWN-ISSUES KI-011).
Tests: `installer/run-live-test.sh`, `installer/run-install-test.sh`, `installer/run-tui-test.sh`.
