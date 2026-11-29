# hardarch: one ISO, two boot modes (Live and Install)

The ISO carries ONE copy of the system: `arch/x86_64/airootfs.sfs`, the full hardarch image (`work/rootfs-NAME.sfs`, built by
`rootfs/build-rootfs.sh`). The boot menu starts it in one of two ways.

| Menu entry | What runs | SELinux | Persistence |
|---|---|---|---|
| hardarch Live | full desktop (LightDM + XFCE), LKRG, Tetragon, nftables kill switch, podman containers (sing-box, dnscrypt-proxy, monitoring), as installed | see "SELinux" below | none, everything is in RAM |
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
  `installer/build-live-layer.sh` as the difference of a chroot over an overlay of the image: user `live` (staff_u, groups wheel
  and hmon-view, password locked until the boot prompt), `/etc/fstab` (tmpfs), volatile journald, LightDM drop-in, the password
  prompt, the install target, the installer and its tools (dialog, gptfdisk, arch-install-scripts, taken from the signed repo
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
  `/var/lib/hardarch-mon` 768 M, `/var/lib/containers/storage` 3 G, `/tmp` 25% (noexec). journald is volatile (96 M),
  AIDE is skipped (`ConditionPathExists=/boot/hardarch/aide.db.gz`, there is no baseline in live).
* **Login.** At boot `hardarch-live-passwd.service` asks for the password of `live` on the console (once per boot, before LightDM;
  8+ characters, ru/en text). No account without a password, no autologin, root stays locked, `sudo` uses the live password.

## Security properties: live vs installed

| | Installed | Live |
|---|---|---|
| Disk | LUKS2 with a detached header on the stick | nothing on disk, RAM only; nothing is written to any disk |
| Kernel hardening, lockdown, modules_disabled, LKRG, Tetragon, nftables kill switch, containers | yes | yes, same image, same `late-lockdown` |
| SELinux | enforcing | see below |
| AIDE | baseline on the stick | none |
| Journal | persistent, sealed | volatile, 96 M |
| Passwords | chosen at install | chosen at every boot |
| Persistence of anything (VPN configs, browser profile) | yes | none: enter VPN configs again every boot |

## SELinux in live (status)

The image is labelled and the policy loads in the live session. Boot with an enforcing kernel does NOT work yet: systemd cannot
dyntransition into `init_t` ("Failed to transition into init label ... Permission denied"), services are then started in the wrong
domain and the boot ends in emergency mode (KNOWN-ISSUES KI-LIVE-001). Until that is fixed the Live entries boot with
`enforcing=0` (permissive: policy loaded, denials logged and not enforced). `hardarch.enforce` on the command line starts
`hardarch-live-enforce.service`, which runs `setenforce 1` early in boot, for experiments. Install mode has SELinux off by design,
as the installer environment always had.

## RAM

Measured in QEMU (6 GB for Live, 8 GB for copy to RAM, desktop idle, containers up): plain Live uses about 1.4 GB (+2.2 GB page
cache of the squashfs), upper layer 0.9 MB, `cow_spacesize` limit 2.9 GB (50% of RAM, a limit, not an allocation). Copy to RAM:
1.8 GB in the `copytoram` tmpfs (both images), 3.4 GB used in total, the ISO device was ejected and the session kept running. So:
4 GB is the practical minimum for Live, 6 GB comfortable, 8 GB or more for copy to RAM. Install mode (console and installer): 2 GB,
copy to RAM 4 GB. Reports: `reports/live-*.txt`.

## Persistence (plan, not implemented)

An encrypted persistent partition on the same stick, opened in the initramfs hook (a new step before the overlay is mounted):

1. A GPT partition `hardlive` after the ISO (appended partition), LUKS2 (argon2id), passphrase asked on the console in the hook,
   `cryptsetup` is added to the initramfs.
2. The overlay upper layer moves from tmpfs to a directory on that filesystem (`cow_device`-style, as archiso does with
   `cow_label`), with an own `workdir`; the live layer and the image stay read-only, so updates of the ISO keep the data.
3. SELinux labels come from xattrs on the ext4 partition; `/home/live`, `/etc/NetworkManager/system-connections` and
   `/etc/sing-box` are the candidates for a narrower bind-mounted persistence instead of the whole upper layer.
4. No passwordless unlock: the same passphrase may set the live user's password (one prompt instead of two).
5. Tails-like clean mode stays the default entry; the persistent entry is a separate menu item.

## Build

```
make rootfs           # rootfs/build-rootfs.sh --repo hardarch: image, preloaded images, labels
installer/build-iso.sh --repo hardarch    # live layer, initramfs, ISO (ISO_TEST=1 ISO_SUFFIX=-live-test for the test build)
```
`rootfs/overlay-patch.list` lists the overlay files that are copied over the image until the hardarch-config package is rebuilt
(its pkgrel is bumped to 3); empty the list after the repo has the new package (KNOWN-ISSUES KI-011).
Tests: `installer/run-live-test.sh`, `installer/run-install-test.sh`, `installer/run-tui-test.sh`.
