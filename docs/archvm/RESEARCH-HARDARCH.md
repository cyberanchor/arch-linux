# archvm: research on hardarch (what to keep, adapt, drop)

Input for the archvm roadmap. Read-only study of the `archvm` branch as checked out on 2026-12-21. Every statement about the
repository carries a `file:line` or a path; "estimate" marks numbers that are not measured. Requirements: `docs/archvm/REQUIREMENTS.md`.

## 0. What hardarch is today (one paragraph)

A hardened Arch image for one AMD laptop: KVM host, Tails/Debian/Windows guests in libvirt, LibreWolf in a rootful podman
container, a sing-box tunnel as the only way out, LUKS2 with a detached header on a USB stick, SELinux enforcing with an admin
role, Tetragon/auditd/AIDE for detection, a Grafana/Loki/Prometheus/Alloy/Suricata stack, and a signed-repo update flow
(README.md:3-5, README.md:13-48). The same rootfs squashfs is used as installed system and as Live ISO
(docs/LIVE.md:1-17); Live is already RAM-only with SELinux Enforcing (docs/LIVE.md:62-88). So archvm starts from the Live mode
and removes the host, the installer and the monitoring.

## 1. Inventory by directory

### 1.1 Repository root and build pipeline

| Path | Verdict | Reason |
|---|---|---|
| `Makefile` | ADAPT | Targets `kernel`, `lkrg`, `selinux`, `pkgs`, `repo`, `rootfs`, `iso` stay (Makefile:42-100). Drop `testimg`/`test`/`sysimg`/`systest` (Makefile:86-100, disk images of the installed system) and `images` (Makefile:81, sing-box/dnscrypt). Add `vmimage` (kernel+initramfs+squashfs for `-kernel` boot, see 8). `pkgs` list loses aide/libvirt-selinux/tetragon (Makefile:77-78). |
| `README.md` | ADAPT | Rewrite; architecture box (README.md:13-24) describes USB+LUKS. Keep "Prior work" and "Decisions" as a base. |
| `LICENSE` | KEEP | MIT; Tails ideas only, copied code goes to a separate GPL-3 directory (REQUIREMENTS.md:62-63). |
| `keys/` | KEEP | Public repo key and PGP keys for sources. |
| `conf/` | KEEP | pacman and makepkg configs for the signed repo. |
| `reports/` | DROP (history) | Test reports of hardarch; start an empty `reports/` for archvm. |

### 1.2 Build pipeline (the valuable part)

| Path | Verdict | Reason |
|---|---|---|
| `world/` (Containerfile, makepkg-hardarch.conf, build-one.sh, pacman*.conf, patches/) | KEEP | Frozen-snapshot rebuild of every package with -march=x86-64-v3, FORTIFY=3, CET/SHSTK, auto-var-init, strict-flex-arrays (docs/WORLD-BUILD.md:7-29). ~19.5 h on 10 CPUs (README.md:150). Per-package patches carry over; drop patches only of dropped packages (`qemu.sh`, `spice.sh` stay only if QEMU host tooling is kept on the build host, not in the image; `mesa.sh`, `gstreamer.sh`, `libvpx.sh`, `aom.sh`, `dav1d.sh`, `svt-av1.sh`, `rav1e.sh`, `libdv.sh`, `libebur128.sh`, `libcanberra.sh`, `lilv.sh`, `serd.sh`, `zix.sh`, `libasyncns.sh`, `grub.sh`, `syslinux.sh`, `libteam.sh`, `mdadm.sh` become dead if their packages leave the closure). |
| `tools/world-*.sh`, `tools/world-deps.sh`, `world-snap-download.sh` | KEEP | Pipeline. Downloads must go through Tor (REQUIREMENTS.md:61): the fetch scripts use plain https and gitlab clones (docs/WORLD-BUILD.md:17-19), so wrap them with torsocks/Tor proxy on the build host. |
| `tools/own-build.sh`, `tools/own-packages.txt` | KEEP/ADAPT | Rebuild of own packages with world flags and `check()` (tools/own-packages.txt:1-12). Remove entries for aide, libvirt-selinux, tetragon-bin, dnscrypt-proxy; add tor, hardened_malloc userland pieces, the clipboard agent. |
| `tools/repo-build.sh`, `repo-assemble.py`, `repo-quarantine.txt` | KEEP | One signed repository is the only package source of the image (docs/REPO.md:1-12). Used at build time only; the image itself does not need pacman (see below). |
| `tools/shstk-closure.py` | KEEP | SHSTK closure check (docs/REPO.md:47-52). |
| `tools/containers.sh` | KEEP | The two build containers (tools/containers.sh:1-5). |
| `tools/hybrid-build.sh`, `hybrid-iso.sh` | KEEP/ADAPT | The hybrid kernel is the target kernel for archvm (see 2). `hybrid-iso.sh` is the template for the archvm image script. |
| `tools/pipeline-*.sh`, `status.sh` | KEEP | Orchestration and status. |
| `tools/cve/` (arch-audit style scan of Arch tracker and Debian) | ADAPT | Useful on the build host as a vulnerability gate before a release (see 6); not in the image. |
| `tools/gen-mon-dashboards.py`, `gen-tetragon-lib.py`, `sigma-to-loki.py`, `sigma/` | DROP | Grafana dashboards and Sigma-to-Loki rules. `gen-tetragon-lib.py` generates `tetragon.tp.d/6x-lib-*.yaml`; keep it only if Tetragon stays (see 6). |
| `rootfs/build-rootfs.sh`, `customize.sh`, `overlay-patch.list` | KEEP/ADAPT | pacstrap from the signed repo only, SELinux labelling, squashfs with xattrs (rootfs/build-rootfs.sh:1-12). Drop the preloaded container store for monitoring images; keep it for the Tox image (see 5). `overlay-patch.list` is empty (rootfs/overlay-patch.list:4) and a workaround for KI-011; remove it and always rebuild the config package. |
| `pkgbuilds/hardarch-config` | ADAPT | Packages `overlay/rootfs` with explicit modes (Makefile:21,63). Rename to `archvm-config`. Its build generates a UEFI var store with Secure Boot keys (KI-RC3-002, docs/KNOWN-ISSUES.md): drop that, a guest is booted with `-kernel`. |
| `pkgbuilds/linux-hardened-custom`, `lkrg-linux-hardened-custom` | KEEP/ADAPT | Kernel and LKRG (see 2). Drop `laptop-lsmod.txt` based localmodconfig (kconfig/apply.sh:18-19). |
| `pkgbuilds/hardened-malloc` | KEEP/ADAPT | See 4. |
| `pkgbuilds/selinux-*`, `shadow-selinux`, `passwdqc` | KEEP | SELinux userland and policy; passwdqc only if passwords stay (no root, no login password at all: drop). |
| `pkgbuilds/aide`, `libvirt-selinux`, `tetragon-bin`, `dnscrypt-proxy`, `arc-gtk-theme` | DROP / DECIDE | aide: no persistent baseline in RAM (docs/LIVE.md:44). libvirt-selinux: no host tooling in the image. tetragon-bin: decision in 6. dnscrypt-proxy: Tor does DNS. arc-gtk-theme: keep only if the owner's dark theme uses it (REQUIREMENTS.md:50). |
| `kconfig/`, `kernel-hybrid/` | KEEP/ADAPT | See 2. |

### 1.3 `installer/`

| Path | Verdict | Reason |
|---|---|---|
| `installer/hardarch-install`, `run-install-test.sh`, `run-install-report.sh`, `run-tui-test.sh`, `iso-packages.txt`, `live-packages.txt` | DROP | Installer, LUKS, detached header, GRUB on a stick (installer/hardarch-install, 355 lines). REQUIREMENTS.md:18 says no installer. |
| `installer/live/initcpio/{hooks,install}/hardarch_live` | KEEP/ADAPT | The initramfs hook mounts the squashfs layers, tmpfs upper layer, loads SELinux policy before the overlay, labels the tmpfs roots (docs/LIVE.md:62-83; installer/live/initcpio/hooks/hardarch_live, 197 lines). Remove archiso device search (`archisosearchuuid`), copytoram, `/var/lib/hardarch-mon` and audit/tetragon tmpfs mounts; boot from a virtio-blk or virtio-fs/initrd-embedded squashfs instead. |
| `installer/live/mkinitcpio-live.conf` | ADAPT | Reduce MODULES/HOOKS to virtio_blk, squashfs, overlay (or build them in, see 2). |
| `installer/build-live-layer.sh`, `installer/live/layer/` | ADAPT | The 7 MB live layer (docs/LIVE.md:27-33) holds user `live`, tmpfs fstab, LightDM autologin, install target. For archvm it becomes the "archvm layer": no installer units (`hardarch-install*.service/target`), no password `live`. |
| `installer/build-iso.sh` | ADAPT | Replace mkarchiso/xorriso/GRUB/syslinux by a script producing `vmlinuz` + `initramfs` + `rootfs.sfs` (+ optional ISO for the owner who wants a boot medium). |
| `installer/run-live-test.sh` | ADAPT | See 7. |

### 1.4 `overlay/rootfs` (becomes the archvm config package)

