# archvm roadmap (DRAFT for review, 2026-12-21)

Synthesis of `REQUIREMENTS.md` (R) and the three research reports. Source tags: **[T§n]** = RESEARCH-TAILS.md section n,
**[H§n]** = RESEARCH-HARDARCH.md section n, **[A§n]** = RESEARCH-APPS-NET.md section n. "C" after a tag = the report's
"Conflicts and risks" list (for example [T§C4]). "unverified" marks are carried over from the reports; nothing here was
tested. "OWNER DECISION NEEDED" = the recommendation changes what the owner asked for.

---------------------------------------------------------------------------------------------

## 1. Target architecture (one page)

**Trust model.** The host is part of the trusted base: a guest cannot hide anything from QEMU and the host kernel [T§10, T§C8].
archvm gives IP-level anonymity (Tor), amnesia of the guest, and strong confinement inside the guest. It does not give
browser-fingerprint uniformity [A§C1].

**Guest image**
- *Delivery*: `vmlinuz` + `initramfs` + `rootfs.sfs` (squashfs, dm-verity/IPE from the hybrid kernel), booted with
  `-kernel/-initrd/-append`; no disk, no installer, no ISO needed (optional) [H§1.3, H§9]. RAM-only: squashfs + tmpfs
  overlay, as hardarch Live already does [H§0, H§1.3].
- *Kernel*: hardarch hybrid kernel (SLAB_VIRTUAL, OpenPaX, IPE, dm-verity) with a new `kconfig/15-qemu-guest.config`:
  guest options on (`HYPERVISOR_GUEST/PARAVIRT/KVM_GUEST`), virtio-blk/net/rng/console/input built in, DRM only
  `DRM_BOCHS` + fbdev, no sound/media/USB/BT/Wi-Fi/EFI/firmware/balloon/vsock, no swap/hibernation/kexec [H§2.2, T§2].
  `MODULES=y` with only LKRG (and perhaps nf_tables) as modules, then `modules_disabled=1` [H§2.3] (see D-07).
  IPv6 off on the command line (and compiled out only if nft inet works without it, unverified) [T§3, H§C3].
- *Init and users*: systemd; root account locked, no `su/sudo/pkexec/setuid`, fixed UID table, one interactive user in a
  confined SELinux user (`archvm_u`, no `sysadm_r`, no `unconfined`); uid 0 stays only for PID 1 and a few system daemons
  [T§5, H§3.2, A§9]. Privileged actions = a fixed-verb helper (`archvm_ctl_t`) only [H§3.2, A§4.2].
- *SELinux*: enforcing hard-coded (`selinux=1 enforcing=1`, no `setenforce`); policy modules kept/adapted from
  `selinux/modules/` plus one domain per app, one Tor SocksPort port-type per app [H§3, T§6].
- *Network*: one virtio-net NIC; NetworkManager (static profile, `dns=none`, no connectivity check, IPv6 off); `tor`
  user is the only UID allowed to leave; per-app SocksPorts; DNS redirected to Tor DNSPort with AutomapHostsOnResolve
  (`.onion` works system-wide); nftables inet `policy drop`, log+count every drop [A§2, T§3, H§1.4].
- *Time*: guest starts with host UTC (`-rtc base=utc,clock=host`), no time daemon, a "set/confirm time" step gates Tor
  [A§5, T§4, H§8].
- *Apps* (where each runs; see D-12..D-19): XFCE session natively (Whisker menu, file manager, xkb RU/EN, dark solid
  desktop); GPA, text editor, Electrum, Monero CLI as host packages in their own SELinux domains; LibreWolf and Psi+
  placement open (D-14, D-16); Tox client in a podman container (owner request) or SELinux-only (D-13).
- *Malloc*: `/etc/ld.so.preload` = hardened_malloc in the base image from the first build, exceptions listed and tracked
  [H§4].
- *Alerts*: small user-level `archvm-alertd` (journal + audit-in-journal + nft drop log + LKRG/oops/OpenPaX/AVC) with
  `notify-send` and a panel indicator; no Grafana/Loki/Prometheus [A§8, H§6].

**Host side** (`tools/`, not in the image)
- `archvm-run`: plain QEMU launcher (no libvirt), KVM, `-cpu host`, `-nodefaults`, `-sandbox on,...`, `mlock`, virtio-rng,
  no balloon/USB/shared folders/SPICE agent; display SPICE-without-agent or VNC on a unix socket; QMP socket for the
  launcher only; verifies image hash + signature before start [H§8, T§C8, T§1].
- Clipboard: separate virtio-serial port `org.archvm.clip`; guest daemon `archvm-clipd` (domain `archvm_clip_t`) and host
  helper `archvm-hostclip`; explicit one-shot actions, text only, size cap, confirmation [A§7, H§8, T§C3].
- Leak capture: QEMU `filter-dump` pcap (no root) and/or tap + host nft; `archvm-leakcheck` checks destinations against
  guard/relay/bridge set; live mode raises a host notification and can pause the VM [T§8, A§3.2].

**Build pipeline**: world-build frozen snapshot rebuild (flags x86-64-v3, CET/SHSTK) + signed repo + `rootfs/build-rootfs.sh`
(pacstrap, SELinux labelling, squashfs) + `kernel`/`lkrg`/`selinux` targets + new `vmimage` target; numbered build
assertion hooks (setuid allow-list, enabled-unit allow-list, UID/GID table, no `.pacnew`, module allow-list); two-VM
reproducibility compare; Arch snapshot date as `SOURCE_DATE_EPOCH`; build-time CVE report; every download through Tor
[H§1.2, H§1.3, T§1, R last section].

---------------------------------------------------------------------------------------------

## 2. Decision table

Status: **REC** = recommendation, **OD** = OWNER DECISION NEEDED (changes the request), **AGREED** = reports agree.
"Alt" = alternatives. Where reports disagree, both sides are given.

### 2.1 Where the reports disagree

