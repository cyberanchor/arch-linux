# archvm: final plan (2026-12-21)

archvm is an amnesic, RAM-only live OS that runs only as a QEMU/KVM guest on a hardarch host, routes everything through
Tor, and carries a fixed set of applications (LibreWolf, Electrum, Monero, Psi+, a Tox client, GPA, a text editor). It is a
fork of hardarch on the branch `archvm`.

Documents, in the order they were written:
- [REQUIREMENTS.md](REQUIREMENTS.md): the owner's request.
- [RESEARCH-TAILS.md](RESEARCH-TAILS.md), [RESEARCH-HARDARCH.md](RESEARCH-HARDARCH.md),
  [RESEARCH-APPS-NET.md](RESEARCH-APPS-NET.md): three research reports.
- [ROADMAP-DRAFT.md](ROADMAP-DRAFT.md): the merged draft with the decision table D-01..D-35, requirement coverage, phases
  P0-P13, the test plan and 27 risks.
- This file: the review of the draft and the plan that is implemented. **Where this file and the draft differ, this file
  wins.**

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

**C2. The plain QEMU launcher (D-05) gave up the host's protection against guest escapes.**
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
- Monero: the owner asked for the client from getmonero.org. The Arch package builds the same upstream source. The build
  pins the version and also checks the upstream `hashes.txt` signed by binaryFate (owner decision O5).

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

**C6. IPv6: compile it out and use `table ip`.**
`NF_TABLES_INET` depends on `IPV6` (checked in `net/netfilter/Kconfig`). So "IPv6 compiled out" and "nft inet" cannot both
hold. The plan sets `CONFIG_IPV6=n`, so the guest has no IPv6 stack at all, and writes the kill switch as `table ip` rules.
This settles the draft's risk 9.

**C7. Alerts run as a system service, not as the user.**
The draft's user-level `archvm-alertd` would need read access to the system journal and the audit records. The plan:
- `archvm-alertd` is a system service: user `archvm-mon`, its own SELinux domain, read-only journal access.
- It hands sanitised one-line events to a per-session notifier over a socket.
- The desktop user gets no journal access.

**C8. LibreWolf has no per-site circuit isolation.**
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
| P1 | QEMU-only kernel: `kconfig/15-qemu-guest.config`, `final-archvm.config`, guest cmdline | C6: `CONFIG_IPV6=n` |
| P2 | Minimal live image boots in QEMU with SELinux enforcing; global hardened_malloc spike; debug flavour | C10, C11 |
| P3 | Users and the no-root model; build-time assertion hooks | O7 |
| P4 | Tor, nftables kill switch, DNS, NetworkManager, time gate | C1, C6 (`table ip`, automap redirect only) |
| P5 | Host side: `hardarch-vm` `archvm` profile (libvirt); test launcher with pcap; leak checker | C2 |
| P6 | Trimmed XFCE: Whisker, RU/EN, dark background, right-click menu, resolution switcher, Xephyr per network program | C3, C9, O6 |
| P7 | Applications one by one: GPA + editor, Electrum, Monero, LibreWolf, Psi+, Tox | C4: own PKGBUILDs only for qTox, GPA, Psi+, lyrebird |
| P8 | Clipboard and file channels | O9, O10 |
| P9 | Alerts | C7 |
| P10 | Hybrid kernel features on the archvm kernel: OpenPaX, IPE policy for the squashfs | |
| P11 | Global hardened_malloc completed | C11 |
| P12 | Documentation | C8 in the README |
| P13 | Release test | |

The critical path is P0 → P1 → P2 → P3 → P4 → P5 → P7 → P10 → P13; P6 runs beside P4/P5.

How the work is done:
- Development and commits happen on the dev VPS; builds and QEMU tests run on the build server.
- Every defect found becomes its own fix commit or a KNOWN-ISSUES entry.
- Every phase ends with its test, and the test must fail on the state before the phase.

## 4. First steps after approval

1. P0: the skeleton commit on `archvm` (README, package lists, `overlay-archvm/`, `Makefile` target), then a merge of `main`.
2. P1: `kconfig/15-qemu-guest.config` and a kernel build on the build server; boot under `qemu -kernel` to a shell, with
   `kconfig/apply.sh` showing no mismatches.
3. P2: the minimal enforcing live image, so that every later phase has something to test on.