| Path | Verdict | Reason |
|---|---|---|
| `etc/nftables.d/hardarch.nft`, `usr/lib/hardarch/nft-load`, `nft-failsafe.nft`, `nft-guard`, `hardarch-nft-guard.{service,timer}` | ADAPT | Fail-closed default-drop ruleset with a drop-all fallback and a 30 s re-check (etc/nftables.d/hardarch.nft:1-14). Rewrite the allow-list: only the Tor uid may leave through the single virtio-net link, everything else loopback; delete tun/virbr/podman bridges, vpn_servers set and DNS DNAT to 10.77.0.1 (hardarch.nft:35-83). Keep the `limit rate ... log prefix "KILL-OUT DROP: "` lines: they are the leak monitor input (hardarch-alertd rule `KILL-EGRESS DROP`, usr/bin/hardarch-alertd:24). |
| `usr/bin/hardarch-killswitch`, `hardarch-uplink-guard`, `hardarch-vpn-*`, `hardarch-ruler-bridge`, `etc/hardarch/vpn-servers.extra`, `etc/nftables.d/vpn-servers.set` | DROP | sing-box VPN management. `hardarch-killswitch off <if>` (usr/bin/hardarch-killswitch:5-10) deliberately opens a hole; archvm should have no such command (owner wants a kill switch, not a bypass). |
| `etc/nftables.d/hardarch-mon.nft`, `etc/hardarch/mon/`, `usr/share/hardarch/mon/`, `usr/lib/hardarch/mon-*`, `etc/containers/systemd/hardarch-*.container` | DROP | Monitoring stack and Suricata (docs/MONITORING.md:7-14). |
| `etc/containers/systemd/sing-box.container`, `dnscrypt-proxy.container`, `etc/dnscrypt-proxy/` | DROP | Replaced by native Tor. |
| `etc/libvirt/`, `usr/lib/hardarch/libvirt-*`, `usr/lib/systemd/system/virt*d.service.d/`, `etc/polkit-1/rules.d/50-hardarch-libvirt.rules`, `usr/share/qemu/` | DROP | libvirt host tooling. |
| `usr/bin/hardarch-vm` | ADAPT (host side) | Becomes the host-side launcher, see 8. Not shipped inside the image. |
| `usr/bin/hardarch-browser`, `usr/lib/hardarch/browser-run`, `etc/sudoers.d/30-hardarch-browser`, `usr/share/applications/hardarch-browser.desktop` | DROP/ADAPT | Rootful podman launcher through sudo to `sysadm_t` plus a per-start Xephyr (usr/lib/hardarch/browser-run:1-30). archvm has no sudo and runs LibreWolf natively (see 3, 5). Keep the idea of Xephyr only for the Tox container if Xwayland isolation is wanted. |
| `etc/sudoers.d/10-hardarch`, `20-hardarch-panic`, `usr/bin/hardarch-panic` | DROP | No sudo; `%wheel ALL=(ALL:ALL) ALL` (etc/sudoers.d/10-hardarch:12). Panic button becomes a panel button that calls a root-owned systemd unit through polkit-free D-Bus-less means (see 3). |
| `etc/polkit-1/`, `etc/security/passwdqc.conf` | DROP | No polkit authentication without an admin; udisks2 is removed (no disks). |
| `etc/audit/rules.d/*` | ADAPT | 58 rules with keys identity, sudoers, pam, modules, exec_tmp, mac_policy, firewall, vpn, boot, tetragon, ptrace (etc/audit/rules.d/10-hardarch.rules; keys in usr/bin/hardarch-alertd:11-13). Keep the subset useful in RAM-only mode, ship `-e 2` (immutable) as today (KI-ST-008). Log to a small tmpfs (64 M, docs/LIVE.md:42). |
| `etc/tetragon/`, `usr/lib/systemd/system/tetragon.service`, `usr/share/hardarch/tetragon-templates`, `usr/bin/hardarch-bpf-inventory`, bpf-inventory units | DECIDE | See 6. |
| `usr/bin/hardarch-alertd`, `hardarch-notify`, `etc/xdg/autostart/hardarch-notify.desktop` | KEEP/ADAPT | The alert pipeline without Loki (see 6). |
| `usr/bin/hardarch-aide-update`, aide units, `etc/aide.conf` | DROP | AIDE baseline lives on the USB stick (README.md:23). The image is a read-only squashfs, so integrity is the image hash plus IPE/dm-verity (kernel-hybrid/README.md:24). |
| `usr/bin/hardarch-update`, `hardarch-permission-hardener`, `usr/share/libalpm/` hooks | DROP | No pacman in the image, no updates (docs/UPDATES.md:1-12); the SUID-strip hook becomes a build-time step. |
| `usr/bin/hardarch-status`, `hardarch-dashboard`, `hardarch-honeyfiles` | ADAPT | Status panel and honeyfile canaries are cheap alerts (honeyfile policy is `hardarch-honeyfile`, usr/bin/hardarch-alertd:79); keep a trimmed `status`. `hardarch-dashboard` is Grafana: drop. |
| `usr/bin/hardarch-notify` | KEEP | Reads `alerts.jsonl` and calls `notify-send` (usr/bin/hardarch-notify:1-26). |
| `etc/NetworkManager/`, `usr/lib/systemd/system/NetworkManager.service.d/` | ADAPT | NM is required by the owner (REQUIREMENTS.md:41). Config: one wired virtio link, DHCP only, no DNS handling, no IPv6, no connectivity check; dispatcher script (hardarch routing one, docs/THREAT-MODEL.md:22) dropped. |
| `etc/lightdm/`, `etc/X11/` | ADAPT | Autologin without password and a locked-down greeter session; see 3 for the lock screen. |
| `etc/xdg/hardarch/{gtk-3.0,gtk-4.0,xfce4/*}` | KEEP/ADAPT | Panel layout, xfconf (thunar, desktop, xfwm4, session), terminal. These are where "remove from XFCE everything that weakens security" is implemented; change to Whisker menu, Nautilus, RU/EN switch (already `xfce4-xkb-plugin`, packages/desktop.txt:8), dark solid background (`xfce4-desktop.xml`), custom right-click menu. |
| `etc/sysctl.d/90-hardarch.conf`, `50-*.conf`, `etc/modprobe.d/90-hardarch.conf` | KEEP/ADAPT | Sysctl hardening (`vm.mmap_min_addr`, `kernel.oops_limit=1`, `panic=10`: sysctl.d/90-hardarch.conf:10-25), `vm.max_map_count = 1048576` (:26, needed for hardened_malloc). Drop KVM options (`options kvm_amd nested=0`, modprobe.d:1-4). Keep `install dccp /bin/false` style blacklists only if modules stay. |
| `usr/lib/hardarch/cmdline` | ADAPT | AMD-specific and host-specific items must go: `amd_iommu=force_isolation`, `kvm-amd.nested=0`, `amd_pstate=active`, `efi=disable_early_pci_dma`, `erst_disable`, `efi_pstore...`, `random.trust_cpu=off` (usr/lib/hardarch/cmdline:1). Keep lockdown, slab, init_on_*, oops=panic, `ipv6.disable=1`, `audit=1`; add `selinux=1 enforcing=1`, and decide `random.trust_cpu` (a VM has no other early entropy: see Conflicts). `slab_debug=FZ` and `kfence.sample_interval=100` are test settings (KI-KH-003). |
| `usr/lib/hardarch/late-lockdown`, `hardarch-late-lockdown.service` | KEEP/ADAPT | Loads the module list, then `kernel.modules_disabled=1`, `lkrg.block_modules=1`, `kernel.modprobe=` (usr/lib/hardarch/late-lockdown:5-16). Module list shrinks to LKRG, nf_tables family, and whatever is not built in (see 2). |
| `usr/lib/hardarch/{images-load,sys-rw,auditd.conf.settings}`, `hardarch-images.service`, `var-lib-hardarch-imagestore.mount`, `etc/containers/storage.conf.d/50-hardarch-imagestore.conf` | ADAPT | Preloaded read-only image store (docs/LIVE.md:21-26) is reused for the Tox image. |
| `usr/lib/systemd/system/*.service.d/50-hardened-malloc.conf` (auditd, NetworkManager, polkit, chronyd, udisks2, logind, virt*) | ADAPT | See 4; replaced by one global mechanism. chronyd and virt* ones disappear. |
| `usr/lib/systemd/system/hardarch-cve-check.{service,timer}` | DROP | Runs `arch-audit` online (usr/lib/systemd/system/hardarch-cve-check.service:9); see KI-CVE-001 and 6. |
| `etc/systemd/system/chronyd.service.d`, chrony units | DROP | Requirement: no time sync. |
| `usr/lib/{sysusers,tmpfiles,modules-load}.d/hardarch-{mon,vpn,containers}.conf` | ADAPT | Drop `hmon-*` users (usr/lib/sysusers.d/hardarch-mon.conf:8-12) and the vpn uid 960 (the Tor uid replaces it as the single egress uid). |

### 1.5 `selinux/`, `containers/`, `packages/`, `test/`