| ID | Choice | Side 1 | Side 2 | Recommendation | Status |
|---|---|---|---|---|---|
| D-01 | Direct TCP from apps: transparent TransPort net vs reject | **Net with alert**: all other TCP is `redirect`ed to TransPort 9040, INFO alert when `redir_tcp` grows; a stray app still works through Tor [A§2.2, A§2.4, A§C7]. Tails does the same for its user [T§3.1]. | **Reject**: app UIDs may only reach their SocksPort; a mis-configured app fails loudly instead of silently sharing a circuit; TransPort/DNSPort only for system DNS [T§3 rec.2, T§C5]. | **Fail-closed (reject) for app UIDs; keep DNSPort + AutomapHostsOnResolve for system DNS; keep TransPort only behind a build flag, default off.** Reason: the owner wants a kill switch and monitoring of leaks; a silent redirect hides the bug the leak monitor should show, and shares one isolation class. The `redir_tcp` alert of [A§3.1] becomes a drop-counter alert. Cost: unmodified CLI tools (`curl`) need `--socks5-hostname` or torsocks. | REC (reversible in phase 4; keep nft counters either way) |
| D-02 | Tox: podman container vs SELinux only | Container as owner asked: confines untrusted peer data, own X (Xephyr) or TUI client, `--network=none` + unix SOCKS socket, rootful system unit, `DropCapability=all` [H§5, A§1.1]. | SELinux-only domain: rootless podman needs userns + setuid `newuidmap`, conflicts with "no setuid"; smaller attack surface, simpler [T§C4]. | **Run the Tox client in podman as a rootful system unit started by systemd (no human root, no rootless podman)** unless the spike (phase 7f) shows the policy cost is too high; fall back to SELinux-only. Ask the owner whether "podman" is a goal or a means. | **OD** |
| D-03 | Electrum: host vs container | Host: venv/tarball under `/opt/electrum`, own domain `electrum_t`, needs clipboard channel; a container adds little [A§1.2, H§3.3, T§6 table]. | Container only if SELinux effort is too large [A§1.2 fallback]. | **Host package, own SELinux domain.** | REC |
| D-04 | QEMU networking: user (slirp) vs tap | slirp: no host root; but guest reaches host loopback via 10.0.2.2; pcap of host sees only QEMU's own sockets, so a tap + host nft is stronger [A§2.4 LAN note, A§3.2, A§C6]. Launcher sample uses `restrict=on` [H§8]. | `filter-dump` writes the guest's frames to a pcap without root or bridge; works for any netdev [T§8 rec.1]. | **Default: slirp (`ipv6=off`, no hostfwd, host runs no services reachable on 10.0.2.2) + `filter-dump` pcap. Hardened profile: tap + host nft.** Note: `restrict=on` as shown in [H§8] blocks all egress, so it cannot be used with Tor in the guest (the report's own note says Tor needs NAT). Whether `filter-dump` sees the frames as the guest sent them under slirp is unverified: test in phase 5. | REC |
| D-05 | libvirt vs plain QEMU launcher | libvirt: sVirt MCS per VM, existing `hardarch-vm`; Tails tests use libvirt [H§1.4, T§8]. | Plain QEMU: no libvirt in the image or on the host; `-sandbox`, QMP, own host SELinux type [H§8, H§1.4 `packages/virt.txt` DROP]. | **Plain QEMU script `tools/archvm-run` + QMP.** libvirt not required; host SELinux type is optional. | REC |
| D-06 | hardened_malloc: global from day one vs staged | Global `/etc/ld.so.preload` in the base image from the first build; fix the RLIMIT_AS problem at source (glycin); exception list target zero [H§4]. R says "from the start". | Staged: per-unit drop-ins as today (blocker: RLIMIT_AS in bubblewrap/glycin, static Go binaries, PID 1, SHSTK marking, +10-20 % RSS estimate) [H§4]. Tails: global preload with per-service opt-out; "Tails and hardened_malloc" unverified [T§C6]. | **Global in the base image from phase 2 (no desktop yet) as a spike; extend app by app with a `/proc/*/maps` check on every process; exceptions go to KNOWN-ISSUES.** If the spike fails on PID 1/early boot, fall back to staged and record why. `light` variant per exception [H§4]. | REC (meets R) |
| D-07 | Kernel modules: none vs LKRG only | `CONFIG_MODULES=n`: no loader, no blacklists; but no LKRG [T§2, A§9 item 5, H§2.3 option 1]. | `MODULES=y`, all hardware built in, LKRG (+nf_tables) as signed modules, `modules_disabled=1` right after load: keeps LKRG and the existing pipeline [H§2.3 rec.]. | **Modules on, ~5 modules, then `modules_disabled=1`** (LKRG value in a guest is unverified: `msr_validate` can be re-enabled, test). Revisit after phase 10. Differs from "remove every module" in letter only [H§C2]. | OD (minor) |
| D-08 | Alerts: Tetragon kept vs dropped; auditd vs journald-audit | Keep a small Tetragon set (8 policies) because it can SIGKILL and the library exists; costs eBPF, Go binary without SHSTK, 100-200 MB (estimate) [H§6]. Keep auditd `-e 2` [H§1.4]. | Drop Tetragon (root BPF, large policy surface, owner dropped monitoring); no auditd: `audit=1` + `systemd-journald-audit.socket`, user-level `archvm-alertd` reads the journal [A§8, A§C11]. Tails report: auditd rules + AVC + nft log [T§C11]. | **Start without Tetragon and without auditd** (journal + audit-in-journal + LKRG + AVC + seccomp + nft log). Re-evaluate Tetragon for 3-4 exec/ptrace/memfd policies in phase 9 after KI-DET-002/-007 and KI-ST-012 are understood. Auditd stays an option if journald-audit loses fields (unverified). | REC |
| D-09 | Tor control for the panel switch | Fixed-verb socket-activated helper `archvm_ctl_t` [H§3.2 item 3]. | System units `archvm-tor-ctl@{newnym,restart,bridges-on,bridges-off}` + a polkit rule for the active user [A§4.2]; or group-writable ControlSocket [A§4.2]. Tails: a filtering proxy (onion-grater idea) so apps never see the real control port [T§3 rec.3]. | **Helper with fixed verbs (no polkit, no ControlPort TCP, no cookie for apps).** Polkit-unit variant is the fallback if the helper domain is too costly; test `systemctl start` as the confined user under enforcing (unverified, KI "module refused" for user units) [A§4.2]. | REC |
| D-10 | Tor port numbering and container reachability | Per-app ports 9150-9154 [T§3 rec.2]. | 9050-9055 on loopback + 10.88.0.1:9062-9064 on a podman bridge, TransPort 9041 for containers [A§2.3]; containers with `--network=none` + unix socket `SocksPort unix:` [H§5]. | **Loopback 9050-9055 for host apps (one port type per app); unix-socket SocksPort for containers; no podman bridge, so no netavark rules** (nft `forward` stays `drop`). Port plan to be fixed once in `torrc`. | REC |
| D-11 | Display kernel driver and protocol | `DRM_BOCHS` mandatory for `-kernel` boot (no firmware framebuffer); PS/2 or virtio-input; VNC unix socket or SPICE [H§2.2, H§C14, H§8]. | SPICE display only with `disable-copy-paste=on`, VNC fallback [A§7.2]. | **`DRM_BOCHS` + fbdev; SPICE (no agent, no copy-paste) as primary, VNC unix socket as fallback** (R: "VNC or KVM display"). Option spellings unverified. | REC |

### 2.2 Choices where the reports agree or only one report speaks

| ID | Choice | Chosen | Alternatives | Reason | Source | Status |
|---|---|---|---|---|---|---|
| D-12 | Image form | squashfs + tmpfs overlay, dm-verity/IPE, `-kernel` boot | ISO; disk image | no installer/persistence; integrity for free | [H§1.3, H§2.1, T§2] | AGREED |
| D-13 | Container runtime for Tox | rootful system unit (systemd starts it; fixed uid, caps dropped, read-only, MCS level) | rootless podman; none | rootless needs userns + setuid helpers; hardarch denies userns to `staff_t` (KI-KH-002) | [H§5, A§C9, T§C4] | see D-02 |
| D-14 | LibreWolf placement | Reports split: container (existing Debian image, strongest boundary, RAM cost, KI-RC2-001 open) [H§5, A§1.6] vs native under `librewolf_t` (lighter, no pinned Arch source, AUR-style PKGBUILD needed) [T§6, H§C12]. **Recommend native `librewolf_t`** if a verified source is found in phase 7d, otherwise keep the existing container image. Decide by a spike (RAM, KI-RC2-001). | | native: fewer layers, fewer moving parts in a no-root model; container: existing, proven build | [H§C12] | REC |
| D-15 | Browser choice | LibreWolf as asked, README states IP-level anonymity only; `resistFingerprinting`, WebRTC off, `socks_remote_dns`, JIT off by default | Tor Browser (uniform fingerprint, "better than Tails") | LibreWolf's own FAQ discourages use with Tor [A§1.6, A§C1] | [A§1.6, A§C1] | **OD** |
| D-16 | Psi+ placement | Reports split: container (untrusted XML/HTML parser, unsigned releases) [A§1.3] vs host `psiplus_t` [H§3.3, T§6]. **Recommend host package in the strictest domain, built without WebEngine, from a pinned commit**; container if the Tox container pattern is cheap by then. | | no WebEngine = no JIT/flag m, small | [A§1.3, H§3.3] | REC |
| D-17 | Monero | CLI `monero-wallet-cli` (static release binary, host, `monero_t`), remote **onion** node via `--proxy`; GUI optional with `QV4_FORCE_INTERPRETER=1` (container, unverified) | local `monerod` (chain >> RAM); GUI Simple mode (uses public nodes) | RAM-only guest; verification via `hashes.txt` + binaryFate key | [A§1.5, H§3.3, T§C7] | **OD** (CLI-first vs GUI expected) |
| D-18 | GPA / editor | Host packages, own domains; GPA no network, `dirmngr` `use-tor`; editor Mousepad, no network, no session restore | | small, no JIT | [A§1.4, A§1.7, T§6] | AGREED |
| D-19 | Electrum config | Preseeded `proxy`, `--proxy` on command line, `check_updates` off, exchange rate off, onion servers; wallet in tmpfs | | no persistence | [T§7, A§1.2] | AGREED |
| D-20 | File manager | **Thunar** (GTK3, no indexer, small D-Bus footprint; fits the right-click design) | Nautilus (gvfs + localsearch + tinysparql + GTK4/libadwaita, ~38 direct deps, ~150 total estimate unverified) | "remove everything that weakens security" vs R "Nautilus" | [A§6, A§C10] | **OD** |
| D-21 | Root | Level model: locked root, no escalation tools, no setuid, confined `archvm_u`, no `sysadm_r` in release; uid 0 remains for PID 1 + daemons; separate **debug image flavour** with a serial `sysadm_r` console | true "no uid 0 at all" (impossible); keep `sysadm_r` | PID 1 and Tor startup need uid 0; debugging needs a path | [T§5, H§3.2, A§9] | **OD** (meaning of "no root" + debug flavour) |
| D-22 | Clock | `-rtc base=utc,clock=host` at start; no daemon after boot; build-time clock floor (`clock-epoch` idea); "set/confirm time" dialog gates `tor.service`; UTC everywhere; plausibility checks (image date .. +5 y); Tor-failure message names clock first; no obfs4 unless clock accurate to hours | pure manual entry from memory (`clock=vm`, image date) [A§5]; HTP-style check as manual command only [T§4] | [T§C1, A§C8, H§C5] all say workable when within hours; `clock=host` is a host-to-guest property, not network sync | [T§4, A§5, H§8] | **OD** |
| D-23 | Clipboard | Custom virtio-serial channel, two explicit actions (guest->host, host->guest), UTF-8 text, 64 KiB cap, 2 s rate limit, confirmation with length + preview, transfers logged by hash prefix, disabled while locked; first/last 8 chars shown for crypto addresses | SPICE vdagent (auto two-way, CVE-2016-3066 class); VNC cut-text | smallest interface, owned code, fuzzable | [A§7, T§C3, H§8, H§C9] | **OD** ("convenient" becomes "explicit, one action") |
| D-24 | Persistence of secrets (wallets, Tox profile, GPG keys) | None by default; import/export through the host channel (later `org.archvm.file`), warnings in the UI; wallet files kept on the host | second read-only virtio drive; persistent volume | R: "no persistence by default" | [T§7, T§C7, A§1.2, A§7.2] | **OD** (a file channel is a new guest-host path) |
| D-25 | Firewall base | Two layers: nft inet `policy drop`, UID allow-list (only `tor` may open NEW TCP out), loopback only for others, DNS `udp/53 -> DNSPort`, `tcp/53` reject, IPv6/ICMP/UDP dropped, LAN fully blocked, log prefix `ARCHVM-KS-*`; `established` only (not `related`) | Tails ferm allows RFC1918 LAN and `RELATED` | VM has no useful LAN | [A§2.4, T§3.2, T§C9, H§1.4] | AGREED (use `established` only: [A§2.4] accepts `related`, [T§3 rec.1] does not; resolve in phase 4) |
| D-26 | Fail-safe boot order | nft loaded before NetworkManager (`Before=network-pre.target`) and before `tor`; `hardarch-nft-guard` (30 s re-check) kept; no `killswitch off` command; no `NetworkManager-wait-online`; static IP profile (no DHCP rule) | initramfs-loaded ruleset | no open window | [A§2.4, A§2.5, H§1.4, T§C(Tor/NM race)] | AGREED |
| D-27 | Bridges | Config from a one-way channel/QEMU `-fw_cfg` file or pasted via clipboard, validated; `lyrebird`/obfs4 in own SELinux domain; `Sandbox 1` off only with a PT; Snowflake not supported (UDP) | TCA GUI | no captive portal, no UDP | [T§3 rec.4, A§2.4, A§4.1] | AGREED |
| D-28 | Updates | None in image; host `archvm-update` over Tor, signature + monotonic version, rollback, image-age warning; no pacman in image | in-image updater | amnesic, image replaced as a whole | [T§9, H§1.4] | AGREED |
| D-29 | Vulnerability check | Build-time report (`tools/cve`), embedded JSON, alert at boot when old/open | online `arch-audit` in guest (KI-CVE-001: does not work) | no pacman, no clearnet | [H§6 item 5] | AGREED |
| D-30 | Package set trims | Drop sudo, polkit (except fixed rules if D-09 fallback), udisks2, gvfs backends, light-locker, power-manager, PipeWire stack, tumbler, screenshooter, chrony, aide, libvirt/qemu, dnscrypt, sing-box, monitoring | | | [H§1.4, H§1.5, A§6] | AGREED |
| D-31 | XFCE | Whisker menu, xkb `us,ru` `grp:alt_shift_toggle`, dark solid background, custom right-click via xfdesktop menu + Thunar custom actions, no Alt+F2/run dialog, no session save, no recent files, mimeapps pointing to fixed viewers, `-nolisten tcp`; `xfce4-terminal` kept? | | | [A§6, H§1.4] | terminal = **OD** (minor, A§6 asks) |
| D-32 | Hybrid kernel items | OpenPaX flag `m` only where tested necessary (LibreWolf if JIT stays on; python only for Electrum if needed); QtWebEngine avoided; JIT off in browser by default | flag m everywhere | flag m weakens MPROTECT on the largest surface | [A§C2, H§2.1] | REC |
| D-33 | Guest sizing and CPU | 2 vCPU, 4 GB minimum / 6 GB comfortable; `-cpu host` (x86-64-v3 needs AVX2; SHSTK unverified in guest); virtio-rng required; balloon off; `mem-lock` on host | smaller RAM | measured hardarch Live 4/6 GB | [H§9, H§C3, H§C4, A§C3, T§2] | AGREED |
| D-34 | Reproducibility | Arch Archive snapshot date as `SOURCE_DATE_EPOCH`, fixed `KBUILD_*`, squashfs flags, two-VM compare in CI; a CI check, not a release blocker until it matches | | | [T§1, T§C13] | AGREED |
| D-35 | Image signing | `image.sha256` + detached signature (minisign or OpenPGP), launcher refuses unsigned | | | [T§1, T§9] | AGREED |

---------------------------------------------------------------------------------------------

## 3. Requirement coverage

| # | Requirement (R) | How it is met / why changed | Depends on |
|---|---|---|---|
| 1 | Start from hardarch + Tails architecture | Branch `archvm`; keep world-build, kernel, SELinux, live initcpio; take Tails ideas (UID allow-list firewall, build assertions, leak test, memory hardening) not code | phase 0; [H§1, T§1-3] |
| 2 | New branch, own README, patches, remove unneeded | Phase 0 drop list (installer, libvirt, monitoring, sing-box, aide, sudo, chrony, virt packages) [H§1] | D-30 |
| 3 | In-memory only, no installer, no persistence | squashfs + tmpfs overlay, `-kernel` boot, no disk, no swap | D-12, D-24 |
| 4 | QEMU/KVM guest only | `15-qemu-guest.config`; launcher refuses non-KVM | D-07, D-33 |
| 5 | Display VNC or KVM/SPICE console | SPICE without agent (primary), VNC unix socket (fallback), `DRM_BOCHS` | D-11 |
| 6 | Separate custom, convenient clipboard | virtio-serial channel, explicit actions, panel + hotkeys + right-click entries. Changed: not automatic | D-23 (OD) |
| 7 | Simple stripped image for specific tasks | package trims, XFCE trims, build assertions | D-30, D-31 |
| 8 | Tox client in podman | rootful system-unit container, `--network=none`, unix SOCKS, TCP relays only (`udp_enabled=false`) — or SELinux-only | D-02 (OD), D-13 |
| 9 | Electrum | host, own domain, own SocksPort, onion servers | D-03, D-19 |
| 10 | LibreWolf through Tor incl. .onion | SOCKS (`socks_remote_dns`) primary; system DNS automap as net | D-14, D-15 (OD) |
| 11 | Psi+ | host (no WebEngine) or container; SOCKS 9054; `.onion` XMPP servers preferred | D-16 |
| 12 | GPA | host, no network; `dirmngr use-tor`; keys via host channel | D-18, D-24 |
| 13 | Monero from getmonero.org through Tor | verified release (hashes.txt + binaryFate key, pinned fingerprint), CLI + remote onion node | D-17 (OD) |
| 14 | Occasional text editor | Mousepad, no network | D-18 |
| 15 | Daily use works | RAM 4-6 GB, app-by-app smoke tests | D-33, phase 7 |
| 16 | All software through Tor, all DNS through Tor, `.onion` resolves | nft UID allow-list + DNSPort + AutomapHostsOnResolve; leak tests | D-01, D-25 |
| 17 | nftables, kill switch, leak monitoring | in-guest counters/log + host pcap watcher | D-04, D-25, phase 5 |
| 18 | Tor switch menu in panel | status (genmon) + launcher with Actions (New identity, Restart Tor, Bridges on/off); no "Tor off = direct" entry; "Network off" label | D-09 |
| 19 | NetworkManager with systemd | kept, static profile, `dns=none`, no wait-online | D-26 |
| 20 | No time sync, manual time | no daemon; host clock at start + confirm dialog. Changed: gate Tor on confirmed clock | D-22 (OD) |
| 21 | Restrict/remove root; strict SELinux | locked root, no escalation, `archvm_u`, no `sysadm_r`; uid 0 only PID 1/daemons. Changed: debug flavour exists | D-21 (OD) |
| 22 | hardened_malloc whole system from start | global preload from phase 2, exceptions tracked | D-06 |
| 23 | Kernel: remove unneeded modules/subsystems, audio, video | `15-qemu-guest.config`; modules ~5 (LKRG) then locked | D-07 |
| 24 | Remove from XFCE what weakens security | removal table [A§6] | D-31 |
| 25 | Security alerts stay and are convenient | `archvm-alertd` + notify + panel counter; selftest matrix | D-08, phase 9 |
| 26 | Monitoring stacks may go | dropped | D-30 |
| 27 | XFCE, RU/EN, Whisker, dark background, right-click menu | configured in `/etc/xdg/archvm/xfce4/` | D-31 |
| 28 | Nautilus as file manager | **not met by default; Thunar recommended** | D-20 (OD) |
| 29 | Remove audio/video from kernel and system | no SND/MEDIA; PipeWire removed; LibreWolf `media.cubeb` off, WebRTC off | D-07, [T§C10] |
| 30 | Project rules: downloads via Tor, defects -> commits/KNOWN-ISSUES, no secrets, English, GPL-3 separation | Tor wrapper for fetch scripts; KNOWN-ISSUES template; any copied Tails file in `third_party/tails-gpl3/` | all phases; [H§C13] |

---------------------------------------------------------------------------------------------

## 4. Phased roadmap

Size: S = under 1 day, M = 1-3 days, L = more than 3 days (estimate, not measured). Paths are repository-relative.
Heavy builds run on the build server (world-build 19.5 h on 10 CPUs [H§1.2]), not on small machines.

### Phase 0 - Branch skeleton and README (S)
- Items: rewrite `README.md` (architecture, threat model: host in TCB, IP-level anonymity); new `docs/KNOWN-ISSUES.md`
  (archive hardarch table to `docs/archive/`); delete or move dropped paths (`installer/hardarch-install*`, `packages/virt.txt`,
  `containers/{sing-box,dnscrypt-proxy,monitoring}`, monitoring overlay, libvirt overlay/selinux, `reports/`); rename
  `hardarch-config` to `archvm-config`; `third_party/tails-gpl3/` placeholder; `docs/archvm/` kept.
- Exit: `git ls-files` contains no dropped path; build targets `kernel selinux pkgs repo` still resolve; README states the TCB.
- Depends: none.

### Phase 1 - QEMU-only kernel (L)
- Items: `kconfig/15-qemu-guest.config` [H§2.2]; edit `10-remove.config` (HYPERVISOR_GUEST etc.), `20-hardening.config`
  (drop AMD IOMMU), `30-required.config` (drop KVM/TUN/BRIDGE/AMDGPU/EFI); `kconfig/apply.sh` new base (`kvm_guest.config` or
  lsmod from a first run); `usr/lib/hardarch/cmdline` -> `archvm/cmdline` (add `selinux=1 enforcing=1`, `lockdown`,
  `init_on_*`, `slab_nomerge`, `randomize_kstack_offset`, `vsyscall=none`, `ipv6.disable=1`; remove AMD items) [T§2, H§1.4];
  generate `final-archvm.config`; unify the IPE override disagreement (see 7).
- Exit: kernel boots under `qemu -kernel` to an initramfs shell; `apply.sh` reports zero mismatches; module count <= ~5;
  `DRM_BOCHS` framebuffer console visible; kernel-hardening-checker report stored.
- Depends: P0. Open: LKRG with `MODULES=y` (D-07).

### Phase 2 - Minimal live image boots with SELinux enforcing + global malloc spike (L)
- Items: `installer/live/initcpio/{hooks,install}/hardarch_live` -> `archvm_live` (virtio-blk squashfs, tmpfs upper, load
  policy before overlay; drop archiso search/copytoram/mon mounts) [H§1.3]; `installer/live/mkinitcpio-live.conf`;
  `rootfs/build-rootfs.sh` (drop container preload for now); `packages/base.txt` trimmed; `selinux/modules/` trimmed
  (keep systemd/session/podman/noise, drop auth/libvirt/sysadm after diff) [H§3.1]; first `tools/archvm-run` (minimal flags);
  `Makefile` target `vmimage`; `/etc/ld.so.preload` + `test/rc/malloc-check.sh` over all processes; debug flavour switch
  (`ARCHVM_DEBUG=1` adds serial `sysadm_r`).
- Exit: serial log shows `Enforcing`, no AVC in core boot, systemd reaches `multi-user.target`, `/proc/*/maps` check passes
  (exceptions listed), poweroff < 180 s [H§7 desktop-enforcing idea].
- Depends: P1. Risk: KI-LIVE-008/-009 style enforcing defects, glycin/RLIMIT_AS, PID 1 + preload.

### Phase 3 - Users and the no-root model (M)
- Items: `usr/lib/sysusers.d/archvm.conf` (fixed UID table: tor, NetworkManager, archvm-mon, clip, user), `shadow` locked
  accounts, remove `sudo/su/pkexec/newgrp`, strip setuid/caps in build; SELinux user `archvm_u`/role `archvm_user_r`
  (`semanage login`), remove `sysadm_r` from release contexts; `archvm_ctl_t` helper skeleton with fixed verbs; numbered
  build hooks `hooks/NN-*` (setuid allow-list, enabled units allow-list, UID/GID table, no `.pacnew`) [T§1 rec.2, T§5, H§3.2, A§9];
  LightDM autologin without password or alternative.
- Exit: no-root test (section 5) green: no uid-0 login path, `find / -perm /6000` empty, `sestatus` enforcing,
  `setenforce 0` impossible, `id` shows confined user; build hooks fail on injected setuid file.
- Depends: P2.

### Phase 4 - Tor, nftables kill switch, DNS, NetworkManager, time gate (L)
- Items: `etc/tor/torrc` (per-app SocksPorts, unix socket for containers, DNSPort, Automap, ClientOnly, SafeSocks, DataDirectory on
  tmpfs, no ControlPort TCP) [A§2.3, T§3 rec.5]; `etc/nftables.d/archvm.nft` rewritten from `hardarch.nft`, keep `nft-load`,
  `nft-failsafe`, `nft-guard` [H§1.4]; NM `conf.d/archvm.conf` + static profile, fixed `resolv.conf`; port-type labels per SocksPort
  in SELinux (`tor_t`, `tor_port_t`) [T§6, H§3.3]; time gate (`archvm-settime`, `tor.service ConditionPathExists`), clock floor
  (`clock-epoch`), sysctls (`90-archvm.conf`: IPv6 off, `tcp_mtu_probing=1`, ptrace 3, etc.) [T§2, A§2.4]; remove chrony;
  bridges file + validation; Tor switch helper verbs.
- Exit: kill-switch, DNS, `.onion` and time tests green (section 5); Tor bootstraps with host-provided clock; skewed clock
  produces the "check clock" message.
- Depends: P3. Open: D-01 final choice, D-25 `related`, nft redirect/`oif lo` ordering (A§2.4: "nft form is mine and must be tested").

### Phase 5 - Host launcher and leak tests (M)
- Items: `tools/archvm-run` full flags [H§8, T§C8]: `-sandbox on,...`, mlock, virtio-rng, no balloon/USB, `filter-dump` pcap,
  QMP socket, SPICE/VNC unix sockets, image hash+signature check; `tools/archvm-leakcheck` (stdlib pcap reader, relay set
  from guest consensus or host Tor, union of 3 consensuses) [T§8, A§3.2]; live watcher with notification and optional QMP stop;
  `test/run-archvm-test.sh` (adapted from `installer/run-live-test.sh`: monitor + serial socket + screendump) [H§7].
- Exit: leak test passes on a normal run and **fails** on an injected leak (direct TCP from a test UID, UDP, IPv6, DNS).
- Depends: P4 (a minimal launcher exists since P2).

### Phase 6 - Desktop: trimmed XFCE (M)
- Items: `packages/desktop.txt` (remove PipeWire stack, udisks2, gvfs backends, power-manager, light-locker, polkit agent; add
  `xfce4-whiskermenu-plugin`, genmon, file manager per D-20); `etc/xdg/archvm/xfce4/*` (panel, xfconf, desktop menu, xkb us,ru,
  dark solid background, no session save, Alt+F2 removed); Thunar custom actions; `mimeapps.list`; `selinux/modules/archvm_desktop.te`
  (drop pipewire rules) [H§1.4, H§3.1, A§6]; Xorg modesetting on `DRM_BOCHS` [T§C10].
- Exit: desktop-enforcing test: panel, xfwm4, xfdesktop, xfconfd, file manager alive; no failed user units; no AVC for X-session
  core; RU/EN toggles; right-click menu shows the custom entries; screendump markers.
- Depends: P2 (display driver) and P3. Can run in parallel with P4/P5 on different machines.

### Phase 7 - Applications one by one (L; each sub-step M)
Each app: SELinux domain `.te/.fc`, own SocksPort and port type, config skeleton in `overlay/rootfs/etc/skel`, hardened_malloc check,
leak test for that app, record flag-m need. Order is from low to high risk.
- 7a GPA + gpg-agent + `dirmngr use-tor` + Mousepad (`gpa_t`, `texteditor_t`) [A§1.4, A§1.7].
- 7b Electrum (venv under `/opt/electrum`, signature check with 2+ signers, `proxy` preseed, onion server) [A§1.2].
- 7c Monero CLI (verified `hashes.txt`, onion remote node, `--proxy`) [A§1.5]; GUI later (D-17).
- 7d LibreWolf (`librewolf.overrides.cfg` Tor prefs, JIT off, WebRTC/audio off; native vs container spike) [H§5, A§1.6].
- 7e Psi+ (pinned commit, no WebEngine, own SocksPort, no network plugins) [A§1.3].
- 7f Tox client container (`containers/archvm-tox/`, build from signed TokTok source, pinned key fingerprint, TCP-relay-only,
  `--network=none`, unix SOCKS, `quadlet` system unit, `hardarch_podman.te/hardarch_browser.te` adapted) [A§1.1, H§5].
- Exit (each): app starts in its domain, reaches its service through its own SocksPort, direct connect attempt is dropped and logged,
  no AVC beyond the known-benign list, `/proc/maps` shows hardened_malloc (or listed exception).
- Depends: P4, P6. Open: D-02, D-14, D-16, D-17.

### Phase 8 - Clipboard channel and host launcher integration (M)
- Items: guest `archvm-clipd` + `archvm-clip-send`, udev rule + label `archvm_clip_dev_t`, domain `archvm_clip_t`; host
  `tools/archvm-hostclip` (Python, unprivileged, confirmation, size/rate limits, hotkey/tray); desktop entries ("Send to host",
  "Paste from host"); protocol spec `docs/archvm/CLIPBOARD.md`; fuzz target [A§7.2, H§8].
- Exit: clipboard test green (section 5), including malformed frames, oversize, non-UTF-8, rate limit, locked state.
- Depends: P5, P6.

### Phase 9 - Alerts (M)
- Items: `usr/bin/archvm-alertd` (adapt `hardarch-alertd` regexes; journal + audit-in-journal; AVC severity by class; nft
  `ARCHVM-KS-*`; Tor clock lines; LKRG/oops/OpenPaX/seccomp/segfault), `archvm-notify`, panel counter + viewer, `--selftest` corpus;
  honeyfile canary (optional); decision on a small Tetragon set [H§6, A§8]; build-time CVE report embedded.
- Exit: `test/detect-selftest.sh` adapted matrix: every simulated event raises its alert; unparseable lines never crash.
- Depends: P4 (log sources), P6 (notifications).

### Phase 10 - Hybrid kernel features: OpenPaX and friends (M)
- Items: enable `50-hybrid.config` on the archvm kernel; flag `m` list from phase 7 tests; IPE policy for the squashfs; reconcile
  OpenPaX log string for alertd; decide Clang/kCFI later [H§2.1, A§1].
- Exit: full app smoke test under the hybrid kernel (LibreWolf with JIT off starts without flag m; any flag-m file is recorded).
- Depends: P7, P9.

### Phase 11 - Global hardened_malloc completion (S-M)
- Items: every long-running process checked; exception list closed or in KNOWN-ISSUES; RAM impact measured (`light` variant for exceptions) [H§4].
- Exit: `malloc-check.sh` reports only allow-listed static binaries.
- Depends: P7 (started in P2).

### Phase 12 - Documentation (M)
- Items: README, `docs/THREAT-MODEL.md` rewrite (host in TCB, fingerprint caveat), `docs/LIVE.md` rewrite, `docs/KNOWN-ISSUES.md`,
  user manual (clock, wallets, clipboard, bridges, image age, update flow), `docs/archvm/CLIPBOARD.md`.
- Exit: every KNOWN-ISSUES entry has an ID and a test or reason; README commands tested from a clean checkout.
- Depends: P8-P11.

### Phase 13 - Release test (L)
- Items: two independent builds compared (reproducibility CI check) [T§1]; sign `image.sha256`; full test plan (section 5) on KVM and
  one TCG boot-and-leak check [T§8 rec.7]; build-time CVE gate; RAM budget run with all apps; `archvm-update` flow test; changelog.
- Exit: all tests green or recorded as KNOWN-ISSUES; image age warning works; unsigned image refused.
- Depends: all.

Critical path: P0 -> P1 -> P2 -> P3 -> P4 -> P5 -> P7 -> P10 -> P13. P6 can run beside P4/P5; P8/P9 after P6.

---------------------------------------------------------------------------------------------

## 5. Test plan

### 5.1 hardarch tests that carry over [H§7]
| Test | Change |
|---|---|
| `installer/run-live-test.sh` harness (monitor + serial socket + screendump) | direct `-kernel` boot, test-flavour serial console, no `live/live` login |
| `test/live-full-test.sh` | keep groups smoke/gui/containers/logs; drop libvirt/images/mon |
| `test/rc/desktop-enforcing.sh` | no LUKS, no `sysadm_t`; file manager and Whisker per D-20/D-31; pipewire rows removed |
| `test/rc/malloc-check.sh` | extend to all processes [H§4] |
| `test/rc/qkkprep.sh` | build-time SUID/mode audit |
| `test/detect-selftest.sh` | matrix for the new alert chain; drop Sigma/Loki rows |
| `test/fullcheck/g01,g03,g04,g07,g10,g11,g13` | g03 = no root/no sudo, g07 = Tor + kill switch, g11 = Tox container, g13 = screendump |
| `test/fuzz/`, `test/stress/` (`vmsh.py`) | optional; fuzz clipboard protocol |
| dropped: `mk-testimg`, `mk-sysimg`, `run-sysimg`, `run-test`, `update-check`, fullcheck g05/g09/g12/g14 | no disk, no pacman |

### 5.2 New tests (each must fail on the old/broken state)
| Test | What it proves | How |
|---|---|---|
| Leak test from host pcap | no packet leaves except TCP to current guard/bridge IPs; no UDP, DNS, IPv6, ICMP, ARP beyond gateway | `filter-dump` pcap + `archvm-leakcheck`; negative run injects a direct TCP/UDP/DNS packet [T§8, A§3.2] |
| Kill-switch test | direct TCP/UDP from an app UID is dropped and logged `ARCHVM-KS-*`; with Tor stopped nothing works; ruleset hash unchanged; no `killswitch off` | in-guest self-test (as non-tor UID), `nft` counters, `dig @8.8.8.8` fails, `curl --noproxy` fails [T§8 rec.5, H§6 item 4] |
| No-root test | no uid-0 login, `su/sudo/pkexec` absent, `find / -perm /6000` empty, `setenforce 0` impossible, `sysadm_r` absent in release | serial test build + release inspection [T§5, H§3.2] |
| DNS/.onion test | system name resolution only via Tor; `.onion` resolves and connects; DNS with Tor down fails | resolve names with Tor up/down; v3 onion fetch [H§7 new tests] |
| Time test | host-start clock works; +-1 h, +-12 h, +-30 h skew; message names clock first; no obfs4 under skew | skew `-rtc base=` in launcher [A§C8, T§C1] |
| Clipboard test | both directions, limits, rate, UTF-8 only, confirmation, disabled when locked, no auto sync | host helper + guest agent scripted [A§7.2] |
| Alert test | each class raises its alert, rate-limited, crash-free on garbage | `archvm-alertd --selftest` + live triggers [A§8] |
| RAM budget | idle desktop + Tor under target; working set (browser, Electrum, Psi+, Tox) fits 4 GB min / 6 GB comfortable; tmpfs upper limit respected | `free`, `smem` in test VM [H§9, A§C3] |
| Per-app Tor test | each app uses only its SocksPort; app with proxy field emptied fails closed | per app [A§1, T§C5] |
| Global malloc test | every process maps hardened_malloc or is listed | [H§4] |
| Build assertions | injected setuid/unit/UID/`.pacnew` fails the build | [T§1] |
| Image verification | tampered or unsigned image refused by launcher; downgrade refused | [T§9] |
| Memory erasure (optional) | canary absent after teardown | `pmemsave`; benefit unverified [T§8 rec.6] |

---------------------------------------------------------------------------------------------

## 6. Risks and open questions (merged)

| # | Risk / question | Sources | Cheapest way to resolve |
|---|---|---|---|
| 1 | X session defects in enforcing mode (no panel/wallpaper, KI-LIVE-008) block the first boot; display without firmware framebuffer needs `DRM_BOCHS` | [H§C14, H§C15, T§C10] | P1/P2 smoke: Xorg modesetting on bochs in a 20-line test before any feature work |
| 2 | Global hardened_malloc: RLIMIT_AS (glycin/bwrap), static Go binaries, PID 1, SHSTK marking, RSS +10-20 % (estimate) | [H§4, H§C6, T§C6] | P2 spike on a no-desktop image; `tools/shstk-closure.py`; measure |
| 3 | LKRG needs modules; value in a guest unverified; `msr_validate` setting | [H§2.3, H§C2] | boot test with LKRG in the guest; compare alerts |
| 4 | Root removal: no way to debug a release image; every `sudo`-based helper needs a replacement | [H§C1, T§C2, A§C9] | build the debug flavour in P2; write verbs list for `archvm_ctl_t` |
| 5 | Rootless podman vs "no setuid" vs userns policy (KI-KH-002); rootful quadlet under enforcing had KI-RC4-001 | [T§C4, H§5, A§C9] | one-day Tox container spike in a P2 image; ask owner (D-02) |
| 6 | Tox over Tor: TCP relays only, slower, old guidance (wiki), qTox settings keys unverified | [A§C5, H§C7, T§C4] | test qTox 1.18.x in container with UDP off; read `settings.cpp` of the pinned tag |
| 7 | Time: Tor tolerance about +-24 h (user report, not spec); exact failure messages and v3 onion behaviour unverified | [A§C8, T§4, T§C14] | skew test matrix (P4); read tor source constant |
| 8 | nft ordering: `redirect` before filter, `oif lo accept`, per-app port control rests on SELinux port types, not nft; ruleset "must be tested" | [A§2.4, T§6] | rule-by-rule tests in P4; counters per rule |
| 9 | IPv6: compile out (Tails) vs `IPV6=y` for nft inet (`30-required.config:50`) | [T§3 rec.6, H§2.1] | build with `IPV6=n`, load the nft inet ruleset; if it works, compile out |
| 10 | Slirp reaches host loopback via 10.0.2.2; whether `filter-dump` shows true guest egress under slirp; tap needs one-time host root | [A§2.4, A§C6, T§8, H§8] | one test with a host listener on 127.0.0.1 and a pcap in P5 |
| 11 | Clipboard is a guest-host data path (SPICE CVE-2020-14355 in hardarch threat model); protocol parser is new code | [H§C9, T§C3] | fuzz the parser; keep text-only/size-capped |
| 12 | Monero: chain too big for RAM; remote node trust; GUI Simple mode uses public nodes; restore height; GUI JIT | [A§1.5, A§C13, T§C7, H§C8] | CLI-first; maintain an onion node list; test restore from seed |
| 13 | LibreWolf: fingerprint class; JIT vs OpenPaX flag m; source for native build; KI-RC2-001 | [A§C1, A§C2, H§C12] | owner decision (D-15); JIT-off pref test; check source options in 7d |
| 14 | Psi+ and unsigned/rolling sources | [A§C4] | pin commit, compare two mirrors, build reproducibly in container |
| 15 | Provenance: qTox signer identity unverified; Emzy fingerprint missing; binaryFate key second source; GPA 0.11.1 signature | [A§1.1, A§1.2, A§1.4, A§1.5] | pin fingerprints from two independent sources at build time; fail on mismatch |
| 16 | SHSTK/CET in guest CPU model unverified; image needs AVX2 (`-cpu host`) | [H§C4] | boot on target host; check `/proc/cpuinfo` flags |
| 17 | Entropy: `random.trust_cpu=off` with `-kernel` boot stalls without virtio-rng | [H§C3] | launcher asserts virtio-rng; boot-time test |
| 18 | Kernel freshness: own kernel means rebuild per CVE; image age warning | [T§C12, H§C11, KI-CVE-002] | monthly rebuild schedule; age check in launcher (P5/P13) |
| 19 | Reproducible build with custom kernel/squashfs | [T§C13] | CI compare in P13; record divergences |
| 20 | Tetragon: Go binary without SHSTK, one bad policy stops it (KI-DET-007) | [H§C10, A§C11] | defer; decide in P9 |
| 21 | Tor start vs NetworkManager race; static profile removes DHCP exception | [T§10, A§2.5] | ordering unit; boot test dumps ruleset before NM |
| 22 | Dependencies not fetched in the reports: Tor wiki transparent-proxy page (403), Tails time page (404), Tails IUK/upgrade design pages (404), `lyrebird` package name, `%include` version, polkit action names, QEMU option spellings, OpenPaX/LKRG log strings, qTox key names, Electrum setting names, `network.dns.blockDotOnion` | [A§C14, T§C14] | read manpages/source of the pinned versions in the phase that uses them |
| 23 | Tails reproducibility, signature scheme, greeter admin mechanics, `05-replace_swapon`, Tails and hardened_malloc unverified | [T§C14] | not needed for implementation; ignore unless relied on |
| 24 | GPL-3: any copied Tails text (prefs, onion-grater-like filters) in a separate directory | [H§C13] | policy in P0 |
| 25 | Wallet/seed loss on poweroff; export path = new guest-host channel | [T§7, T§C7] | UI warnings; D-24 decision |
| 26 | Obfs4/bridges need accurate clock; Snowflake unsupported (UDP) | [T§4, A§2.4] | document in bridge menu |
| 27 | X11 lets any client read other windows/keys (wallets) | [T§6] | accept and document; unverified practical mitigation |

---------------------------------------------------------------------------------------------

## 7. hardarch defects mentioned in the reports (list only)

From [H§ Defects] (file:line as given in the report):
1. `pkgbuilds/lkrg-linux-hardened-custom/01-lkrg.conf:21` names `hardarch-lockdown.service`; the unit is `hardarch-late-lockdown.service`.
2. `README.md:29` says sound is removed from the kernel but `packages/desktop.txt:36-41` installs PipeWire/WirePlumber/pavucontrol/PulseAudio plugin; `docs/KNOWN-ISSUES.md` (KI-FC-012) says "no sound server"; `test/rc/desktop-enforcing.sh:7-8` tests `pactl info`.
3. `README.md:44` and `usr/bin/hardarch-vm:16-17` claim no guest agent/clipboard, true only by default (`clipboard on` enables it, `hardarch-vm:108-119`).
4. `etc/nftables.d/hardarch.nft:61-62` allows host->guest ssh for `vmclip`, which is not in the repository.
5. `docs/THREAT-MODEL.md:49` lists KFENCE in the kernel-exploit row while the hybrid kernel has it off (KI-KH-003).
6. `kconfig/10-remove.config` unsets `CONFIG_SECURITY_IPE` while `kconfig/50-hybrid.config` sets it; works only by merge order (`kconfig/apply.sh:12-13, 24-31`).

Mentioned elsewhere in the reports (also open or unverified in hardarch):
7. `rootfs/overlay-patch.list` is empty and a workaround for KI-011 [H§1.2]; `pkgbuilds/hardarch-config` generates a UEFI var store (KI-RC3-002) [H§1.2].
8. `hardarch_browser.te` comment is garbled ("is IS allowed", lines 47-49) [A§1.6].
9. No KNOWN-ISSUES entry exists for the global-malloc blocker; the RLIMIT_AS problem is untested for a global preload [H§4].
10. KI-RC2-001: container browser shows "profile cannot be loaded" (open) [H§5, H§C12]; KI-RC4-001: rootful podman fails in enforcing `sysadm_t` [H§5].
11. KI-LIVE-008 (no panel/wallpaper in enforcing Live) and KI-LIVE-009 / KI-FC-010 enforcing defects open; KI-LIVE-006/-008 display notes [H§C1, H§C14, H§C15].
12. KI-KH-001: `container_t` and `virtd_t` have `execmem` unconditionally; KI-KH-002: userns denied to `staff_t` [H§3.3, H§5].
13. KI-012: `hardarch-status` needs `sysadm_r`; KI-FC-002: `tetra` needs `sysadm_t`; KI-ST-006: gpg for staff_t [H§3.1, H§3.2].
14. KI-CVE-001: `hardarch-cve-check` (online `arch-audit`) probably never works; KI-CVE-002: frozen snapshot older than several CVE fixes [H§6, H§C11].
15. Tetragon: KI-DET-007 (one invalid policy stops it), KI-DET-002 (memfd exec not matched), KI-ST-012 (python network clients killed), KI-ST-009 (exec from /home gives EPERM), KI-ST-010 (5x fsync cost), KI-004 (Go binary without SHSTK) [H§6, H§C10].
16. KI-002: build server cannot verify SHSTK [H§C4]; KI-ST-008 audit rules immutable (`-e 2`) [H§1.4].
