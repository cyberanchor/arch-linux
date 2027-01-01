# archvm: final plan (2026-12-21)

archvm is an amnesic, RAM-only live OS that runs only as a QEMU/KVM guest under stock, unpatched QEMU, routes everything
through Tor, and carries a fixed set of applications (LibreWolf, Electrum, Monero, Psi+, a Tox client, GPA, a text editor). It is a
fork of hardarch on the branch `archvm`.

Documents, in the order they were written:
- [REQUIREMENTS.md](REQUIREMENTS.md): the owner's request.
- [RESEARCH-TAILS.md](RESEARCH-TAILS.md), [RESEARCH-HARDARCH.md](RESEARCH-HARDARCH.md),
  [RESEARCH-APPS-NET.md](RESEARCH-APPS-NET.md): three research reports.
- [RESEARCH-TOX.md](RESEARCH-TOX.md): the owner's qTox container setup on Tails, checked against the qTox source.
- [ROADMAP-DRAFT.md](ROADMAP-DRAFT.md): the merged draft with the decision table D-01..D-35, requirement coverage, phases
  P0-P13, the test plan and 27 risks.
- This file: the review of the draft and the plan that is implemented. **Where this file and the draft differ, this file
  wins.**

## 0. Owner answers of 2026-12-21

These answers come after the review below. Where an answer and a correction differ, the answer wins.

**A1. Kernel and protections stay as in hardarch; heavy parts go.**
The guest uses the hardarch kernel package as it is: same config, LKRG, module signing, `modules_disabled=1` after boot,
SELinux enforcing. The QEMU-only kernel of P1 (`kconfig/15-qemu-guest.config`) is postponed and is built only if the owner
asks for it.

Dropped because they load a small VM:
- Tetragon and its policies;
- AIDE;
- the `bpf-inventory` and `cve-check` timers;
- the 30-second poll of `nft-guard`;
- the monitoring stack;
- auditd: journald reads the kernel audit stream itself.

Alerts stay event-driven (C7).

**A2. IPv6.** The hardarch kernel keeps `CONFIG_IPV6=y`, so C6 changes:
- the guest command line gets `ipv6.disable=1`;
- the kill switch is a `table inet` with an explicit drop of everything IPv6.

**A3. LibreWolf with onion support, an IronFox-style hardening menu, and own patches.**
1. Tor and `.onion`. LibreWolf sends hostnames to its own SOCKS5 listener (9150). In version 161 the locked
   Proxy policy sets `network.proxy.socks5_remote_dns=true` for SOCKS5 and `network.proxy.socks_remote_dns=true`
   for SOCKS4. Keep local DNS disabled, DNS over HTTPS off and `network.dns.blockDotOnion=true` for the local
   resolver. The candidate settings passed pre-build tests. See the [hardening checklist](BROWSER-HARDENING.md)
   for the remaining package and guest tests (KI-AV-027) and the proposed JS and Wasm controls.