| Path | Verdict | Reason |
|---|---|---|
| `selinux/build_hardarch.sh` and `pkgbuilds/selinux-upstream/{PIN,build_hardarch.sh}` | KEEP | Build of the archlinuxhardened/selinux userland (Makefile:73-75). |
| `selinux/modules/*` | see 3 | |
| `containers/build.sh` | ADAPT | Builds sing-box, dnscrypt-proxy and LibreWolf images (containers/build.sh:7-34). Keep the pattern (verified upstream release, pinned sha256, minisign, `podman save` OCI archive); replace by a Tox image. |
| `containers/librewolf/` (Containerfile, build.sh, `librewolf.overrides.cfg`) | ADAPT | Debian-based image with the LibreWolf signed apt repo (containers/librewolf/build.sh:4-9). The owner's browser may run natively instead (see 5); the overrides file is reusable as Tor-aware prefs. |
| `containers/sing-box/`, `dnscrypt-proxy/`, `monitoring/` | DROP | |
| `packages/base.txt` | ADAPT | Remove `cryptsetup`, `grub`, `efibootmgr`, `amd-ucode`, `linux-firmware-amdgpu`, `mkinitcpio` (build-time only), `sudo`, `dosfstools`, `gptfdisk`, `squashfs-tools`, `tcpdump`, `inetutils` (packages/base.txt:3-30). Keep `zram-generator` only if swap-in-RAM is wanted. |
| `packages/desktop.txt` | ADAPT | Remove `pipewire*`, `wireplumber`, `pavucontrol`, `xfce4-pulseaudio-plugin` (packages/desktop.txt:36-41, RC2 additions), `udisks2`, `gvfs`, `xfce4-power-manager`, `light-locker`, `polkit`, `mesa` (or keep the software part), `lightdm-gtk-greeter` if autologin. Add Whisker menu, Nautilus, `xdg-desktop-portal` decision. |
| `packages/network.txt` | ADAPT | Remove `chrony`, `conntrack-tools`; keep `networkmanager`, `nftables`; add `tor`, `torsocks` (not for the browser). `network-manager-applet` is the panel entry point for the "Tor switch" menu. |
| `packages/security.txt` | ADAPT | Keep `audit`, `hardened-malloc`, `libnotify`; drop `aide`, `lynis`, `arch-audit`, `checksec`, `bpftrace`, `bpf`, `strace`, `passwdqc` (dev tools; bpftrace needs compilers, docs/THREAT-MODEL.md:50). |
| `packages/virt.txt` | DROP | Whole file: libvirt, qemu, swtpm, dnsmasq, virt-manager, seabios, edk2-ovmf (packages/virt.txt:1-20). Only `podman`, `crun`, `netavark`, `aardvark-dns`, `passt` stay (for the Tox container). |
| `packages/selinux.txt` | KEEP | |
| `test/` | see 7 | |
| `docs/` | see below | |

Docs: keep `CLANG-LKRG.md`, `CLANG-REVIEW.md`, `SHADOW-STACK.md`, `WORLD-BUILD.md`, `REPO.md`, `LIVE.md` (rewrite), `KNOWN-ISSUES.md`
(archive and start a new table; many KI-* are laptop specific), `THREAT-MODEL.md` (rewrite). DROP `MONITORING.md`, `UPDATES.md`,
`ISOLATION-ROADMAP.md` (host/VM isolation, 515 lines), `CMDLINE-MATRIX.md` (reuse the matrix method), `LIVETEST-2026-11-29.md`, `TESTPLAN.md` (reuse structure).

## 2. Kernel

### 2.1 Existing fragments

`kconfig/apply.sh` builds: Arch linux-hardened config, `localmodconfig` against `kconfig/laptop-lsmod.txt` (kconfig/apply.sh:18-19),
then merges fragments and checks every requested value (apply.sh:20-45). The hybrid variant adds `50-hybrid.config` (apply.sh:12-13).

| Fragment | archvm |
|---|---|
| `10-remove.config` (214 lines) | KEEP most. Wi-Fi/BT/sound/media/FireWire/USB4/IIO/joystick/tablet/TPM/CCP/staging/MSR/CPUID (10-remove.config:1-43), network protocols (:62-88), network and exotic filesystems (:89-134), old ABIs, io_uring, userfaultfd, kexec, hibernation, debugfs, devmem (:135-170), unused LSMs (:171-176), IPv6 extras, suspend, Rust, vhost (:177-205), the 2026-11-28 hardening-checker cuts (:206-214). **Must change**: `# CONFIG_HYPERVISOR_GUEST is not set` (10-remove.config:55) and `# CONFIG_VFIO` (:60) describe a host; archvm is a guest, so `HYPERVISOR_GUEST`, `PARAVIRT`, `KVM_GUEST` must be on. `# CONFIG_FUSE_FS` (:122-ish) off is fine unless virtio-fs is chosen. |
| `20-hardening.config` (67 lines) | KEEP. Memory protections, slab hardening, shadow stack (`X86_USER_SHADOW_STACK`, :43), BPF JIT always on, UBSAN trap, `CONFIG_LSM` (:5), module signing (:10). Remove `AMD_IOMMU`/`IOMMU_DEFAULT_DMA_STRICT` (:41-42), they need hardware (a QEMU guest can use `intel-iommu`/virtio-iommu only if configured; skip). `TRIM_UNUSED_KSYMS` stays off for LKRG (:65-66). |
| `30-required.config` (59 lines) | REWRITE. It lists host needs: `KVM=m`, `KVM_AMD`, `TUN`, `BRIDGE`, `VETH` (:1-4), AMDGPU (:43), `EFI` (:47), AMD pstate. Keep `NF_TABLES*`, `NAMESPACES`, `USER_NS`, `OVERLAY_FS`, `CGROUP_BPF`, `VETH` (podman), `IPV6=y` for nft inet (:50). Drop KVM, DM_CRYPT/DM_INTEGRITY, BRIDGE, MACVLAN, AMDGPU, SYSFB_SIMPLEFB. |
| `40-clang.config` | KEEP as an option (RANDSTRUCT_FULL, kCFI, ThinLTO; known LKRG conflict, docs/CLANG-LKRG.md). Decide after the gcc hybrid works; kCFI would be the better protection against a kernel exploit but LKRG's ThinLTO hook issue must be fixed first. |
| `50-hybrid.config` | KEEP. SLAB_VIRTUAL, OpenPaX, IPE, dm-verity, KFENCE off (kernel-hybrid/README.md:21-27). IPE + dm-verity gives archvm an integrity-checked read-only root for free: use it (squashfs on a verity-protected virtio-blk). OpenPaX needs `user.pax.flags=m` on LibreWolf (kernel-hybrid/README.md:35-37): this applies to the native LibreWolf and to any Electron/JIT program (Electrum is Python/Qt: no JIT; check Psi+ WebKit, if any). |
| `laptop-lsmod.txt`, `generated/final-*.config` | DROP the lsmod; regenerate `final-archvm.config`. The hybrid config has 119 `=m` options and 9 000+ lines because of the Arch base config (kconfig/generated/final-hybrid.config). |

Because the base is Arch's config with `localmodconfig`, the real way to get a QEMU-only kernel is to **change the base**: start from
`make defconfig` + `kvm_guest.config` (arch/x86/configs/kvm_guest.config, in-tree) instead of the stock config, or keep
localmodconfig with an `lsmod` taken from one run of the archvm test VM (same mechanism, new input file). The second is the lowest
risk because `apply.sh` already verifies every fragment value after the merge.

### 2.2 Proposal: `kconfig/15-qemu-guest.config` (new, between 10 and 20)

Same style as the existing fragments (one `CONFIG_X=y` or `# CONFIG_X is not set` per line, comments with the reason).
Everything the guest needs is **built in (=y)**; nothing is `=m` except what must stay a module (LKRG, see 2.3).

