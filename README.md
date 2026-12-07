# arch-linux

A hardened Arch Linux build for one specific laptop: an offline ISO with a TUI installer.

The system itself is a KVM host. Tails, Debian, Ubuntu and AlmaLinux run in QEMU VMs, and the LibreWolf browser runs in a podman container. The network reaches the outside only through a sing-box tunnel.

Goals: a minimal attack surface, several layers of attack prevention, and detection with alerts on the machine itself, while all the software that is needed keeps working.

> Status: **work in progress**. What is done and what is tested: see [Status](#status).

---

## Architecture

```
USB stick (unencrypted)             NVMe (looks like random data)
┌─────────────────────────┐        ┌──────────────────────────────────┐
│ GRUB (i386-pc / x86_64-efi)│      │ LUKS2 with no header on the disk  │
│ /boot: kernel, initramfs │ ─────► │  argon2id, aes-xts-512 / serpent  │
│ LUKS2 detached header    │        │  (dm-integrity optional)          │
│ AIDE baseline            │        │  └─ ext4 (single volume)          │
└─────────────────────────┘        └──────────────────────────────────┘
```

**Layers of protection:**

1. **Kernel `linux-hardened-custom`.** linux-hardened 7.3.x with its own config: 118 modules instead of the stock 6268.
   - The config is trimmed to the modules of one machine (`kconfig/laptop-lsmod.txt`); on other hardware the system may not boot.
   - Removed: Wi-Fi, Bluetooth, sound, webcam, FireWire, Thunderbolt, NFC, IR, SMB, NFS, unneeded filesystems and protocols, 32-bit emulation, io_uring, kexec, hibernation and suspend, KSM, vhost.
   - Enabled: lockdown=integrity, mandatory module signatures (SHA-512, a new key for every build) and `SCHED_CORE`.
   - Memory protections: init_on_alloc/free, KSTACK_ERASE, PAGE_TABLE_CHECK, `zero_call_used_regs`.
   - The Clang variant adds `RANDSTRUCT_FULL`, kCFI and ThinLTO.
2. **LSM stack** `landlock,lockdown,yama,integrity,selinux,bpf`.
   - SELinux (refpolicy) in enforcing mode. The user logs in as `staff_u`; `sudo` switches to `sysadm_r`.
   - SELinux can be toggled: `setenforce 0/1`, and `selinux=0` at boot.
3. **LKRG.** Checks kernel integrity (panic on violation), process credentials and pCFI (kills the offender) and usermode helpers. The MSR check is off because a KVM host changes MSRs itself.
4. **Module loading is locked after boot.** `hardarch-late-lockdown.service` loads the needed modules in advance, then sets `kernel.modules_disabled=1` and `lkrg.block_modules=1`.
5. **sysctl and cmdline.** Tuned both for protection and for speed: zram, dm-crypt write parameters, network. See `overlay/rootfs/etc/sysctl.d/90-hardarch.conf` and `overlay/rootfs/usr/lib/hardarch/cmdline`.
6. **Detection and alerts (local only).**
   - Sensors: auditd (rules immutable until reboot, `-e 2`), Tetragon (eBPF, enforcement through BPF-LSM), AIDE, `pacman -Qkk` package checks on a timer, the LKRG log, SELinux denials (AVC), nft drops, faillock.
   - Alerts arrive as XFCE notifications; `hardarch-status` shows a summary.
7. **Virtual machines.**
   - Minimal devices: q35 + SeaBIOS, 2D-only virtio-gpu, SPICE over a unix socket without the agent.
   - No sound, USB, shared folders or guest agent.
   - Every VM runs in its own sVirt domain with its own MCS category, QEMU in a seccomp sandbox, no vhost.
   - libvirt is built minimal.
   - Network: NAT with port isolation; VMs cannot see the host; the only way out is the sing-box tunnel.
8. **Browser.** LibreWolf in rootful podman: `container_t` with its own MCS category, `--userns=auto`, no capabilities, no GPU, a separate Xephyr X server for every start.

## Prior work this builds on

| Source | What is used |
|---|---|
| linux-hardened (Daniel Micay, Levente Polyak) | kernel base |
| GrapheneOS hardened_malloc | allocator for system daemons (NetworkManager, chronyd, polkit, udisks2, auditd, libvirt, logind) through `LD_PRELOAD` in their units. Not global: a global `ld.so.preload` breaks the sandbox of the GTK image loaders (bwrap under `RLIMIT_AS`). Built from a signed tag |
| Kicksecure security-misc | sysctl and boot parameter values, the permission-hardener approach. No files are copied: the project is AGPL-3+ |
| a13xp0p0v kernel-hardening-checker | checks of kconfig, cmdline and sysctl; results in `reports/` |
| Openwall | LKRG, passwdqc (pam_passwdqc, pwqcheck), yescrypt |
| ComplianceAsCode RHEL 9 STIG | checklist for `hardarch-audit`. Items that contradict the owner's decisions are marked as exceptions |

Per-component threat model and the rules that follow from it: [docs/THREAT-MODEL.md](docs/THREAT-MODEL.md).

Building from our own signed repository (no core/extra) and manual updates: [docs/REPO.md](docs/REPO.md), [docs/UPDATES.md](docs/UPDATES.md).

## Decisions and trade-offs

| Decision | Why |
|---|---|
| lockdown=**integrity**, not confidentiality | In confidentiality mode eBPF cannot read kernel memory, and Tetragon and bpftrace stop working |
| `ptrace_scope=2`, not 3 | strace must work as root |
| IPv6 is in the kernel but disabled with `ipv6.disable=1` | nftables `inet` tables (netavark, sing-box) need `CONFIG_IPV6` |
| `SECURITY_SELINUX_DEVELOP=y`, `BOOTPARAM=y` | Requirement: SELinux must be possible to switch off and on |
| No GRUB password | Owner's decision. Nothing gets past the LUKS password anyway |
| Login password from 4 characters, strict check for LUKS | Login is limited by faillock. LUKS can be brute-forced offline, so it gets stricter rules |
| Unencrypted /boot on the USB stick | Owner's decision. AIDE catches a swapped stick at boot; in the UEFI variant our own Secure Boot keys prevent it |
| SMT kept | `SCHED_CORE` keeps vCPUs of different VMs off the same physical core |
| No TRIM on LUKS | Otherwise discards reveal which blocks are in use, and the detached header loses its point |
| No vhost-net | Guest packets are handled by sandboxed QEMU, not by the host kernel |
| No BBR | Owner's decision. CUBIC + fq_codel |
| `unprivileged_userns_clone=1`, but restricted by SELinux | Otherwise the GTK image loader sandbox (glycin in bubblewrap) does not work and GTK crashes on every icon. Only bubblewrap, podman and systemd may create user namespaces (the `user_namespace` class in the policy). The protection relies on enforcing mode |
| No `TRIM_UNUSED_KSYMS` | LKRG does not build with it (`#error` in its sources); it needs all kernel symbols |
| GCC variant without RANDSTRUCT | `DEBUG_INFO_BTF` is incompatible with the GCC randstruct plugin, and Tetragon does not work without BTF. Clang has no such conflict |
| Browser in a container, not in a VM | Owner's decision. The container shares the kernel with the host. Without unprivileged userns, Firefox's built-in sandbox relies on seccomp only |
| No USBGuard | Owner's decision |
| QEMU built for x86 only | Owner's decision: the guests are x86_64. Arch builds every architecture (84 packages, ~2 h on the build host); `world/patches/qemu.sh` keeps i386 + x86_64 (one package, `qemu-system-x86`, as in Arch), 56 packages, 15 min |

## Repository layout

```
Makefile                      build tool (make help)
kconfig/
  laptop-lsmod.txt            laptop modules + extra ones that are needed (base for localmodconfig)
  10-remove.config            what is removed from the kernel
  20-hardening.config         what is enabled for protection
  30-required.config          what KVM, podman, LUKS and the hardware need
  40-clang.config             Clang only: RANDSTRUCT_FULL, kCFI, ThinLTO
  apply.sh                    builds .config and verifies every value from the fragments
  generated/final-*.config    resulting configs (kept in git to see the diff)
pkgbuilds/
  linux-hardened-custom/      kernel PKGBUILD (based on Arch linux-hardened, without docs and rust)
  lkrg-linux-hardened-custom/ LKRG, module signed with the kernel build key; policy 01-lkrg.conf
  hardarch-config/            package with the system settings from overlay/rootfs
  ...                         other own packages (SELinux, aide, passwdqc, hardened-malloc, tetragon, libvirt, ...)
overlay/rootfs/               files that go into the system (sysctl, modprobe, cmdline, units)
containers/                   monitoring images, LibreWolf
selinux/                      build of the archlinuxhardened/selinux packages (no GUI, sandbox, cron) + own policy modules
world/                        world rebuild: container, makepkg flags, per-package patches
rootfs/, installer/           system image, TUI installer, live layer, ISO
conf/makepkg-hardening.conf   extra flags for our packages
test/                         test images, QEMU boot with self-checks, fuzz/stress/perf suites
tools/                        build containers, world/own/repo builds, status overview
docs/                         design notes, test plan, known issues
reports/                      test reports (kept in git)
```

The repository lives in `/opt/arch-linux`; the build work area is `/srv/hardarch` (mounted into the containers as `/build`). `make sync` copies the repository files into the work area; the build targets do it themselves.

**Not stored in git:** sources (`src/`), built packages, images, logs. Neither are the **module signing key and the randstruct seed**: they exist only in the build tree on the build host.

## Local monitoring (Grafana + Loki + Alloy + Prometheus + node-exporter + Suricata)

The whole stack is **local only**: nothing listens on external addresses, and Grafana has no TCP port at all (unix socket `/run/hardarch-mon/grafana.sock`, group `hmon-view`). Every component is a podman container (quadlet `hardarch-*.container`) with `DropCapability=all`, `ReadOnly`, `NoNewPrivileges`, a fixed uid in 900–909 and a memory limit. The images are shipped in the ISO as OCI archives and loaded on first boot (`hardarch-images.service`). nftables (`hardarch-mon.nft`) lets uids 900–909 go nowhere but `lo`.

| Component | What it does | Address |
|---|---|---|
| Loki | keeps logs for 30 days | 127.0.0.1:3100 |
| Prometheus | metrics for 30 days | 127.0.0.1:9090 |
| node-exporter | host metrics | 127.0.0.1:9100 |
| Alloy | reads the journal, audit, Tetragon, alertd, BPF inventory, Suricata, sudo and ships them to Loki | 127.0.0.1:12345 |
| Suricata | IDS (alerts only) on tun0 and the uplink interface | `/var/log/suricata/eve.json` |
| Grafana | dashboards "hardarch: alerts / Tetragon / BPF / auditd / Suricata / node" | unix socket |

`hardarch-dashboard` opens Grafana: it starts a "TCP → unix socket" proxy on 127.0.0.1 that only processes of your uid can use, and a browser. It needs the `hmon-view` group (the installer adds the user to it). Details, Suricata interface setup and what still needs SELinux policy: [docs/MONITORING.md](docs/MONITORING.md).

## Build

You need a build host: Linux with podman, QEMU and KVM. Currently Ubuntu 24.04, Xeon E-2236, 31 GB RAM. Containers are limited to 12 GB and 10 CPUs so that the other services on the host are not disturbed.

Paths are hard-coded: the repository must be in `/opt/arch-linux`, the work area is `/srv/hardarch` (some scripts accept `HARDARCH_WORK`, `HARDARCH_KEYDIR`, `W=`, `WT=`). Everything runs as root.

Full release build order (how RC1 was built):

```sh
cd /opt/arch-linux
make help                  # list of targets
make containers            # build containers (hardarch-builder etc.)
make sources               # linux-hardened sources with PGP verification
make kernel                # kconfig + kernel (VARIANT=gcc|clang)
make lkrg                  # LKRG for this kernel, signed with this kernel build's key
# world: rebuild every Arch pkgbase of the image with our flags, ~19.5 h on 10 CPUs
#   snapshot + PKGBUILDs + run: docs/WORLD-BUILD.md (tools/world-*.sh)
tools/own-build.sh         # our packages (pkgbuilds/, SELinux) with the same flags
tools/repo-build.sh        # signed hardarch repository; the key is created on the first run
make sync
podman exec hardarch-builder /build/rootfs/build-rootfs.sh --repo hardarch   # system image from our repo only
podman exec hardarch-builder /build/installer/build-iso.sh --repo hardarch   # live layer, initramfs, ISO
# tests: installer/run-install-report.sh, test/run-sysimg.sh, test/rc/, docs/TESTPLAN.md
make status                # state overview
```

What is not in git and is recreated when building on a new host:

- **The Arch snapshot** for world (`/srv/hardarch/world/snap`, 3.5 GB, taken 2026-11-28 13:39 UTC from a live mirror). A new snapshot brings new package versions, and some patches in `world/patches/` may no longer apply. To stay close to the original snapshot, take the databases from the Arch Linux Archive for 2026-11-28 or 2026-11-29 (`archive.archlinux.org/repos/2026/11/28/`); the archive does not guarantee an exact match with the 13:39 UTC snapshot.
- **Keys**: the kernel module signing key and the RANDSTRUCT seed (generated by the kernel build), the repository key (`private/repo-key`, created by `tools/repo-build.sh`). A new repository key means a new `keys/hardarch-repo.asc`.
- **Sources, packages, images** (`/src`, `/pkgs`, `/repo`, `/iso`, `/vm`): downloaded and built again.

A from-scratch build on a clean host from a fresh clone in one go has not been tested: the release was built step by step on one build host.

Every change is a separate commit that explains what was done and why.

## Updates

Owner's decision: updates are manual only. The laptop has a single repository, the local signed `hardarch`, with no Arch mirrors and no network. New versions are built on the build host and carried over with `hardarch-update`. Details: [docs/UPDATES.md](docs/UPDATES.md), [docs/REPO.md](docs/REPO.md).

## Status

**RC1** (2026-11-29, [report](reports/20261129T1148Z-release-candidate.md)): ISO built, repository of 1182 packages with 0 missing. Legacy and UEFI installs with LKRG, the TUI, the system image test and the smoke tests passed.

**RC2** (2026-11-30, merged into `main`): repo, rootfs and ISO built; Legacy and UEFI installs; the desktop session checks in Enforcing passed on Legacy (UEFI: all but the pactl check, a harness bug fixed afterwards). Two results of these runs were not real: "0 AVC" (the query never ran) and "0 failed units" (counted as `staff_t`, which does not see every unit). The Legacy first boot also had no running container. All three were found with RC3 (see its report). Not run yet: live enforcing, detect, smoke.

**RC3** (2026-12-06, [report](reports/20261207T0110Z-release-candidate-rc3.md)): RC2 plus qemu 11.1.4 (x86 targets only), expat 2.11.0, xz 5.8.5, openssl-3 3.5.10, shadow 4.20.4 and libvirt 12.10.0. The CVE scan's "older than the fix" rows drop from 111 to 93, with no CISA KEV hits. Legacy and UEFI installs have 0 failed units. The desktop in Enforcing passes, now with a working AVC query (KI-RC3-003 lists the denials; none breaks the session). The fixed tests found two image defects that RC2 already had: in some boots no container starts (fixed in bac03b3), and dnscrypt-proxy cannot write its logs (fixed in 5a38af1). Both fixes take effect only with the next build. Known issues: [docs/KNOWN-ISSUES.md](docs/KNOWN-ISSUES.md).

**RC4** (2026-12-07, [report](reports/20261207T0845Z-release-candidate-rc4.md)): RC3 plus the fixes its tests found (containers at boot, dnscrypt-proxy logs) and the owner's changes. Live has no password prompt: the user `live` (password `live`) is logged in through the greeter. The BIOS Live entries carry `vga=0x318`: in QEMU, Live of RC2 stopped at the console. The installer takes any LUKS passphrase (a weak one gets a warning) and any user password; RC1-RC3 died at the end of the install on a user password such as `1234`. Live of the release ISO in QEMU (BIOS and UEFI) ends in the XFCE desktop in Enforcing with 0 failed units and all six containers. Legacy and UEFI installs (UEFI with LUKS passphrase and user password `1234`) pass every desktop check, including the new container checks.

**Hybrid kernel** (experimental, 2026-12-07, [report](reports/20261207T1430Z-hybrid-kernel.md)): the release kernel plus SLAB_VIRTUAL, OpenPaX (enforced for every binary) and IPE, built with `make hybrid` ([kernel-hybrid/README.md](kernel-hybrid/README.md)). In a full image of the release package set, Live (BIOS and UEFI), the Legacy and UEFI installs and the desktop test in Enforcing pass. Only LibreWolf needed an exception, `user.pax.flags=m` in its image. It is not part of a release.

- [x] Build environment (containers, QEMU)
- [x] Kernel config: fragments + verification
- [x] Kernel (GCC) built, BTF present
- [x] LKRG built and signed
- [x] Kernel + LKRG boot in QEMU/KVM. Checked: lockdown=integrity, LSM stack, LKRG with our policy, `modules_disabled=1`, loading a new module is blocked, IPv6 off (`reports/`)
- [x] World: all 494 pkgbases rebuilt with our flags (0 fallback, 0 failed), SHSTK marking check
- [x] SELinux packages and the refpolicy policy for staff_u, sVirt, container_t
- [x] Clang kernel (kCFI + RANDSTRUCT + ThinLTO): experimental; the release uses the GCC kernel + LKRG ([docs/CLANG-LKRG.md](docs/CLANG-LKRG.md))
- [x] libvirt with SELinux, minimal driver set
- [x] Rootfs: XFCE (minimal, Arc-Dark + Papirus-Dark), LightDM, NetworkManager, nftables, sing-box, dnscrypt-proxy, chrony NTS
- [x] Monitoring: auditd, Tetragon, AIDE, alerts, `hardarch-status`
- [x] Local Grafana/Loki/Alloy/Prometheus/Suricata stack
- [ ] VM profiles (`hardarch-vm`), LibreWolf container (in Enforcing its container does not start: KI-RC4-001; LibreWolf cannot load its profile: KI-RC2-001), `vmclip`
- [x] TUI installer (disk, cipher, password, user, hostname, RU/EN, time zone; Legacy/UEFI)
- [x] ISO (archiso), install test in QEMU (Legacy + UEFI); live mode ([docs/LIVE.md](docs/LIVE.md))
- [ ] Still to run: detect, smoke; evaluate the fullcheck logs (live enforcing: done with RC4, QEMU BIOS + UEFI)
- [x] RC4: the fixes found by the RC3 tests (5a38af1, bac03b3), Live without a password prompt, any installer password; release tests passed

## License

The code and documentation written for this project are under the [MIT License](LICENSE).

Third-party parts keep their own licenses:

- kernel config and patches, LKRG, SELinux refpolicy-based packages and policy modules: GPL-2.0-only;
- PKGBUILDs derived from Arch Linux packaging: the license of the original PKGBUILD (Arch packaging is 0BSD); the packaged software keeps its upstream license (see `license=` in each PKGBUILD);
- Tetragon library policies: Apache-2.0; Sigma rules: Detection Rule License 1.1. Details and license texts: `overlay/rootfs/usr/share/doc/hardarch/detection/`.

## Donate

Support this project with Monero (XMR):

```
4BEb8AUfSwQbGaHSVnBn2sMkFsYvrA6Eq4UyEf3JtcEZJd9eSm96YiZZwMWunKq6fUZSuAomwY4P835ybppBxi3NRY2ncMY
```