2. The menu has three entries: Hardened, Hardened with WebAssembly on, and Strict. Each starts a separate temporary
   profile on the shared desktop (no Xephyr since 2026-12-22: the owner wants one clipboard; KI-AV-029). All three lock the JS compilation tiers, WebGL, WebRTC and HTTP/3
   off. WebAssembly is a switch (owner, 2026-12-22): off in Hardened and Strict, on only in its own entry. Strict also
   disables page JavaScript. See [the candidate report](../../reports/20261222T1444Z-archvm-browser-candidate.md).
   Phoenix (and so IronFox's preference set) is GPL-3.0-or-later and IronFox's scripts are AGPL-3.0, so this MIT
   repository takes ideas from them, not their files; only IronFox patches whose header says MPL-2.0 or Apache-2.0 may
   be used as files, with that header. Phoenix enables DNS over HTTPS (`network.trr.mode` 3, Quad9), which suits a
   clearnet browser and not Tor-only archvm. The exact lists are worked out in P7.
3. The world pipeline patches the existing Arch PKGBUILD. It adds distinct onion error messages (KI-AV-026). No
   per-site SOCKS credentials (owner, 2026-12-22): C8 stays a documented limit, as O3 already says. The JIT backend
   stays in the build, because the WebAssembly switch needs it; the JIT tiers are off by locked preferences.

**A4. Monero comes from the official Arch packages** `monero` and `monero-gui`. C4 promised a check against the upstream
`hashes.txt`. That was a mistake: `hashes.txt` lists the upstream release binaries, and a package built from source can
never match it. The check is dropped.

**A5. The host runs plain stock QEMU: no patches, no libvirt, no host hardening.** This supersedes C2.
The project ships `tools/archvm-run`, a launcher that builds a conservative QEMU command line:
- KVM, q35, `-nodefaults`;
- virtio devices only, no USB, no audio;
- `-sandbox on,...` when the QEMU build supports it;
- networking through passt when it is installed, otherwise QEMU user networking;
- display through GTK, or VNC on a unix socket;
- the clipboard virtio-serial port;
- an optional `filter-dump` pcap for the leak check.

The README states the consequence: a guest-to-host escape lands in the host account that runs QEMU. The launcher
therefore recommends a separate host account.

**A6. A bidirectional clipboard over our own channel.**
The channel is a virtio-serial port. spice-vdagent and qemu-vdagent are not used, because they parse guest data inside
QEMU.

Owner decision of 2026-12-23: no spice-vdagent and no qemu-guest-agent in the guest, now or later. A6 stays: `archvm-clip`
is the only host channel. Window resizing therefore has no agent; see KI-AV-061 for the design without one.

One static Go program, `archvm-clip`, runs in host mode and in guest mode:
- text syncs in both directions while a panel toggle is on;
- files are sent explicitly, by an action on either side;
- the size cap is large enough for a Tox backup in base64;
- every transfer shows a notification.

This replaces the recommendations of O9 and O10.

**A7. Time is set by hand, with no sync.** At boot a dialog shows the clock taken from the QEMU RTC and lets the user
correct it. Tor starts only after the user confirms. A polkit rule lets the session user set the time and nothing else.

**A8. The release keeps a terminal (xfce4-terminal) and the OpenSSH client.** This changes O11.
- SSH goes through Tor. `/etc/ssh/ssh_config` sets `ProxyCommand nc -X 5 -x 127.0.0.1:<ssh SocksPort> %h %p`
  (openbsd-netcat), so host names, `.onion` and IP literals all work.
- `known_hosts` and keys are lost at shutdown; they are imported through the file channel.
- With a shell the user can run any binary in the image. That makes IPE (P10: only binaries from the signed squashfs
  run) and `noexec` on `/home` and `/tmp` more important.

**A9. Tox.** The owner's container design is studied in [RESEARCH-TOX.md](RESEARCH-TOX.md). The recommendation of O1 is
confirmed, with the changes listed there:
- the container has `--network none` and reaches Tor through a unix SocksPort;
- `container_t` labelling;
- podman's default seccomp profile plus the owner's extra denials;
- an own Xephyr display;
- backups stay compatible with the owner's 7z+base64 format.

**A10. Kernel: the hybrid kernel, not the release kernel.**
In hardarch, OpenPaX (MPROTECT, RANDMMAP, `user.pax.flags`), SLAB_VIRTUAL and IPE with dm-verity are only in the hybrid
kernel (`kernel-hybrid/README.md`). The RC4 release kernel does not have them. The hybrid kernel passed the full-system test
of 2026-12-07. Its open questions (amdgpu DMA, suspend, hibernate) do not exist in a QEMU guest. archvm uses the guest
variant of the hybrid kernel and matching LKRG (`--repo archvm-archvm`). This moves the OpenPaX and IPE part of P10 forward:
- OpenPaX applies from the first boot, so every program is tested under it in P7;
- the exceptions that remain are expected: LibreWolf `m` (JIT), and probably Electrum's Python and Monero GUI's QML,
  which are to be checked;
- the IPE policy for the squashfs stays in P10.

KFENCE is off in this kernel, because SLAB_VIRTUAL needs that.

*P1 update (KI-AV-007).* The guest variant supersedes the original A1/A10 assumption that the laptop kernel
could drive the planned virtio devices. `tools/archvm-kernel.sh` applies `kconfig/60-archvm-guest.config` after
the hybrid fragments. It builds the guest drivers into the kernel, drops laptop devices and builds LKRG separately.
`tools/repo-build.sh --target archvm` selects the resulting pair from `pkgs/archvm` by default.
The [P1 test](../../reports/20261221T1905Z-archvm-kernel-boot.md) used a temporary initramfs.
P2 must verify a real zstd SquashFS mount and the guest SELinux labels with the rebuilt kernel.

*P2 update (2026-12-22).* The first bootable base of RC1 exists: `vmimage/build-vmimage.sh` and `vmimage/build-iso.sh` (`make vmiso
FLAVOUR=release|debug REPO=archvm-archvm`) make a BIOS+UEFI ISO per flavour. The initramfs hook `vmimage/initcpio/hooks/archvm_live` finds the ISO,
copies the squashfs into a size-capped tmpfs, releases the medium, loads the SELinux policy and mounts an overlay with a tmpfs upper layer. The guest
kernel got ATA/AHCI, sr and iso9660 for that (KI-AV-030). The system boots Enforcing to graphical.target; the medium can be ejected; nothing
touches a disk. See [the boot report](../../reports/20261222T1925Z-archvm-iso-boot.md) and KI-AV-030 to 036.

**A11. Addressing: DHCP.** Both host backends of A5 (passt and QEMU user networking) hand out an address by DHCP, so the
guest uses NetworkManager with DHCP and no static profile. The static profile of ROADMAP-DRAFT.md is dropped
(KI-AV-015).

**A12. LibreWolf runs on hardened_malloc and has no ffmpeg (owner, 2026-12-22).** `world/patches/librewolf.sh` builds
it with `--disable-jemalloc`, so the browser uses the preloaded hardened_malloc instead of mozjemalloc, and its launcher
sets `LD_PRELOAD` as well. The `ffmpeg` dependency is dropped, and `media.ffmpeg.enabled` is false. Firefox's
bundled decoders stay: VP8, VP9, AV1, Opus, Vorbis, FLAC, MP3. H.264 and HEVC do not play. AAC is still reported
as supported by the built browser (KI-AV-018). This closes KI-AV-018 at the package level. The A3 candidate is tracked separately.

**A13. hardened_malloc system-wide (owner, 2026-12-22).** RC1 loads it for every dynamically linked process through
`/etc/ld.so.preload`, and `vm.max_map_count = 1048576` comes from hardarch. Later releases link it in with linker flags
instead of the preload. Known gaps:
- static binaries do not get it;
- Python's own small-object allocator bypasses it unless `PYTHONMALLOC=malloc` is set;
- programs that set `RLIMIT_AS` cannot start with it, because it reserves about 12 TiB of address space. glycin is
  such a program, and `world/patches/glycin.sh` fixes it (test/archvm-glycin-preload.sh).

**A14. Unprivileged user namespaces are on (owner, 2026-12-22, KI-AV-033).** `kernel.unprivileged_userns_clone = 1` in archvm only
(`overlay-archvm/rootfs/etc/sysctl.d/99-archvm-userns.conf`; hardarch and `main` are unchanged). bubblewrap, and with it glycin for
every GTK image and icon load, needs it. The owner accepts the wider kernel attack surface. SELinux still decides who may create a
namespace: only `user_t` and `user_bubblewrap_t` get `user_namespace create` from `selinux/modules/archvm_user.te`.

Still open, and built as recommended unless the owner objects:
- O4: Monero CLI first;
- O6: Thunar instead of Nautilus;
- O7: the no-root model, which now includes a terminal.

## 1. Review of the draft: corrections

Each correction says what was wrong, what was checked, and what the plan does instead.

**C1. The network model of D-01 contradicted itself.**
The draft rejected all direct TCP from applications *and* kept `AutomapHostsOnResolve` for system-wide `.onion`
resolution. Automap answers a DNS query with a virtual address; a program that then connects to that address needs
TransPort, which the draft turned off. With the draft's rules, system-wide resolution would hand out addresses that cannot
be reached, and the requirement "every domain of the whole system resolves through Tor" would not be met.

The plan uses three layers:
- Programs that know SOCKS use their own SocksPort, with stream isolation and their own SELinux port type: LibreWolf,
  Electrum, Monero, Psi+, Tox, dirmngr.
- System DNS goes to Tor's DNSPort with `AutomapHostsOnResolve 1` and `AutomapHostsSuffixes .`. The tor manual says the `.`
  suffix "is equivalent to all addresses" (checked in `doc/man/tor.1.txt`, 2026-12-21). Every name, `.onion` included, then
  resolves to an address in `VirtualAddrNetworkIPv4` (10.192.0.0/10), and no real DNS answer ever reaches the guest.
- nftables NAT redirects TCP to 10.192.0.0/10 only, from non-tor UIDs, to TransPort (`IsolateDestAddr`). A separate
  TransPort per UID is optional. Everything else is dropped and logged as `ARCHVM-KS-*`: TCP to real IPs, UDP, ICMP, and
  anything that is not from the `tor` user.

So a name always works through Tor, while a hard-coded IP fails closed and raises an alert. Failing loudly on IP literals
was the point of the "reject" side of D-01.

**C2. The plain QEMU launcher (D-05) gave up the host's protection against guest escapes.** *Superseded by A5: the
owner runs stock QEMU without libvirt.*
A guest-to-host escape of the HostFall class (reviewed on 2026-12-18) would land in the user's own session (`staff_t`),
with the user's files and keys, instead of an sVirt domain. The draft called the host SELinux type "optional".

The plan uses libvirt on the host. The existing `hardarch-vm` gets an `archvm` profile:
- direct kernel boot (`<kernel>`, `<initrd>`, `<cmdline>`);
- a virtio-serial `<channel type='unix'>` for the clipboard and file channel;
- `<memoryBacking><locked/>` (virtqemud does the mlock, so the user's RLIMIT_MEMLOCK does not need raising);
- SPICE without agent or VNC on a unix socket;
- the existing `hardarch-nat` network.

This keeps sVirt MCS, the QEMU seccomp sandbox and Tetragon `qemu-no-exec`. A plain QEMU launcher with `filter-dump` pcap
exists only for the test harness on the build server. In production, leak monitoring on the host uses nft counters on the
VM's bridge, plus an on-demand capture with sudo.

**C3. X11 shared one display between the wallets and the network-facing programs.**
Under X11 any client can read the keystrokes and the screen of every other client. A compromised browser, Psi+ or Tox
could read a wallet password or a seed typed into Electrum or Monero; the draft only "accepted and documented" this (risk
27). The owner wants XFCE, and xfwm4 is X11-only, so Wayland is not an option here.

The plan runs each program that handles untrusted network content (LibreWolf, Psi+, the Tox client) in its own nested X
server (Xephyr). hardarch already does this for `hardarch-browser`. Electrum, Monero, GPA and the editor stay on the main
display.

**C4. Most of the applications are official Arch packages; the draft planned tarballs and venvs.**
Checked on archlinux.org on 2026-12-21:
- in `extra`: `librewolf` 162.0.1, `electrum` 4.8.3, `monero` and `monero-gui` 0.18.5.4, `torsocks`,
  `xfce4-whiskermenu-plugin`, `xfce4-genmon-plugin`, `xorg-server-xephyr`;
- not official: `qtox`, `gpa`, `psi-plus`, `lyrebird`/`obfs4proxy`.

The plan:
- Official packages are rebuilt by the existing world pipeline with the project's flags and signed into the project's
  repository, like every other package.
- qTox (TokTok), GPA (gnupg.org, signed tarball), Psi+ (pinned commit, `CHAT_TYPE=basic`, so no WebEngine) and lyrebird
  get own PKGBUILDs in `pkgbuilds/`.
- LibreWolf therefore runs natively in `librewolf_t` inside its own Xephyr (C3). This replaces the Debian container image
  and its open KI-RC2-001.
- Monero: the Arch package builds the same upstream source (A4; the `hashes.txt` check planned here does not apply to a
  source build and is dropped).

**C5. Branch strategy: do not delete shared infrastructure.**
The draft's phase 0 deleted or rewrote directories that `main` keeps changing (`kconfig/`, `world/`, `selinux/`,
`pkgbuilds/`, `tools/`). Every hardarch fix would then hit modify/delete conflicts, and archvm would fall behind on kernel
and QEMU security fixes.

The plan:
- `main` is merged into `archvm` regularly.
- archvm adds its own files instead of editing shared ones: `kconfig/15-qemu-guest.config`, `packages/archvm-*.txt`,
  `overlay-archvm/`, `selinux/modules/archvm_*.te`, `tools/archvm-*`, a `Makefile` target `vmimage`.
- The README is replaced.
- Hardarch parts that archvm does not use are left out of the archvm build rather than deleted.

**C6. IPv6: compile it out and use `table ip`.** *Superseded by A2: the hardarch kernel is kept, so `ipv6.disable=1`
and `table inet`.*
`NF_TABLES_INET` depends on `IPV6` (checked in `net/netfilter/Kconfig`). So "IPv6 compiled out" and "nft inet" cannot both
hold. The plan sets `CONFIG_IPV6=n`, so the guest has no IPv6 stack at all, and writes the kill switch as `table ip` rules.
This settles the draft's risk 9.

**C7. Alerts run as a system service, not as the user.**
The draft's user-level `archvm-alertd` would need read access to the system journal and the audit records. The plan:
- `archvm-alertd` is a system service: user `archvm-mon`, its own SELinux domain, read-only journal access.
- It hands sanitised one-line events to a per-session notifier over a socket.
- The desktop user gets no journal access.

**C8. LibreWolf has no per-site circuit isolation.** *Kept as a documented limit (owner, 2026-12-22; O3).*
Tor Browser keeps sites on separate circuits through per-site SOCKS credentials, which is its own patch. LibreWolf sends
every site through one SOCKS class, so an exit relay can link the sites of a session. This goes into the README next to
the fingerprint caveat and is part of owner decision O3.

**C9. No screen lock inside the guest.**
There is no user password and no setuid `unix_chkpwd`, so a lock screen would protect nothing; the host's lock covers the
VM window. The draft's "clipboard disabled while locked" is dropped.

Without a SPICE agent the display does not resize itself. The panel gets a resolution switcher with fixed modes (bochs DRM
supports them).

**C10. The debug flavour must be unmistakable.**
It differs from a release image in four ways: a different image name, a boot banner, a separate signing key, and a
warning from the launcher. A debug image must never verify as a release.

**C11. Expected hardened_malloc exceptions.**
- Monero's release binaries are static; Go binaries (lyrebird) use their own allocator. A global preload cannot reach
  them, so they are listed as exceptions, not as failures.
- LibreWolf uses mozjemalloc.
- The real blockers stay those of D-06: RLIMIT_AS in glycin/bwrap, PID 1, early boot.

**C12. hardarch defects found by the reports.**
Fixed on `main`:
- 06bc865: garbled comment in `hardarch_browser.te`;
- 92f2f5d: unit name in `01-lkrg.conf`;
- e82e811: `vmclip` comment in `hardarch.nft`;
- ae74902: KI-FC-015, the kernel has no sound but PipeWire is installed.

Not defects:
- `light-locker` is a design choice;
- the desktop list excludes only gvfs backends, as its header says;
- THREAT-MODEL describes the release kernel, which has KFENCE;
- the IPE override is intentional (`50-hybrid.config` is applied last);
- the `hardarch-vm` usage text already says the clipboard is off by default.

## 2. Decisions for the owner

The recommendation is what gets built if the owner agrees.

Status after the answers of section 0: O1 decided (A9); O2 decided (A1); O3 decided (A3); O5 decided (A4); O8 decided
(A7); O9 and O10 decided (A6); O11 changed (A8). O4, O6 and O7 are built as recommended unless the owner objects.

| # | Question | Recommendation | Draft ref |
|---|---|---|---|
| O1 | Tox client: podman container as asked, or SELinux domain only | Rootful podman system unit started by systemd (no human root, no rootless podman, no setuid helpers), `--network=none` + a unix SocksPort, own Xephyr | D-02, D-13 |
| O2 | Kernel modules: none at all, or LKRG kept | Keep LKRG: about 5 signed modules, then `modules_disabled=1` | D-07 |
| O3 | Browser: LibreWolf as asked, or Tor Browser | LibreWolf as asked, with JIT off and the README stating the limits (fingerprint, no per-site circuits). Tor Browser can be added later as a second browser | D-15, C8 |
| O4 | Monero: CLI first or GUI | Both packaged; CLI with an onion remote node first. GUI with `QV4_FORCE_INTERPRETER=1` so it needs no OpenPaX exception, tested in phase 7 | D-17 |
| O5 | Monero source | Arch package rebuilt from the same upstream source, plus a check of upstream `hashes.txt` signed by binaryFate | C4 |
| O6 | File manager | Thunar instead of Nautilus. Nautilus brings gvfs, localsearch, tinysparql and GTK4/libadwaita into an otherwise small image | D-20 |
| O7 | What "no root" means | No login or escalation path to UID 0 for the user. Root locked, no su/sudo/pkexec, no setuid, confined `archvm_u` without `sysadm_r`. UID 0 stays only for PID 1 and some daemons. A separate debug flavour has a serial admin console | D-21, C10 |
| O8 | Clock | No time daemon. The guest starts with the host's UTC clock (`-rtc base=utc`); a "confirm time" step gates Tor; the Tor error message names the clock first | D-22 |
| O9 | Clipboard | Explicit one-shot actions in both directions, text only, size cap, confirmation on the host. No automatic sync | D-23 |
| O10 | Wallet files and keys | A second explicit channel for files (import/export), same design as the clipboard; nothing persists in the guest | D-24 |
| O11 | Terminal in the release image | None ("deny access to utilities"); the debug flavour has one | D-31 |

## 3. Phases

The phases of ROADMAP-DRAFT.md section 4 apply, with these changes. Exit criteria are in the draft unless given here.

| Phase | Content | Change from the draft |
|---|---|---|
| P0 | Branch skeleton: README, KNOWN-ISSUES for archvm, `packages/archvm-*.txt`, `overlay-archvm/`, `Makefile` target `vmimage` | C5: add files, do not delete shared directories |
| P1 | Guest kernel: archvm variant of the hybrid kernel, the guest command line (`ipv6.disable=1`), boot under stock QEMU | A2, A10 and the P1 update for KI-AV-007 |
| P2 | Minimal live image boots in QEMU with SELinux enforcing; global hardened_malloc spike; debug flavour | C10, C11 |
| P3 | Users and the no-root model; build-time assertion hooks | O7 |
| P4 | Tor, nftables kill switch, DNS, NetworkManager, manual time dialog gating Tor | C1, A2 (`table inet`), A7 |
| P5 | Host side: `tools/archvm-run` for stock QEMU; pcap leak checker | A5 |
| P6 | Trimmed XFCE: Whisker, RU/EN, dark background, right-click menu, resolution switcher. No Xephyr per network program in RC1: one shared desktop and clipboard (owner, 2026-12-22) | C3, C9, O6 |
| P7 | Applications one by one: terminal + ssh, GPA + editor, Electrum, Monero, LibreWolf (prefs, menu, patches), Psi+, Tox | C4, A3, A4, A8, A9 |
| P8 | `archvm-clip`: bidirectional clipboard and files | A6 |
| P9 | Alerts | C7 |
| P10 | Hybrid kernel features on the archvm kernel: OpenPaX, IPE policy for the squashfs | |
| P11 | Global hardened_malloc completed | C11 |
| P12 | Documentation | C8 in the README |
| P13 | Release test | |

Phase status (2026-12-23, RC1 integration, [report](../../reports/20261223T0430Z-archvm-rc1-integration.md)):

| Phase | Status |
|---|---|
| P0, P1 | done |
| P2 | done: release + debug ISO, BIOS and UEFI boot, release screen test; optional release-test ISO (`TESTCONSOLE=1`, never shipped) |
| P3, P4, P6 | done: `test/archvm-p3-p4-p6.sh` on the clean RC1 debug ISO; menu cleaned, Tor status item and "Restart Tor" added |
| P5 | done (`tools/archvm-run`, `tools/archvm-leakcheck`) |
| P7 | done on the clean RC1 ISO with LibreWolf 162.0.1 (package 96981a33, 2026-12-23; the earlier 161 ISOs are in iso-old-20261223-lw161) |
| libevent fix (KI-AV-046) | done 2026-12-23: patched libevent 2.1.13-4.1 in the repo and in all three ISOs (previous ISOs in iso-old-20261223-pre-libevent), [report](../../reports/20261223T0905Z-archvm-libevent-fix.md) |
| P8 | done: `archvm-clip` in the clean image, `test/archvm-clip.sh` full/nullport/noport |
| P9, P10, P11, P12 | open |
| P13 | done 2026-12-23: **PASS, 0 blocking issues** on the ISOs of the libevent-fix report (hashes in the [report](../../reports/20261223T0955Z-archvm-rc1-p13.md)); new non-blocking rows KI-AV-055, KI-AV-056; `test/archvm-release-checks.sh` added |
| RC2 | built and tested 2026-12-23, signed on the build server, published 2026-12-23 as GitHub pre-release `archvm-rc2`: RC2 kernel + audited Codex XFCE4 changes (Tor Controls, New circuits, mime/Thunar defaults); suites PASS (P7 89/90 + monero rerun 16/16, see [report](../../reports/20261223T1447Z-archvm-rc2.md)); new rows KI-AV-061 (resize design) and KI-AV-062; KI-AV-060 fixed; **rebuilt after KI-AV-063** (Log Out dead end: LightDM `autologin-user-timeout=1`, `0b10760`, tests `34405b7`/`e45a31f`, release `14dbcbd2...`, debug `d06c2f41...`, re-signed, [report](../../reports/20261223T1530Z-archvm-rc2-logout.md)) |
| RC3 | Built and tested 2027-01-01 with 63 package updates, 7.3.11-hardened and matching LKRG. See the [signed prerelease](https://github.com/cyberanchor/arch-linux/releases/tag/archvm-rc3), [test report](../../reports/20270101-archvm-rc3.md) and [RC2 security comparison](../../reports/20270101-archvm-rc3/cve-review.md). |

The critical path is P0 → P1 → P2 → P3 → P4 → P5 → P7 → P10 → P13; P6 runs beside P4/P5.

How the work is done:
- Development and commits happen on the dev VPS; builds and QEMU tests run on the build server.
- Every defect found becomes its own fix commit or a KNOWN-ISSUES entry.
- Every phase ends with its test, and the test must fail on the state before the phase.

## 4. First steps after approval

1. P0: the skeleton commit on `archvm` (README, package lists, `overlay-archvm/`, `Makefile` target), then a merge of `main`.
2. P1: boot the hardarch kernel with the archvm command line under stock QEMU to a shell (A1).
3. P2: the minimal enforcing live image, so that every later phase has something to test on.