```
# ---- QEMU/KVM guest: paravirtual devices only ----
CONFIG_HYPERVISOR_GUEST=y
CONFIG_PARAVIRT=y
CONFIG_KVM_GUEST=y
# CONFIG_PARAVIRT_SPINLOCKS is not set        # 1-4 vCPU guest, one less hypercall surface
CONFIG_PVH=y                                  # only if -kernel boot with PVH is used; else drop
# CONFIG_XEN is not set
# ---- firmware / boot: direct kernel boot (-kernel/-initrd), no EFI, no firmware blobs ----
# CONFIG_EFI is not set                       # (host fragment sets y; unset there)
# CONFIG_FW_LOADER is not set                 # no device needs firmware in the guest
# CONFIG_FIRMWARE_IN_KERNEL is not set
# ---- storage: virtio-blk for the squashfs (verity), nothing else ----
CONFIG_VIRTIO=y
CONFIG_VIRTIO_PCI=y
CONFIG_VIRTIO_BLK=y
# CONFIG_VIRTIO_MMIO is not set               # q35/pc use PCI
# CONFIG_SCSI_VIRTIO is not set               # only if virtio-scsi is used
# CONFIG_ATA is not set  # CONFIG_SATA_AHCI is not set  # CONFIG_NVME_CORE is not set
# CONFIG_BLK_DEV_SR is not set  # CONFIG_CDROM is not set  # CONFIG_ISO9660_FS is not set
CONFIG_SQUASHFS=y
CONFIG_SQUASHFS_ZSTD=y
# CONFIG_BLK_DEV_LOOP is not set             # the boot hook mounts squashfs from the block device
CONFIG_OVERLAY_FS=y
CONFIG_TMPFS=y
CONFIG_TMPFS_XATTR=y
CONFIG_TMPFS_POSIX_ACL=y
CONFIG_DM_VERITY=y                            # verified root (50-hybrid.config:21 has =m)
# ---- network: one virtio-net, no other NIC drivers ----
CONFIG_VIRTIO_NET=y
# CONFIG_NET_VENDOR_INTEL is not set  # CONFIG_E1000 is not set  # CONFIG_E1000E is not set
# CONFIG_USB_NET_DRIVERS is not set  # CONFIG_USB_USBNET is not set
# CONFIG_TUN is not set                       # no VPN; Tor uses SOCKS/TransPort, no tun
# CONFIG_BRIDGE is not set                   # VETH stays =y for podman networking (30-required.config:4)
# ---- console and input ----
CONFIG_VIRTIO_CONSOLE=y                       # hvc0: logs and test harness (existing: final-hybrid.config:2682)
CONFIG_SERIAL_8250=y
CONFIG_SERIAL_8250_CONSOLE=y
CONFIG_SERIO_I8042=y                          # QEMU PS/2 keyboard and mouse: needed by VNC (vnc has no virtio-input in old clients); existing final-hybrid.config:2593
CONFIG_KEYBOARD_ATKBD=y
CONFIG_MOUSE_PS2=y
CONFIG_INPUT_EVDEV=y
CONFIG_INPUT_KEYBOARD=y
CONFIG_INPUT_MOUSE=y
CONFIG_VIRTIO_INPUT=y                         # virtio-keyboard/tablet-pci: absolute pointer without USB
# CONFIG_USB_SUPPORT is not set               # decision: no USB at all (see below)
# CONFIG_HID is not set                       # virtio-input does not need HID; unset only together with USB
# ---- display: framebuffer for VNC/SPICE, no GPU stack, no media ----
CONFIG_DRM=y
CONFIG_DRM_BOCHS=y                            # QEMU -vga std / bochs-display: KMS driver, fixes KI-LIVE-008's "no KMS driver" (docs/LIVE.md:100)
# CONFIG_DRM_VIRTIO_GPU is not set            # 2D only is enough; 3D/virgl is attack surface (README.md:44)
# CONFIG_DRM_QXL is not set  # CONFIG_DRM_CIRRUS_QEMU is not set  # CONFIG_DRM_AMDGPU is not set
# CONFIG_DRM_SIMPLEDRM is not set             # replace by bochs; keep =y only as fallback
CONFIG_DRM_FBDEV_EMULATION=y
CONFIG_FB=y
CONFIG_FRAMEBUFFER_CONSOLE=y
# CONFIG_AGP is not set  # CONFIG_VGA_SWITCHEROO is not set  # CONFIG_DRM_DISPLAY_DP_AUX_CEC is not set
# CONFIG_MEDIA_SUPPORT is not set  # CONFIG_MEDIA_CEC_SUPPORT is not set  # CONFIG_SND is not set  # CONFIG_SOUND is not set
# ---- entropy, clock, misc ----
CONFIG_HW_RANDOM=y
CONFIG_HW_RANDOM_VIRTIO=y                     # virtio-rng: the only good early entropy source in a guest
CONFIG_RTC_CLASS=y                            # manual time: set at boot from the host-provided RTC, no NTP
CONFIG_RTC_DRV_CMOS=y
CONFIG_PTP_1588_CLOCK_KVM=n                   # no host clock sync channel
CONFIG_VIRTIO_BALLOON=n                       # balloon lets the host read free-page hints: off (README.md:44)
CONFIG_VSOCKETS=n                             # see Clipboard (8): decide on vsock vs virtio-serial
CONFIG_VIRTIO_VSOCKETS=n
CONFIG_VIRTIO_CONSOLE=y                       # also carries the clipboard port (virtserialport), see 8
# CONFIG_ACPI_* power/thermal/battery/fan/video options are unset by a trimmed defconfig; keep ACPI=y, ACPI_BUTTON=y (poweroff from host)
# CONFIG_BT/WLAN/RFKILL/NFC/WWAN are already off in 10-remove.config:2-9
```

Notes: (a) `CONFIG_USB_SUPPORT` can go if the display is VNC/SPICE with virtio-input or PS/2; the SPICE `usb-tablet` and
`usb-redirect` are the only things that would need USB, and the existing `hardarch-vm` already refuses USB redirection for Linux/Tails
guests (usr/bin/hardarch-vm:16-17, `family linux/tails: virtio only, no USB`). Keep `USB_SUPPORT` only if the owner wants a
USB-tablet for pointer accuracy over VNC; virtio-input (`-device virtio-tablet-pci`) gives the same without USB. (b) Display: the
current kernel has no KMS driver for QEMU graphics and X runs on simpledrm over the firmware framebuffer (docs/LIVE.md:100-103);
with `-kernel` boot there is no firmware framebuffer, so `DRM_BOCHS` (or `DRM_SIMPLEDRM` with `-device ramfb`) is needed. "No video"
means no media/V4L/codecs/CEC, as stated; the DRM core stays. (c) The `apply.sh` verifier treats `=n` as a mismatch only if `.config`
has the symbol set, so write unsets in the `# CONFIG_X is not set` form (apply.sh:30-38).

### 2.3 CONFIG_MODULES off?

The current design keeps `CONFIG_MODULES=y` with `MODULE_SIG_FORCE` (final-hybrid.config:958,966; 20-hardening.config:10), LKRG as a
signed module (pkgbuilds/lkrg-linux-hardened-custom), and `late-lockdown` that loads the planned modules and then sets
`modules_disabled=1` (usr/lib/hardarch/late-lockdown:5-14). LKRG only exists as a loadable module (it needs the kernel build tree
and `p_lkrg_main.h` rejects `TRIM_UNUSED_KSYMS`, 20-hardening.config:65). Consequences:

| Option | Effect |
|---|---|
| `MODULES=n` | Removes the whole module loader, module signing, `modprobe`, `kernel.modprobe` tricks and the module-loading attack class (a root-less system has no one to load them anyway). Costs: **no LKRG** (the only available option is to carry LKRG as an in-tree patch, which upstream does not support), no `pkgbuilds/lkrg-*`, no `late-lockdown` ordering problem; some distro userspace expects `/lib/modules` (kmod, systemd-modules-load: harmless). Everything must be `=y`, which is fine because the guest hardware is fixed. |
| `MODULES=y`, all drivers built in, only LKRG (and optionally nf_tables family) as modules, `MODULE_SIG_FORCE`, `modules_disabled=1` right after LKRG loads | Keeps LKRG, keeps the existing signing/build pipeline, `kernel-hybrid` works unchanged. Module count 119 -> ~5. Residual risk: the module loader exists until `late-lockdown` runs; the policy `kernel_t`/`kmod_t` already restricts it. **Recommended.** |

LKRG value in a VM: it detects credential and kernel integrity tampering (pint/kint/pcfi, pkgbuilds/lkrg-linux-hardened-custom/01-lkrg.conf:4-16).
Tradeoffs: `msr_validate=0` is no longer necessary for a guest that does not run KVM (01-lkrg.conf:5-6) - re-enable and test; LKRG hooks
via kretprobes (need `KPROBES=y`, 20-hardening.config:25-27) and fails with ThinLTO (docs/CLANG-LKRG.md). Known defect: the comment at
the end of 01-lkrg.conf names `hardarch-lockdown.service`, the unit is `hardarch-late-lockdown.service`.

## 3. SELinux

### 3.1 Modules in `selinux/modules`

| Module | Verdict | What carries over |
|---|---|---|
| `hardarch_systemd.te` (75 lines) | KEEP | Gaps between refpolicy and systemd 262 (PSI watches, userdb varlink, credentials). Remove lines about `podman_t`, `policykit_t`, `systemd_machined_t`, `auditd_log_t` only when those packages go. |
| `hardarch_session.te` (11) | KEEP | Per-user dbus-broker needed for XFCE (hardarch_session.te:2-4). |
| `hardarch_desktop.te` (105) | KEEP/ADAPT | XFCE session of a `staff_u` user: staff_systemd_t, dconf, gvfs, bubblewrap loaders, xauth, DRI. Remove pipewire/wireplumber/pulseaudio rules (hardarch_desktop.te:72-80, the sound stack goes), `devicekit_disk_t`. |
| `hardarch_staff.te` (23) | KEEP/ADAPT | gpg/gpg-agent allowances for staff_t (KI-ST-006); needed by GPA. Re-derive after the role change. |
| `hardarch_auth.te` (12) | DROP | Fixes `updpwd_t` shadow rename; no passwords, no `passwd`. |
| `hardarch_podman.te` (37), `hardarch_podman.fc` | KEEP/ADAPT | Policy gaps of quadlet/crun/conmon/kmod/journal flush in an enforcing live boot (hardarch_podman.te:2-3). Needed for the Tox container. Remove `tetragon_t`, `iso9660_t` lines if those go. |
| `hardarch_containers.te/.fc` (28/13) | ADAPT | Monitoring state dirs and Alloy log reads (hardarch_containers.te:2-5). Replace by Tox container paths; keep the fixed-MCS-level trick (containers/.../`SecurityLabelLevel=s0:c905`, etc/containers/systemd/sing-box.container:20). |
| `hardarch_browser.te/.fc` (63) | ADAPT | Rules letting `container_t` reach an X socket and xauth cookie (hardarch_browser.te:2-6). Reused as a template for the Tox container and for a clipboard bridge; LibreWolf native needs its own `librewolf_t` (see 3.3). |
| `hardarch_noise.te` (28) | ADAPT | dontaudit/allow for known noise (hardarch_noise.te:2-6); re-measure, only keep entries that still occur. |
| `hardarch_libvirt.te/.fc` | DROP | |
| `hardarch_tetragon.te/.fc` (32/3) | DECIDE | Own domain for Tetragon (hardarch_tetragon.te:2-3); keep iff Tetragon stays. |
| `hardarch_sysadm.te/.fc` (165/10) | DROP, with caution | 165 lines of fixes for the admin role: mount, lvm, aide, chronyd, tmpfiles, gpg for sysadm (hardarch_sysadm.te:2-11). It also defines `hardarch_repo_t` (:147). Without an admin role none of it applies, but some of the permission fixes (systemd_tmpfiles, sysusers, udev) are actually needed by system domains: diff before deleting. |

Build: `pkgbuilds/selinux-hardarch-local` packages the modules (`selinux-hardarch-local-1.0-3`, docs/LIVE.md:88-89); `pkgbuilds/selinux-refpolicy-hardarch/config`
sets refpolicy options. Policy loading in the initramfs hook (docs/LIVE.md:62-83) stays.

### 3.2 No admin role at all

Today: the user is `staff_u`, `sudo` enters `sysadm_r` (README.md:21-22; etc/sudoers.d/10-hardarch:11-12), alerts are readable by `wheel`
(usr/bin/hardarch-alertd:90-93, hardarch-notify:2-3), `hardarch-status` needs `sysadm_r` (KI-012), the tests query AVC as `sysadm_t`
(test/rc/desktop-enforcing.sh:12-14), `tetra` needs `sysadm_t` (KI-FC-002), and the Tetragon/`systemd-run` workarounds assume root.
What has to change:

1. **No `sysadm_r` in the policy's role set for any user** and no `sudo`/`su`/`newgrp` binaries (remove packages `sudo`, `shadow` login parts;
   `su` is SUID-stripped already). Map `__default__` and `root` to `user_u` or a custom `archvm_u` with only `archvm_user_r`
   (`semanage login -m -s archvm_u __default__`; role `archvm_user_r`, type `archvm_user_t`, derived from `staff_t` minus `sysadm_r` transitions).
   Remove `sysadm_r` from `/etc/selinux/*/contexts/default_contexts` and `sysadm.te`, then run `seinfo --role`.
2. **Root exists only as PID 1 and system services.** "Ideally remove root": keep uid 0 (the kernel and systemd need it) but
   with `passwd -l root`, no login path (no getty on tty*, `systemd-logind` only for the display session), no `/etc/shadow` password for any
   user, `securetty` empty, sshd absent (it is absent: docs/LIVE.md:56-60 says sshd is not enabled; do not install it).
3. **Management without a shell**: needs `systemd-run`-free actions: the Tor switch menu and the panic button must call a *named* root-owned
   unit with a restricted D-Bus policy (a polkit rule keyed to the unit, `org.freedesktop.systemd1.manage-units` for `archvm-tor-switch.service`
   only) or a small socket-activated helper in its own domain `archvm_ctl_t` that accepts fixed verbs. This replaces `sudo -> browser-run` and
   `20-hardarch-panic` (etc/sudoers.d/). The helper is the only privileged entry point and must be tiny, written in a memory-safe language or
   in Python with `-I` like the existing tools (usr/bin/hardarch-alertd:1).
4. **Debug access** is the unsolved problem: a QEMU image with no root has no way to inspect AVCs. Provide it at *build time*: a `ISO_TEST=1`-like
   variant (docs/LIVE.md:17, installer/run-live-test.sh:3) that adds a serial `sysadm_r` console; never in the release image. Release builds
   compile out `sysadm_r`. `LIVE_DEBUG_DONTAUDIT=1` (docs/LIVE.md:85) stays a build option.
5. Tests, alerts, status tools must stop requiring `wheel`/`sysadm_t`: alerts readable by group `archvm-alerts`, owned by `archvm_alert_t`.

### 3.3 New domains archvm needs

| Domain | Purpose | Notes |
|---|---|---|
| `tor_t` (refpolicy has a `tor` module; verify it is built in `selinux-refpolicy-hardarch`) | Tor daemon | Own uid (like uid 960 for sing-box, hardarch.nft:55), only it may use the virtio-net link; `tor_port_t` for 9050/9040/5353; `/var/lib/tor` on tmpfs. |
| `archvm_ctl_t` | Tor switch/panic helper | Only transitions: start/stop/restart of `tor.service`, nft reload, poweroff. |
| `librewolf_t` (+ `librewolf_exec_t`) | LibreWolf browser | Native (no container) in its own domain with `execmem` allowed only for it via a type attribute, not a boolean (KI-KH-001 shows `container_t` and `virtd_t` have execmem unconditionally). Network: only connect to `tor_port_t` SOCKS and the DNS port. Files: `~/.librewolf` on tmpfs, download dir `~/Downloads` on tmpfs. OpenPaX needs `user.pax.flags=m` on the binary. |
| `electrum_t` | Electrum (Python/Qt) | Network only to Tor SOCKS (`--proxy socks5:127.0.0.1:9050`); may read the wallet directory. |
| `psiplus_t` | Psi+ XMPP | Same network rule; `.onion` XMPP servers are possible. |
| `gpa_t` (reuse `gpg_t`/`gpg_agent_t`, hardarch_staff.te) | GPA + gpg-agent | The user-domain gpg problem is documented in KI-ST-006. `pinentry` must be a separate type. |
| `monero_t` | Monero GUI/CLI (getmonero.org binary) | Static/bundled binary: label `monero_exec_t`; network only Tor; daemon `monerod` is heavy (100+ GB chain): remote node over Tor is the only realistic option in a RAM-only VM (see Conflicts). |
| `texteditor_t` (or reuse `staff_t`) | Mousepad/nano | `staff_t` is ok (docs/THREAT-MODEL.md:42). |
| `container_t` with fixed MCS category for Tox | Tox client in podman | Reuse `hardarch_browser.te` rules for X socket + xauth; network: `--network=none` plus a Unix socket to a Tor SOCKS bridge, or a `podman` net whose only route is Tor (see 5). |
| `archvm_clip_t` | Clipboard agent in the guest | Reads/writes the X selection (xclip is already installed, packages/desktop.txt:18) and the virtio-serial port `org.archvm.clip`; no network; `chr_file` access to one specific `/dev/vport*p*` labelled `archvm_clip_dev_t`. |
| `archvm_alert_t` | Alert daemon (see 6) | Reads journal/audit, writes `alerts.jsonl`; notification client talks to the user D-Bus session. |

## 4. hardened_malloc for the whole system

**What the repo knows.**
- Package: `pkgbuilds/hardened-malloc/PKGBUILD` builds GrapheneOS tag 14 (signature verified against an SSH allowed-signers file pinned by sha256,
  PKGBUILD:1-3,17-24), installs `libhardened_malloc.so` (default) and `libhardened_malloc-light.so` (:33-35). `world/patches/hardened-malloc.sh` removes
  upstream's `-march=native` so the build host CPU does not decide the ISA, and adds check() with 38 tests (docs/WORLD-BUILD.md:135,142).
- Use: `LD_PRELOAD=/usr/lib/libhardened_malloc.so` in `50-hardened-malloc.conf` drop-ins for auditd, NetworkManager, polkit, chronyd, udisks2, logind
  and the virt*d units (overlay/rootfs/usr/lib/systemd/system/*.service.d/50-hardened-malloc.conf). Check script: `test/rc/malloc-check.sh:1-8` (looks for
  `hardened_malloc` in `/proc/PID/maps`).
- The stated blocker for a global `/etc/ld.so.preload`: "breaks programs that run under RLIMIT_AS, e.g. the bubblewrap sandbox of the GTK image loaders,
  because hardened_malloc reserves a large address space at start" (each drop-in, lines 1-4; README.md:55). `vm.max_map_count = 1048576` is already set
  (etc/sysctl.d/90-hardarch.conf:26), which hardened_malloc requires. No KNOWN-ISSUES entry exists for it (grep: none).
- Nothing in the repo tests a program running with hardened_malloc in the desktop session: no `ld.so.preload` is shipped and the Live test does not set it.

**What blocks a global preload (analysis, partly from upstream behaviour, not tested here).**
1. `RLIMIT_AS`: the glycin/GTK image-loader sandbox and Chromium/Firefox-style sandboxes set an address-space limit; hardened_malloc's reserved ~256 GiB of
   PROT_NONE arenas exceed it. Affects: glycin (GTK4 apps, Nautilus, thumbnails), `systemd` services with `MemoryDenyWriteExecute`-style `LimitAS=`, Electron.
2. Statically linked binaries (Go: podman, Tor is C so fine, Tox container binary; Monero from getmonero.org ships glibc-linked `monerod` but is built with its own flags) ignore `LD_PRELOAD`; glibc-linked Go with cgo is fine.
3. PID 1 and early boot: `ld.so.preload` applies to `systemd` itself, `udevd`, `kmod`; hardened_malloc needs `/proc`/`vm.overcommit` conditions and a `getrandom()` early: it works from PID 1 on glibc but a failure to load the file prints an ld.so error for every exec (and `ld.so.preload` pointing to a missing file is fatal for SUID).
4. Interaction with OpenPaX/MPROTECT: hardened_malloc itself never needs W+X, so no conflict, but LibreWolf's JIT already needs `m` (kernel-hybrid/README.md:35-37).
5. glibc is built with our flags (x86-64-v3 + CET/SHSTK); the preload library has to be marked SHSTK too or glibc turns the shadow stack off for the whole process (docs/REPO.md:50-52): `world/patches/hardened-malloc.sh` + `tools/shstk-closure.py` must show 0 unmarked.
6. Memory: default variant is large per-process (guard slabs, quarantine): on a 4-6 GB guest running XFCE, LibreWolf and Electrum expect +10-20 % RSS (estimate; use the `light` variant for desktop/browser processes if a gap appears).

**Proposal.**
- Ship `/etc/ld.so.preload` containing `/usr/lib/libhardened_malloc.so` in the base image from the first build, and fix the RLIMIT_AS case at its source:
  run the glycin loader sandbox with a raised/removed `RLIMIT_AS` (glycin allows a configurable limit: patch `world/patches/glycin.sh`, which exists, or set it in the bwrap wrapper), instead of excluding the whole system.
- Keep `libhardened_malloc-light.so` as the fallback for individual units: use drop-in `Environment=LD_PRELOAD=` override (no-op: empty string disables the preload for that exec only if the preload file is not global; with a global file use a dedicated `LD_AUDIT`-free approach: build the exception as a per-binary `ld.so.preload`-bypass wrapper) - so the exception list must be written down; target: zero exceptions.
- Extend `test/rc/malloc-check.sh` from "units with a drop-in" to *every* long-running process: iterate over `/proc/*/maps` and report processes without `hardened_malloc` (static binaries listed in an allow-list). Make it a failing check in the live test (see 7).
- Bring-up order: (1) enable on the base image without desktop and run the 38 check() tests plus the live test; (2) add XFCE; (3) the apps one by one with an `LD_PRELOAD` smoke test: LibreWolf (watch `mmap` failures: `vm.max_map_count`), Electrum, Psi+, GPA, Monero; (4) the Tox container image carries its own copy (a container has its own libc: set `ld.so.preload` inside the Containerfile).
- Record each program that needs the `light` variant or a hole as a `KI-` entry (project rule, REQUIREMENTS.md:61).

## 5. Containers

**How it works today.**
- Images are built on the build host by `containers/build.sh` from verified upstream releases (sha256 / minisign) and saved as OCI archives
  (containers/build.sh:7-36); LibreWolf by `containers/librewolf/build.sh` from Debian stable-slim pinned by digest and the signed LibreWolf apt repo
  (containers/librewolf/build.sh:4-9,20-24). The build checks that the PaX flag is present in the saved layers (build.sh:25-31).
- `rootfs/build-rootfs.sh` preloads them into a read-only containers/storage tree packed as `usr/share/hardarch/containers.sfs`, mounted by
  `var-lib-hardarch-imagestore.mount` and given to podman as `additionalimagestores` (docs/LIVE.md:21-26; etc/containers/storage.conf.d/50-hardarch-imagestore.conf).
  The writable graph root is a tmpfs, 3 G in live (docs/LIVE.md:41-43). `hardarch-images.service` is skipped.
- Defaults: `/etc/containers/containers.conf.d/90-hardarch.conf`: `userns=auto`, private namespaces, `pids_limit=2048`, journald logs, crun, nftables firewall, default capabilities trimmed (:1-12).
- Services are quadlets in `etc/containers/systemd/*.container`: fixed uid, `DropCapability=all`, `NoNewPrivileges`, `ReadOnly`, fixed MCS level (etc/containers/systemd/sing-box.container:16-30).
- The browser is not a quadlet: `hardarch-browser` starts a Xephyr and calls `sudo -> usr/lib/hardarch/browser-run`, which runs `podman run --rm --userns=auto --cap-drop=all --read-only
  --network podman --dns 10.88.0.1 -v X11 socket -v xauth cookie ...` with a per-user MCS level `s0:c600+uid%100,c700+...` (usr/lib/hardarch/browser-run:20-29).
- SELinux rules for this are in `hardarch_podman.te`, `hardarch_browser.te`, `hardarch_containers.te` (3.1). Known: rootful podman in enforcing fails in `sysadm_t` (KI-RC4-001); KI-RC2-001 (profile cannot be loaded) is open.

**Tox client container: needs and design.**
- Display: Tox clients with a GUI (qTox, or toxic for a TUI) need X11 (Wayland only if the desktop is Wayland; archvm uses XFCE = X11). Reuse the Xephyr pattern
  of `hardarch-browser`: a nested X server per start, the container receives only that socket and a private xauth copy
  (usr/lib/hardarch/browser-run:11-19). A TUI client (toxic) in an `xfce4-terminal`-free `podman run -it` removes the X problem entirely; recommend it as the first step.
- Network "only through Tor": do not give the container a real network. Options: (a) `--network=none` and bind-mount the Tor SOCKS Unix socket
  (`SocksPort unix:/run/tor/socks.sock`) plus `torsocks`/proxychains inside the image - Tox over TCP relays and bootstrap nodes works through SOCKS; UDP does not exist in Tor, so
  Tox must run with `udp_enabled=false` and TCP relays only (a conflict with Tox's normal DHT behaviour, see Conflicts); (b) a podman network with a single route to a `TransPort` of Tor and nft rules
  that drop everything else from that bridge (the existing `podman*`/`virbr*` forward rules in hardarch.nft:35-45 are the model). (a) has no firewall dependency and is the safer default.
- Storage: profile on tmpfs (`--tmpfs /home/tox`) so nothing persists, or one explicit bind-mounted export directory for a profile the owner wants to keep (owner decision).
- Image supply: build `localhost/archvm-tox` in the build pipeline (container build by digest, `qtox`/`toxic` from a signed release or the Arch package from the snapshot), preload it as above.
- Hardening flags to keep: `--cap-drop=all`, `--read-only`, `--security-opt no-new-privileges`, `--pids-limit`, `--memory`, fixed MCS level (browser-run:20-27).
- No root: quadlet **system** units run as root's podman (rootful); with "no root" the cleaner design is a rootless Tox container started from a systemd *user* unit of the session user. This repo only has rootful quadlets, so rootless podman under `archvm_user_t` is **untested here**: it needs `newuidmap/newgidmap` (file capabilities, SUID is stripped, docs/THREAT-MODEL.md:48), `kernel.unprivileged_userns_clone=1` (already set, etc/sysctl.d/90-hardarch.conf:15) and a policy that grants `user_namespace:create` to the user domain - which hardarch deliberately denies to `staff_t` (etc/sysctl.d/90-hardarch.conf:10-13, KI-KH-002). Realistic choice: rootful quadlet unit run by systemd (root PID 1 starts it; no human root), exactly the current model.
- LibreWolf: the owner lists it as a plain application. A native build under `librewolf_t` is lighter on RAM (no Debian layer, ~600 MB image) but loses the container boundary; keep the existing container design if RAM allows, since the container is the strongest isolation hardarch has (docs/THREAT-MODEL.md:41). Tor Browser-like fingerprint hardening is not part of hardarch: `containers/librewolf/librewolf.overrides.cfg` is the place to add `network.proxy.socks_remote_dns=true`, `.onion` rules, WebRTC off, and no DoH/DNS over anything but the proxy.

## 6. Alerts

**Existing sources** (all feed `alerts.jsonl`):
- `hardarch-alertd` (python, 98 lines): follows `journalctl -f -o json` and matches regexes: LKRG ALERT/FATAL/BLOCK/DYING (critical), SELinux `avc: denied` (medium), kernel UBSAN/KFENCE/BUG/Oops/
  page_table_check/GPF/list_del corruption (critical), auth failures, `kill switch OFF`, `KILL SWITCH:`/`PANIC BUTTON`/`KILL-EGRESS DROP`/`KILL-FW GUEST-LEAK` (critical), `CVE check: N vulnerable` (high)
  (usr/bin/hardarch-alertd:15-23). Audit keys mapped to severity (:11-13). Tetragon JSON events for policies named `hardarch-*` (:63-84). Writes root:wheel 0640 to `/var/log/hardarch/alerts.jsonl`, dedups per minute (:25-36,89-93).
- `hardarch-notify`: tails the feed and calls `notify-send` for non-info alerts, members of wheel only (usr/bin/hardarch-notify:1-26); autostarted by `etc/xdg/autostart/hardarch-notify.desktop`.
- Tetragon policies: 25 files in etc/tetragon/tetragon.tp.d, e.g. exec from writable dirs, fileless exec, credential files, QEMU/daemons no-exec, ptrace/modules, reverse shell, userns, setuid-root/bit,
  persistence/tamper writes, process memory, secret reads, module load, mount/namespace ops, BPF load/attach, memfd create, net tools, listen interpreters, exploit primitives (76), system writes (90).
  Pitfalls recorded: one invalid policy stops Tetragon entirely (KI-DET-007), memfd exec is not matched (KI-DET-002), python network clients get killed (KI-ST-012), exec from /home etc. gives EPERM (KI-ST-009), 5x fsync cost (KI-ST-010).
- auditd: 58 rules, immutable (`-e 2`) (etc/audit/rules.d/10-hardarch.rules, 99-hardarch-final.rules; KI-ST-008).
- LKRG: `lkrg.log_level=3` plus journal (pkgbuilds/lkrg-linux-hardened-custom/01-lkrg.conf:17-19).
- CVE: `hardarch-cve-check.service` runs `arch-audit` online and logs "CVE check: N vulnerable" (usr/lib/systemd/system/hardarch-cve-check.service:9); probably never works on the laptop (KI-CVE-001); `tools/cve/` scans the Arch tracker and Debian on the build host.
- Sigma/Loki: `hardarch-ruler-bridge` pulls firing Loki rules into the same feed (usr/bin/hardarch-ruler-bridge:1-9); with Loki gone it has no input.

**Lightweight archvm alerting once Grafana/Loki/Prometheus/Alloy/Suricata/ruler-bridge are dropped.**
1. Keep `hardarch-alertd` + `hardarch-notify` as they are; remove the `CVE check` and `kill switch OFF` rules, add Tor rules (`tor[...]: Bootstrapped`, `[warn] ... clock`, `circuit` failures), and clipboard-agent events. Move the file to a 4 MB tmpfs (`/run/archvm/alerts.jsonl`).
2. Exploitation attempts: Tetragon is the only component that can SIGKILL on a policy match and has the policy library already written. Costs: needs eBPF (`BPF_SYSCALL`, `BPF_LSM`, BTF: 20-hardening.config:20-24), a Go binary with no SHSTK mark (KI-004), RAM ~100-200 MB (estimate; log tmpfs 128 M, docs/LIVE.md:42), and a bigger LKRG/Tetragon interaction surface. Recommendation: keep a **small** set (10-exec-from-writable, 11-fileless-exec, 40-ptrace-modules, 50-reverse-shell (fix KI-ST-012 first), 60-userns, 70-bpf-load, 90-system-writes, 76-lib-exploit-primitives) instead of 25 files + libs, and delete the template generator. The alternative without Tetragon: auditd rules only + SELinux AVC + LKRG: lighter, but no kill action and no fileless-exec detection.
3. AVC as exploitation signal: in a root-less system any AVC for an application domain (`librewolf_t`, `electrum_t` ...) is high-value. Keep the AVC regex but raise severity for denials of `execmem`/`execstack`/`ptrace`/`sys_module`/`bpf` classes; dedupe by (scontext, tcontext, class).
4. Leaks: nft `log prefix "KILL-OUT DROP: "` + `KILL-OUT DNS DROP` (hardarch.nft:70-72) are already parsed by alertd's network rule (usr/bin/hardarch-alertd:24); add a one-shot self-test at boot that tries a direct TCP connect as a non-Tor uid and expects the drop log (test, see 7).
5. Vulnerabilities: no pacman in the image means no online check. Do it at **build time**: `tools/cve/scan_arch_tracker.py` against the package list of the image, result embedded as `/usr/share/archvm/cve-report.json`, and the alert daemon emits one `info`/`high` alert at boot if the report is older than N days (clock set by hand) or has open issues. Also keep `checksec`/`kernel-hardening-checker` as build gates (docs/TESTPLAN.md:549).
6. Desktop: notifications through `xfce4-notifyd` (packages/desktop.txt:15) are already the UI; add a panel plugin (genmon) that shows the count of unacknowledged critical alerts and a log viewer window on click. No Grafana needed (`hardarch-dashboard` is Grafana: drop).
7. Persistence of alerts: none (RAM). Optionally push alerts out through the clipboard/serial channel to the host (virtio-serial `org.archvm.alerts`, one way) so the host side can keep them after a crash; the owner decides, as it creates a guest-to-host data path.

## 7. Tests

Harness today: QEMU/KVM scripts that boot ISOs, drive menus with monitor key events, read the serial console, and take screendumps.

| File | What it does | archvm |
|---|---|---|
| `installer/run-live-test.sh` (76 lines) | Boots the ISO through its real boot loader (BIOS syslinux/UEFI GRUB), picks a menu entry, waits for LightDM autologin, logs in on the serial console as `live`/`live`, runs checks, saves screenshots and a report (installer/run-live-test.sh:1-24) | ADAPT: skip menu/loader (direct `-kernel/-initrd/-append`), keep the monitor + serial socket structure (`-monitor unix:`, `-chardev socket ... -serial`), the `-device virtio-net`, `-vga std`, and the screendump helper. Remove `live`/`live` login: the serial port needs a *test-only* build with a debug shell (3.2). |
| `test/live-full-test.sh` (186 lines) | In-guest max test, writes `/var/log/livetest`, powers off (test/live-full-test.sh:1-25) | ADAPT: keep the structure (smoke, gui, containers, logs); remove libvirt/images/hmon checks (waits for 7 hardarch images, :19-22). |
| `test/rc/desktop-enforcing.sh` (202 lines) | Boot, unlock LUKS on serial, log in on LightDM with key events, assert Enforcing, xfwm4/panel/xfdesktop/xfconfd/Thunar alive, no failed user units, AVC list/count (queried as `sysadm_t`), clean poweroff within 180 s (test/rc/desktop-enforcing.sh:2-17) | KEEP idea, ADAPT: no LUKS, no installed disk, no `sysadm_t` (AVC query via test-build serial console), assert Nautilus/Whisker instead of Thunar, assert `pipewire` rows removed, add the "no AVC for X-session core" rule (:14-15). |
| `test/rc/malloc-check.sh` | hardened_malloc mapped in listed units | KEEP/EXTEND to every process (4). |
| `test/rc/{smokeprep.sh,run-smoke.sh,qkkprep.sh,update-check.sh}`, `test/smoke-binaries.sh` (244) | Binary smoke test, pacman -Qkk list, update check | `smoke-binaries.sh`: ADAPT (list shrinks to installed apps). `update-check.sh`: DROP. `qkkprep.sh`: KEEP as the build-time SUID/mode audit. |
| `test/detect-selftest.sh` (134) | Harmless attacker simulations, each must raise its alert in `alerts.jsonl`; exit 1 if undetected (test/detect-selftest.sh:1-8) | KEEP: the matrix is the best regression test for the alert chain; drop Sigma/Loki rows, add Tor leak-test and clipboard rows. |
| `test/fullcheck/g01..g14` (functional groups, `lib.sh`, `run-all.sh`) | PASS/FAIL/SKIP per group (test/fullcheck/README.md:1-12) | ADAPT: keep g01 core, g03 users (new: no root login, no sudo), g04 systemd, g07 net (Tor + kill switch), g10 security, g11 containers (Tox), g13 gui (screendump markers); drop g05 storage, g09 pacman, g12 virt, g14 lang. |
| `test/mk-testimg.sh`, `mk-sysimg.sh`, `run-sysimg.sh`, `run-test.sh`, `sysimg-selftest` | Disk images of the installed system | DROP (no disk). `sysimg-selftest` content (kernel/self-protection report) can be reused as an in-guest `selftest` printed on the serial console. |
| `test/fuzz/`, `test/stress/` | libFuzzer-style targets and stress VM harness (vmctl, vmsh) | KEEP as optional; `vmsh.py` is a useful serial driver. |

Rule from the project: every defect found by a test becomes a `fix(...)` commit or a KNOWN-ISSUES entry; new tests must fail on old code.
Needed new tests: no-root (no uid 0 login possible, `su`/`sudo` absent), Tor-only egress (nft counters, DNS leak: resolve a name with the Tor stack down and expect failure),
`.onion` resolution, global hardened_malloc, clipboard channel (guest-to-host and back, size limit, no leak while locked), and a *time* test (clock manually set, Tor starts).

## 8. Host side

`usr/bin/hardarch-vm` (286 lines) is a libvirt wrapper that renders a domain XML from profiles (debian, ubuntu, alma, tails, win10, win11) and
runs `virsh` (usr/bin/hardarch-vm:1-35). Reusable parts:
- **Display switch**: `hardarch-vm display NAME spice|vnc`: SPICE on a unix socket or VNC with `<listen type='socket'/>` (usr/bin/hardarch-vm:104-119, 244-247). Default SPICE without agent;
  VNC on a unix socket means no TCP exposure; connect with `remote-viewer spice+unix://...` or a VNC client that supports unix sockets (socat bridge).
- **Clipboard**: `hardarch-vm clipboard NAME on|off` is the stock SPICE agent clipboard: adds a `spicevmc` channel `com.redhat.spice.0` and `<clipboard copypaste='yes'/>` (lines 108-119); default off. For archvm this is wrong: it runs a large agent (spice-vdagent, GTK) in the guest and
  shares *continuously* with the host. The requirement is "a separate custom channel, convenient". The repo already has a seed: `hardarch-vm push/pull` over scp ("host initiates", `~/Quarantine/NAME/`, lines 12-13) and an nft rule for host-to-guest ssh (`vmclip`, etc/nftables.d/hardarch.nft:61-62); `vmclip` itself is not in the tree (grep: only the nft comment) - check the owner's laptop.
- **Sandbox properties to copy**: q35, sVirt (own MCS category per VM), seccomp-sandboxed QEMU, no balloon/USB/shared folders/agent, 2D-only virtio-gpu, isolated NAT network (README.md:42-47; usr/bin/hardarch-vm:16-20). CPU: `host-passthrough` or EPYC-Rome-v4 with selected mitigation features (hardarch-vm:50-56); the image is built for x86-64-v3 so `-cpu host` is required (docs/LIVE.md:98-100).
- Not reusable: Windows/Hyper-V enlightenments, swtpm, UEFI/Secure Boot, qcow2 disk, virbr1 NAT.

**Proposed launcher** (`tools/archvm-run`, runs on the hardarch host or any Linux host, plain QEMU, no libvirt needed):
```
qemu-system-x86_64 -enable-kvm -machine q35,accel=kvm -cpu host -m 4096 -smp 2 -nodefaults -no-user-config \
  -kernel vmlinuz -initrd initramfs.img -append "$(cat cmdline)" \
  -drive if=none,id=sq,file=rootfs.sfs,format=raw,readonly=on -device virtio-blk-pci,drive=sq \
  -device virtio-rng-pci -device virtio-net-pci,netdev=n0 -netdev user,id=n0,restrict=on,... \
  -device VGA,vgamem_mb=16 \
  -spice unix=on,addr=/run/user/$UID/archvm/spice.sock,disable-ticketing=on,image-compression=off,streaming-video=off,gl=off \
  -device virtio-serial-pci -chardev socket,id=clip,path=/run/user/$UID/archvm/clip.sock,server=on,wait=off \
  -device virtserialport,chardev=clip,name=org.archvm.clip \
  -device virtio-keyboard-pci -device virtio-tablet-pci -sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny \
  -display none -monitor none -serial none
```
- Network: the guest sees one NIC. Choices: `-netdev user,restrict=on` plus guestfwd to nothing means no egress at all; for Tor the guest needs the Internet through the host.
  Because the owner wants a kill switch **inside** the guest, give the NIC normal NAT and let the guest nft allow only the Tor uid out. The host adds its own nft rule that allows the VM only
  to Tor entry points would be the strongest, but needs directory/bridge IPs: leave as an option.
- Clipboard: virtio-serial port `org.archvm.clip` on a unix socket; the guest agent (`archvm_clip_t`) bridges X selections <-> port; the host side is a small script with `xclip`/`wl-clipboard`
  and a confirmation: copy host->guest by an explicit hotkey, guest->host by a "send to host" panel button and a notify showing the first 80 chars; size cap 64 KiB; text only (no MIME, no files);
  one direction at a time; queue cleared on lock. This is **separate** from SPICE's `vdagent` clipboard (kept off) and keeps working over VNC, which has no clipboard channel worth trusting.
  Reuse the sandbox flags and `-chardev` layout from `hardarch-vm` plus `hardarch-notify` for the guest-side confirmation.
- VNC alternative: `-vnc unix:/run/user/$UID/archvm/vnc.sock` (no password over unix socket; file mode 0600).
- Time: `-rtc base=utc,clock=host` is the default and sets the guest clock from the host at start; the requirement "no time sync, set by hand" is still met because the guest does not sync after boot. For Tor, wrong time fails the consensus check, so provide an in-guest "set time" dialog (a panel plugin calling the `archvm_ctl_t` helper) and refuse to start Tor until the date is plausible. Document that `-rtc base=` leaks the host's real time zone/offset only if the guest asks for it.
- Process model: one QEMU process per archvm, `-name archvm,process=archvm`, own SELinux type on the host (copy the libvirt `svirt_t` pattern: selinux/modules/hardarch_libvirt.te), no libvirt required.

## 9. Rough size (estimate, not measured)

| Item | Estimate | Basis |
|---|---|---|
| hardarch rootfs today | about 2-2.5 GB uncompressed, 586 packages | docs/LIVETEST-2026-11-29.md:4 (586 packages), live RAM 1.4 GB + 2.2 GB page cache (docs/LIVE.md:92-94) |
| archvm rootfs (XFCE, Tor, LibreWolf, Electrum, Psi+, GPA, Monero, Tox container, no libvirt/qemu/mon/LUKS/audio/video codecs) | 1.6-2.2 GB uncompressed; squashfs xz/zstd 0.7-1.0 GB | drop `qemu`, `libvirt`, `mesa` video, codecs, Grafana images (docs/MONITORING.md:7-14 image list, ~1.2 GB) and add LibreWolf ~0.35 GB, Electrum/Qt/Python ~0.3 GB, Monero ~0.15 GB (2 binaries), Tox image ~0.15 GB |
| initramfs + kernel (QEMU-only, modules ~5) | 25-35 MB initramfs, 12-16 MB kernel | the stock hardarch kernel has 119 modules (final-hybrid.config) |
| ISO / image file to ship | about 1.0 GB | squashfs + kernel + initrd; no ISO is needed for a `-kernel` boot |
| RAM, idle desktop with Tor, no browser | 1.0-1.3 GB used + page cache of the squashfs (it is read into RAM on use) | hardarch Live idle 1.4 GB with monitoring (docs/LIVE.md:92); monitoring stack removed (-1.5 GB limits in MONITORING.md table) |
| RAM, working set (LibreWolf, Electrum, Psi+, Tox) | 3-4 GB; give the guest 4 GB minimum, 6 GB comfortable; the tmpfs upper layer is a limit, not an allocation (docs/LIVE.md:42,92-94) | hardarch's own measure "4 GB minimum, 6 GB comfortable" (docs/LIVE.md:93-95) |
| Guest vCPU | 2 | |

The Monero blockchain cannot live in RAM; see Conflicts.

## Conflicts and risks

1. **No root vs how hardarch is built.** hardarch's admin path (sudo to `sysadm_r`, wheel-only alerts, `hardarch-status`, `tetra`, AVC queries in tests, rootful podman launched by sudo, browser launcher) assumes a root shell (3.2). Removing it needs a replacement for every one of these (a tiny control helper) and a *test-only* build variant with a debug console. Without that, enforcing-mode defects (KI-LIVE-008/-009, KI-FC-010) cannot be debugged in a release image.
2. **LKRG needs modules.** `CONFIG_MODULES=n` kills LKRG (2.3). The recommendation (modules on, only LKRG, then `modules_disabled`) contradicts "remove every module" only in letter.
3. **A guest is not a host.** hardarch config is AMD-specific: `KVM_AMD`, `AMD_IOMMU`, `amd_pstate`, `amd_iommu=force_isolation`, `kvm-amd.nested=0` (usr/lib/hardarch/cmdline:1), `HYPERVISOR_GUEST` is *off* (10-remove.config:55), LKRG MSR validation is disabled for KVM (01-lkrg.conf:5-6), `random.trust_cpu=off random.trust_bootloader=off` (cmdline:1) - in a VM with `-kernel` and no virtio-rng the kernel would stall on entropy; require `virtio-rng` and assert it in the launcher.
4. **The image is built for x86-64-v3 and CET/SHSTK.** The host must provide AVX2 and, for shadow stacks, CET in the *guest CPU model*; `-cpu host` only (docs/LIVE.md:98-100); the build server cannot verify SHSTK (KI-002), and on a hypervisor the guest may see no CET at all, so SHSTK protection of archvm is unverified until tested on the target host.
5. **No time synchronisation vs Tor.** Tor refuses to bootstrap when the clock is hours off; the owner sets time by hand. A manual clock plus RTC-from-host default is workable, but an accurate clock is also a fingerprint and a risk of leaking host time. Needs a documented flow (8).
6. **hardened_malloc globally** conflicts with the stated blocker (RLIMIT_AS in glycin/bubblewrap) and with static binaries; no test exists today for a global preload (4). Treat as the first technical spike.
7. **Tox needs UDP.** Tox normally uses UDP for DHT and hole punching; Tor carries only TCP. A Tox client must run TCP-relay-only mode, which is slower and relies on relay nodes; this is not a configuration hardarch has tested.
8. **Monero through Tor in RAM.** The chain does not fit in RAM; only a remote node over Tor (or a pruned chain on a host-provided virtio disk, which breaks "amnesic") works. Sync via a remote node through Tor is slow and leaks which transactions the wallet scans to the node operator unless a trusted node is used.
9. **Clipboard is a guest-host data path.** The requirement for a "convenient" clipboard conflicts with an amnesic hardened guest: whatever carries text can carry exploits (SPICE's QUIC decoder CVE-2020-14355 is in hardarch's own threat model, docs/THREAT-MODEL.md:28). Make it explicit, text only, size-capped, confirmed, and off while the screen is locked.
10. **Tetragon, Go binaries and SHSTK.** The strongest exploit alert/kill component is unmarked for shadow stacks and expensive (KI-004, KI-ST-010) and one bad policy stops it entirely (KI-DET-007). If kept, validate every policy on build.
11. **Update model.** With a RAM-only image there is no `hardarch-update`; every vulnerability fix means a new image. The frozen snapshot is already older than several CVE fixes (KI-CVE-002). A release cadence and an automatic build-time CVE gate are needed.
12. **LibreWolf container vs native.** The Debian container holds the browser; a native package has no pinned source in this repo (LibreWolf is outside Arch's repos: the pipeline would need an AUR-style PKGBUILD with source verification). Decision needed. KI-RC2-001 (the container browser showing "profile cannot be loaded") is unresolved.
13. **GPL-3 and Tails.** Reusing Tails ideas is fine; anything copied (Tor Browser prefs, onion-grater filters, `tails-unsafe-browser`, htpdate...) must live in a separate GPL-3 directory (REQUIREMENTS.md:62-63).
14. **Display without a firmware framebuffer.** `docs/LIVE.md:100-103` relies on simpledrm over a firmware framebuffer and notes the BIOS Live entries needed `vga=0x318` (KI-LIVE-006). A direct `-kernel` boot does not have the firmware framebuffer: `DRM_BOCHS` is mandatory (2.2).
15. **Enforcing-mode XFCE defects** (no panel/wallpaper: KI-LIVE-008) were open in Live and will block the first archvm boot; solve before adding features.

## Defects and outdated lines noticed in hardarch (not fixed)

- `pkgbuilds/lkrg-linux-hardened-custom/01-lkrg.conf:21` names `hardarch-lockdown.service`; the unit is `hardarch-late-lockdown.service` (overlay/rootfs/usr/lib/systemd/system/hardarch-late-lockdown.service).
- `README.md:29` says sound is removed from the kernel, but `packages/desktop.txt:36-41` still installs PipeWire, WirePlumber, pavucontrol and the PulseAudio plugin (RC2), and `docs/KNOWN-ISSUES.md` (KI-FC-012) still says "no sound server in the image"; `test/rc/desktop-enforcing.sh:7-8` tests `pactl info`. Kernel has no SND (`10-remove.config:9-10`), so the userspace sound stack cannot work.
- `README.md:44` ("No sound, USB, shared folders or guest agent") and `usr/bin/hardarch-vm:16-17` ("no SPICE agent/clipboard") are true only with the defaults; `hardarch-vm clipboard on` enables the agent (usr/bin/hardarch-vm:108-119). Consistent, but the docstring should say "off by default".
- `etc/nftables.d/hardarch.nft:61-62` allows host -> guest ssh "(vmclip)" but `vmclip` is not in the repository (grep finds only this comment).
- `docs/THREAT-MODEL.md:49` mentions KFENCE in the kernel-exploit row while the hybrid kernel has it off (KI-KH-003 documents this; the threat model was not updated).
- `kconfig/10-remove.config` unsets `CONFIG_SECURITY_IPE` while `kconfig/50-hybrid.config` sets it: the override works only because the hybrid fragment is merged last (kconfig/apply.sh:12-13, 24-31); the release fragment and the hybrid fragment disagree silently.
