# archvm research: what Tails does and what archvm should take

Date of research: 2026-12-21. Author: research agent (Sonnet). Scope: ideas and design only.
Tails is GPL-3; this repository is MIT. No Tails code is copied here. Short config lines are
quoted only where needed and are marked "(GPL-3, from Tails)". Everything below is a description
of ideas with a source.

Sources used:
- Repo: `https://gitlab.tails.net/tails/tails` (the old name gitlab.tails.boum.org redirects to it).
  A shallow sparse checkout of `config/`, `features/` was read (read-only, never executed).
  Paths below are relative to that repo. Snapshot is the current `main` as of 2026-12-21
  (Debian 13 "trixie" base, Tails 7.x; the repo carries Tor Browser 16.0.x CI branches).
- Design docs: `https://tails.net/contribute/design/...` (URLs given inline).
- "unverified" marks anything I could not confirm from a fetched source.

Important framing: Tails is a USB-stick OS that runs on bare metal and must work on any hardware
and with any network (Wi-Fi, captive portals, bridges). archvm is a QEMU guest only, for fixed
tasks, replaced as a whole. Many Tails mechanisms exist only because of the first two facts and
can be dropped. A few Tails mechanisms are weaker than archvm's goals ("better than Tails").

---------------------------------------------------------------------------------------------

## 1. Build: live-build layout, reproducibility, signing

### How Tails does it
- Build is driven by Rake + Vagrant + vagrant-libvirt (KVM), inside a throw-away builder VM
  (`https://tails.net/contribute/build/`). Needs Debian trixie or newer on the host, about 20 GB
  in `$HOME`. Entry points in the repo root: `Rakefile`, `run_test_suite`, `config/`.
- The image content is described by a live-build tree (my reading of the layout; the build page
  itself does not name live-build):
  - `config/chroot_local-includes/` : files copied verbatim into the image root (etc/, usr/local/
    lib, usr/share/tails, systemd units under `lib/systemd/system`, sysctl, modprobe, ferm, tor,
    sudoers, polkit). This is where nearly all policy lives and is the main thing to copy as an
    architecture (not as code).
  - `config/chroot_local-hooks/` : numbered shell hooks run inside the chroot at build time
    (e.g. `80-block-network`, `49-generate-sudoers`, `98-remove_unwanted_packages`,
    `99-cache-AppArmor-policy`, `99-set_mtimes`, `99-zzz_check_uids_and_gids`,
    `99-custom-packages-check`). The late hooks are build-time assertions (no stray `.orig` files,
    UID/GID table matches an allow-list, only expected packages present).
  - `config/chroot_local-patches/` : patches applied to packaged files (AppArmor profile tweaks,
    a live-boot patch that drops unneeded tools and drivers from the initramfs).
  - `config/chroot_apt/` : APT pinning (e.g. Electrum pinned to trixie-backports,
    `config/chroot_apt/preferences`), `config/binary_local-hooks/` : hooks for the final image.
  - `config/variables` : single place for the kernel command line (`CMDLINE_APPEND*`),
    `SOURCE_DATE_EPOCH` (from the Debian changelog date), kernel version pin.
- Reproducibility: time-pinned APT snapshots (`APT_SNAPSHOTS_SERIALS`), `SOURCE_DATE_EPOCH` taken
  from the changelog, hook `99-set_mtimes` normalising mtimes, hook `19-clock-epoch` (see section 4)
  (build page + `config/variables` + hooks). Variation options (`dateoffset`, `cpus`, `memory`,
  `cpumodel`) exist to test that two builders get the same bits. I could not load the dedicated
  reproducible-builds page (404); whether the current ISO is bit-for-bit verified by independent
  builders is unverified here.
- Signing/verification: Tails ships images with detached OpenPGP signatures and users verify them
  (browser-side JavaScript check on the download page, or gpg). Details of the current key and
  procedure were not fetched: unverified in this report.

### Why
Build in a clean VM so the host cannot influence the image; pin every input by date so the same
input gives the same output; fail the build when something unexpected appears.

### Recommendation for archvm
1. Copy the layout idea, not the tool: a `rootfs-overlay/` directory (= chroot_local-includes), numbered
   `hooks/NN-name` scripts run in the chroot, and a patches directory. hardarch already builds Arch ISOs
   (archiso); keep archiso's `airootfs` as the overlay and add the numbered post-build assertion hooks.
2. Make assertion hooks first-class: a build fails if (a) any setuid/setgid file is outside an allow-list,
   (b) any systemd unit enabled is outside an allow-list, (c) any network-capable kernel module outside the
   allow-list exists (Tails `80-block-network` does the allow-list approach: block every network driver
   except `veth`), (d) any file has a `.pacnew/.orig`, (e) UID/GID table matches an expected list.
3. Reproducibility: use Arch Linux Archive snapshot date as the single package input (`SOURCE_DATE_EPOCH`
   = snapshot date), pin the archiso/mkinitcpio/squashfs flags (`-mkfs-time`, `-all-time`, sorted file list,
   fixed compression), build twice in two different VMs in CI and compare sha256 of the squashfs.
   The kernel config is archvm-specific, so it must be built reproducibly too (fixed
   `KBUILD_BUILD_TIMESTAMP/USER/HOST`).
4. Because the image is replaced as a whole and only runs in QEMU, signing is simple: publish
   `image.sha256` + a detached signature (minisign or OpenPGP, key fingerprint printed in the README and
   in the repo history). Add a host-side `archvm-verify` script that the launcher runs before every `qemu`
   start (signature + hash), and make the launcher refuse an unsigned image.
5. Also keep the downloads-through-Tor rule: the verification script fetches nothing itself.

---------------------------------------------------------------------------------------------

## 2. Boot and amnesia

### How Tails does it
- live-boot + squashfs + a tmpfs overlay (overlayfs) as the writable layer
  (`https://tails.net/contribute/design/application_isolation/` describes "read-only SquashFS branch
  with a read-write tmpfs branch"). Boot options include `nopersistence noprompt noautologin
  module=Tails` in `config/variables`.
- Swap: no swap is configured; hook `05-replace_swapon` replaces `swapon` (unverified exact content: I
  did not read it; the name and intent are clear). Internal disks are not auto-mounted: udisks policy
  `config/chroot_local-includes/etc/udisks2/` and polkit rule `org.freedesktop.udisks2.open-device` allowed
  only for the active local user (`etc/polkit-1/rules.d/org.boum.tails.rules`).
- Kernel command line (GPL-3, from Tails, `config/variables`): `slab_nomerge slub_debug=FZ mce=0
  vsyscall=none init_on_free=1 mds=full,nosmt page_alloc.shuffle=1 randomize_kstack_offset=on
  efi_pstore.pstore_disable=1 erst_disable spec_store_bypass_disable=on
  systemd.condition_needs_update=no proc_mem.force_override=ptrace`.
- Module blacklists (`etc/modprobe.d/`): bluetooth stack, `mei`/`mei-me`, `pcspkr`, `algif_aead`, `n-hdlc`,
  `dccp sctp rds tipc rxrpc esp4 esp6`, `xt_TEE`, `act_pedit` (the last three were added after 2026
  local-privilege exploits named in the comments: dirtyfrag/dirtyclone and PACKET_EDIT_MEME). Mechanism:
  `install <mod> /bin/true`.
- Sysctls (`etc/sysctl.d/`): `kernel.sysrq=0`, `kernel.kexec_load_disabled=1`, `kernel.kptr_restrict=2`,
  `kernel.yama.ptrace_scope=2`, `kernel.unprivileged_bpf_disabled=1`, `net.core.bpf_jit_harden=2`,
  `vm.unprivileged_userfaultfd=0`, `dev.tty.ldisc_autoload=0`, `fs.protected_fifos/regular=2`,
  `vm.mmap_rnd_bits=32`, IPv6 disabled except loopback, `net.ipv4.tcp_mtu_probing=1`.
- Memory erasure (`https://tails.net/contribute/design/memory_erasure/`): at shutdown most RAM is erased
  by kernel free-poisoning (`init_on_free=1`), not by a custom wiper. To make freed memory actually be
  freed, Tails returns into the initramfs at shutdown (`usr/local/lib/initramfs-pre-shutdown-hook`,
  `usr/share/initramfs-tools/hooks/shutdown`), moves mounts, unmounts the root, deletes the overlay
  upper dir, then `echo 3 > /proc/sys/vm/drop_caches`. `memlockd` pins the needed files in RAM
  (`etc/memlockd.cfg`). A udev watchdog (`tails-shutdown-on-media-removal.service`) triggers the same
  when the USB stick is pulled. Documented limit: some kernel allocations are not poisoned.

### Why
Cold boot and memory-remanence attacks; evidence on disks; physical seizure of the stick.

### Recommendation for archvm
- Since archvm runs only in QEMU, the main "memory erase" is done by the host: the guest RAM is a QEMU
  process. Therefore: (a) boot QEMU with no disk at all (`-drive` only the read-only image, `-snapshot`
  not needed), `-overcommit mem-lock=on` or `-realtime mlock=on` so guest RAM never reaches host swap, and
  host `vm.swappiness`/encrypted swap documented, (b) on shutdown the QEMU process exits and the kernel
  frees the pages; for host-side zeroing add `init_on_free=1` on the host (document; archvm cannot force
  the host), (c) also keep `init_on_free=1 init_on_alloc=1 page_alloc.shuffle=1 slab_nomerge
  randomize_kstack_offset=on vsyscall=none` in the guest (a guest kernel poisons its own freed memory
  before it hands the pages back with the balloon device, if any; disable the balloon otherwise).
- Take the whole Tails cmdline above. Add: `lockdown=confidentiality` (or integrity) , `module.sig_enforce=1`
  with `CONFIG_MODULE_SIG` or, better, a monolithic kernel with `CONFIG_MODULES=n` (the requirement already
  says "remove every module that is not needed"; a QEMU-only kernel with virtio drivers built in has no
  reason to load modules, which makes all `install /bin/true` blacklists unnecessary). Keep `kernel.modules_disabled=1`
  as a sysctl fallback if a modular kernel is used.
- `mds=full,nosmt`, `mce=0`, `erst_disable`, `efi_pstore` are bare-metal items; in a guest the CPU mitigations
  are decided by the host CPU flags. Keep `mitigations=auto,nosmt` only if the guest has more than one vCPU
  with SMT exposed; otherwise unverified benefit.
- Copy the sysctl list one-to-one, and add `kernel.dmesg_restrict=1`, `net.core.bpf_jit_harden=2`,
  `kernel.perf_event_paranoid=3`, `kernel.unprivileged_userns_clone=0` (or `user.max_user_namespaces=0` if
  no app needs user namespaces; podman rootless needs them: see conflicts), `kernel.yama.ptrace_scope=3`
  (stricter than Tails' 2), `vm.mmap_min_addr=65536`.
- Module/kernel-config removal of audio, video (DRM except one simple framebuffer), Bluetooth, USB mass
  storage, SCSI except virtio-blk, NFS/CIFS, firewire, DCCP/SCTP/RDS/TIPC, `xt_TEE`, `act_pedit`,
  `algif_*`, `esp4/6`, `rxrpc` is exactly the same list as Tails' blacklist, but done at compile time.
- No swap, no zram, no hibernation: `CONFIG_SWAP=n`, `CONFIG_HIBERNATION=n`, `CONFIG_KEXEC=n`.
- No internal disks: the guest has no virtio-blk besides the image (read-only). Mount `/` as squashfs +
  tmpfs overlay (mkinitcpio `archiso` hooks already do this).
- Do not implement the initramfs shutdown dance; it is a bare-metal feature. Instead make power-off immediate:
  the launcher kills the QEMU process on guest poweroff, and the guest needs no clean shutdown.

---------------------------------------------------------------------------------------------

## 3. Network

### 3.1 Tor configuration (`config/chroot_local-includes/etc/tor/torrc`)
(GPL-3, from Tails, short excerpt of directives, not the whole file):
`SocksPort 127.0.0.1:9050 IsolateDestAddr IsolateDestPort`; a second `SocksPort 127.0.0.1:9062` with the
same flags for Tails-internal tools; a third `9063 NoIsolate*` for the updater; a fourth SocksPort
`10.200.1.1:9050 IsolateSOCKSAuth KeepAliveIsolateSOCKSAuth` inside the Tor Browser namespace;
`ControlPort 127.0.0.1:9052`; `DNSPort 5353` + `AutomapHostsOnResolve 1` + `AutomapHostsSuffixes .exit,.onion`;
`TransPort 127.0.0.1:9040 IsolateDestAddr IsolateDestPort`; `Sandbox 1` (turned off by
`tor-pt-configuration-helper` only when a pluggable transport is configured); `DisableNetwork 1` at start
(set to 0 only by the Tor Connection assistant once the user has chosen); `AvoidDiskWrites 1`;
`Log notice syslog`.

Key design points:
- Stream isolation is per-destination (`IsolateDestAddr/Port`), plus SOCKS-auth isolation only for Tor Browser
  (each tab group gets its own circuit via the browser's own SOCKS username). Other apps share the default
  circuit class per destination.
- TransPort is used as a safety net: all outgoing TCP of the user `amnesia` is redirected to 9040 (nat
  OUTPUT, see below), so an app that ignores its proxy setting still goes through Tor
  (`https://tails.net/contribute/design/Tor_enforcement/`, "Transparent Proxy"). Cost: no per-app
  isolation for those apps and applications that leak a hostname in cleartext are not noticed.
- DNS: `/etc/resolv.conf` points to 127.0.0.1; NetworkManager is told `dns=none`
  (`etc/NetworkManager/conf.d/dns.conf`); nat OUTPUT redirects UDP/53 to Tor's DNSPort 5353; resolved
  `.onion` and automapped addresses come from `127.192.0.0/10` and are redirected to TransPort.
- Control port is never directly reachable by the user: `onion-grater` (a filtering proxy on 951,
  config `etc/onion-grater.d/*.yml`) lets each app see only the commands it needs (Tor Browser: `SIGNAL NEWNYM`,
  `GETINFO circuit-status ...`, `ONION_CLIENT_AUTH_ADD`, STREAM/CIRC events limited to its own streams).
  In the latest tree, Tor Browser runs in its own network namespace (`usr/local/lib/tails-create-netns`,
  `tails-create-netns.service`) and talks only to `10.200.1.1:9050` and the filter on 951.

### 3.2 Firewall (`etc/ferm/ferm.conf`, iptables via ferm; there is no nftables)
(GPL-3, from Tails; summary.)
- Default policy DROP in INPUT, OUTPUT and FORWARD for IPv4; established inbound allowed; loopback allowed.
- OUTPUT is an allow-list by UID owner:
  - `debian-tor`: any NEW TCP and UDP/53 (Tor must reach guards/bridges).
  - `amnesia`: only loopback TCP (SOCKS 9050), TransPort, DNS 53/5353; control port 9052 explicitly rejected
    for `amnesia`; own LAN (RFC1918) allowed but with DNS, NetBIOS names rejected.
  - Service users (`_apt`, `proxy`, `htp`, `tails-upgrade-frontend`, `tails-iuk-get-target-file`) are each
    granted exactly one SocksPort. The user `clearnet` can use the real network (only for captive-portal
    check, and it runs the Unsafe Browser namespace) but not loopback, so it cannot touch Tor.
  - Everything else: LOG ("Dropped outbound packet") + REJECT (log is a leak monitor, see section 8).
- NAT OUTPUT: `.onion` automap range -> 9040; UDP 53 -> 5353; all of `amnesia`'s non-LAN TCP -> 9040.
- Mangle FORWARD sets TTL on the clearnet veth to hide the Unsafe Browser from LAN fingerprinting.
- IPv6: all policies DROP, only the accessibility bus on loopback allowed; sysctl also disables IPv6.
- Non-TCP is dropped (Tor carries only TCP). `RELATED` is accepted only for ICMP on loopback.
- The source states IPv6 transport to Tor is unsupported (issue 20490, Tor_enforcement page).

### 3.3 Tor Connection assistant (TCA), bridges, captive portal
- Tor starts with `DisableNetwork 1`. NetworkManager dispatcher `etc/NetworkManager/dispatcher.d/10-tor.sh`
  restarts tor@default on interface up (works around Tor issue 1247) and starts TCA; Tails waits until
  `DisableNetwork` is 0 (user has configured bridges or "connect directly").
- TCA gives: direct, obfs4/webtunnel/Snowflake bridges, custom bridges, captive-portal detection via the
  `clearnet` user (`tca-portal.service`, `etc/tails-get-network-time.conf` points to the Fedora hotspot
  URL), then offers the Unsafe Browser for the portal login and clock setting.
- Unsafe Browser: separate netns with real network, no loopback, red theme, tmpfs overlay
  (`https://tails.net/contribute/design/Unsafe_Browser/`). Known issue: D-Bus/dconf access lets the
  AppArmor sandbox be bypassed (same page).

### Recommendation for archvm
1. Keep the architecture, replace the mechanisms:
   - Guest has one NIC (virtio-net) with a fixed address on a QEMU user-mode (slirp) or tap network; no DHCP
     lease surprises. NetworkManager stays (owner's requirement) but with `dns=none`, `[main] plugins=keyfile`,
     no MAC randomisation needed (virtual MAC), `ipv6.method=disabled`, and the only profile a static one.
   - One `nftables` ruleset (inet table, `policy drop` in input/output/forward) with a **UID allow-list**
     identical in spirit to ferm.conf: only the `tor` UID may open NEW TCP to the outside, all application
     UIDs may reach only `127.0.0.1` SocksPorts/DNSPort/TransPort. Use `meta skuid` rules in `output`, and
     `nat output` redirect for DNS (53 -> DNSPort). Use `ct state` instead of `RELATED`; drop RELATED except
     ICMP on `lo`. Log+reject everything else with a `limit rate` log prefix `archvm-leak:`.
   - Kill switch: the final rule is a drop; add a second, independent check on the host (see section 8).
   - LAN: Tails allows RFC1918. archvm should block it entirely (the only "LAN" in a QEMU guest is the
     host/gateway, which is the attack surface). No Unsafe Browser, no captive-portal, no clearnet user. If
     the host network needs a login, the owner does it on the host before starting the VM.
2. Use SocksPort isolation per application, not TransPort by default. Concretely a SocksPort per app
   (`SocksPort 9050 IsolateClientAddr` is useless on loopback; use separate ports): browser 9150
   (`IsolateSOCKSAuth`), Electrum 9151, Monero 9152, Psi+ 9153, Tox container 9154, system/other 9050. This
   removes the Tails weakness that TransPort circuits are shared per destination only. Keep TransPort and
   DNSPort only as a safety net for the `.onion`/DNS of the whole system (owner: "all name resolution of the
   whole system through Tor"): nat output redirect of `udp/53` and `tcp/53` to DNSPort, `AutomapHostsOnResolve`.
   Do NOT redirect application TCP to the TransPort as a convenience; instead reject direct TCP from app UIDs,
   so a mis-configured app fails loudly instead of silently using a shared circuit (this is the principal
   difference from Tails; Tails chose silent redirection for compatibility with unmodified apps).
3. Control port: copy the onion-grater idea. A tiny filter (Python, unprivileged UID) that exposes only
   `SIGNAL NEWNYM`, `GETINFO circuit-status/net/listeners/socks` to the panel "Tor switch" widget. The
   Tor switch menu (owner requirement) must not give apps cookie access to the real control port.
4. Bridges: archvm in QEMU needs a way to configure bridges without the TCA GUI. Provide a `torrc.d/bridges`
   read from a one-way host-to-guest config channel (QEMU `-fw_cfg` or a read-only virtio-9p/drive with the
   file) at boot, plus the panel switch to enable/disable `DisableNetwork`. Keep `Sandbox 1` (no PT) when
   possible; with obfs4/snowflake Tails drops the Sandbox (see torrc comment), so decide bridge usage
   consciously. Pluggable transport binaries must be confined by SELinux (own domain, may only connect out).
5. Torrc extras worth considering: `ClientOnly 1`, `SafeSocks 1`, `TestSocks 1`, `WarnPlaintextPorts`,
   `ClientUseIPv6 0`, `HardwareAccel 0`, `DataDirectory` on tmpfs (ram only), `DisableDebuggerAttachment 1`.
6. Kernel: disable IPv6 (CONFIG_IPV6=n) rather than the sysctl alone, and compile out `nf_conntrack`
   helpers, raw sockets for non-root, packet sockets.

---------------------------------------------------------------------------------------------

## 4. Time

### How Tails does it
(`https://tails.net/contribute/design/Time_syncing/`)
- Start: if the user consents, the clock is first set from a clearnet hint (the captive-portal check against the
  Fedora hotspot URL, in `etc/tails-get-network-time.conf`; run as the `clearnet` user). Then Tor starts; the
  user can set the time manually if Tor fails; once Tor works, **HTP** (htpdate, Perl, `usr/local/sbin/htpdate`,
  `lib/systemd/system/htpdate.service`) refines the clock over Tor.
- HTP reads the HTTP `Date` header of HTTPS servers from three pools (`etc/default/htpdate.pools`): one random
  server per pool, median of three, abort if too many in one pool fail (`--allowed_per_pool_failure_ratio 0.34`),
  minimum step 1 s. Certificates with a future NotBefore are accepted (the clock may be behind) but NotAfter is
  checked. The hardware clock is not written, `hwclock` is disabled at shutdown.
- NetworkManager dispatcher `20-time.sh` re-triggers the notifier; `10-tor.sh` starts htpdate only once (a
  `/run/htpdate/success` flag).
- Floor for the clock: build-time hook `config/chroot_local-hooks/19-clock-epoch` touches `/usr/lib/clock-epoch`
  with `SOURCE_DATE_EPOCH`; systemd (PID 1) refuses to run with a clock earlier than that file's mtime and sets the
  clock to it (comment in the hook).
- Outcome statement of the design page: "Tor won't bootstrap if the clock is wrong".

### What Tor tolerates (answer to "manual clock")
From the Tails design page: with a direct connection or an ordinary bridge the clock may be off by roughly
**+-24 hours**; with **obfs4 bridges** only a few hours; old onion service clients (<0.2.3.7) 30 minutes
(Time_syncing page). From the Tor directory spec
(`https://spec.torproject.org/dir-spec/client-operation.html`): a "reasonably live" consensus is one that expired
less than 24 hours ago, and a client without a live consensus uses the latest reasonably live one. The consensus is
valid for about 3 hours (valid-after to valid-until: unverified in the fetched text; known from dir-spec in general).
Consequences for a manually set clock:
- Behind the real time by more than ~24 h: the downloaded consensus has valid-after in the future; Tor logs "consensus
  is not yet valid" and does not bootstrap (unverified wording).
- Ahead of real time by more than ~24 h: the fresh consensus looks too old; Tor does not bootstrap
  (unverified wording; behaviour follows from the 24 h reasonably-live rule).
- TLS certificate checks between relays are lenient about clock skew because relays use self-signed link certificates
  with wide validity, but clients check them against `now` (unverified in detail).
- Hidden services: the descriptor time period is derived from the clock (v3 uses 24 h periods and a shared random
  value); skew of more than about one hour can make the onion service lookups use the wrong hash ring position and fail
  (unverified; the Time_syncing page only gives the 30 min figure for very old clients).
- X.509 for websites (Electrum servers over TLS, LibreWolf HTTPS, Monero remote nodes): a wrong clock breaks or
  weakens validation. NotBefore/NotAfter windows are usually months, so +-few hours is fine; a year off is not.
- Application-level: Electrum checks server timestamps/headers (unverified); XMPP TLS and Tox are tolerant;
  `gpg` refuses signatures "from the future".

### Why Tails syncs
Users' hardware clocks are often wrong (Windows keeps local time in the RTC; Tails assumes UTC), and a tight clock
helps browser anonymity (timezone/time fingerprinting).

### Recommendation for archvm
- The owner wants no time sync and a manual clock. That is workable if the clock is within a few hours of true
  UTC: set it from the host at VM start with QEMU `-rtc base=utc,clock=host` (or `-rtc base=<time>`) so the guest
  already starts correct without any guest-side network time code. This is a host-to-guest property, not a
  network sync, and does not touch Tor. Offer a panel dialog "set clock" for manual changes.
- Keep a build-time clock floor like Tails' `clock-epoch` (systemd's `/usr/lib/clock-epoch` mtime is the build date).
  Also add a ceiling check: if the clock is before the build date, show a warning; if after, accept.
- If Tor does not bootstrap, the panel must say "check the clock" first (the single most common cause) and show the
  tor log line. Do not let Tor retry silently.
- Do NOT use obfs4 unless the clock is within a few hours (Time_syncing page). Webtunnel/Snowflake: unverified tolerance.
- Browser fingerprint: LibreWolf with `privacy.resistFingerprinting` pins the timezone to UTC; set `TZ=UTC` system
  wide (Tails does `timezone=Etc/UTC` on the cmdline).
- Residual risk: a manual clock is more distinctive than a synced one only if it is wrong by seconds to minutes;
  document that the owner should keep it right to the minute, UTC.
- Optional later: adopt the HTP idea only as a manual "check clock over Tor" command (3 pools, median), never as a
  daemon. That respects the requirement and gives a verified read-out.

---------------------------------------------------------------------------------------------

## 5. Privileges

### How Tails does it
- A single unprivileged user `amnesia` (UID 1000; `etc/live/config.d/username.conf`, `LIVE_USERNAME=amnesia`);
  live-config's own `sudo` and `policykit` modules are disabled (`LIVE_NOCONFIGS=",sudo,policykit"` in
  `etc/live/config.d/noroot.conf`) so there is no default passwordless sudo.
- Administration password: off by default; set optionally on the greeter screen (unverified details: I did not
  fetch the greeter source). sudoers is not hand-written but generated at build time from TOML files
  (`etc/generate-sudoers.d/*.toml`, hook `49-generate-sudoers`) listing each allowed command with the exact allowed
  env vars and arguments, plus a mandatory `reason` text; global `etc/sudoers.d/always-ask-password`
  (`timestamp_timeout=0`).
- polkit rules (`etc/polkit-1/rules.d/`) are minimal: allow `amnesia` udisks open-device when active+local; allow
  starting `gnome-session.target`; deny Wi-Fi sharing; plus rules for CUPS/Thunderbird/NetworkManager (file names only,
  contents not read).
- Service accounts per function (`06-adduser_htp`, `06-adduser_clearnet`, `07-adduser_tails-install-iuk`,
  `debian-tor`): each has its own UID so the firewall can allow it by owner (section 3).
- Root still exists: PID 1, tor control filter, systemd-system. There is no "no-root" design.

### Recommendation for archvm
- The owner wants root removed. Do it in layers; true "no uid 0 at all" is impossible for PID 1 and for starting Tor
  (the kernel and systemd need uid 0 until services drop privileges). Practical definition:
  1. `root` account locked (`!` in shadow), no password anywhere, `/etc/shadow` without usable hashes, no `su`, no
     `sudo`, no polkit admin rules (`polkit` allow nothing for admin identities), no `login` as root, `ssh` removed.
  2. One interactive user `archvm` (no uid 0, no sudo, no setuid binaries): `find / -perm /6000` is empty except
     what the build assertion allow-list names (remove `su`, `mount`, `umount`, `passwd`, `newgrp`, `pkexec`).
  3. SELinux in enforcing with no `unconfined_t`: the user logs in as `user_u`/`staff_u`-like confined role without
     `sysadm_r` transition; build omits `sysadm_r` and `unconfined_r` entirely (`semodule -r unconfined`). Booting with
     `selinux=1 enforcing=1` hard-coded, `CONFIG_SECURITY_SELINUX_DEVELOP=n` so `setenforce 0` is impossible
     (kernel-build option; verify the exact option name against the kernel source).
  4. No way to become root at runtime means no runtime changes: all configuration is baked into the image and
     changes mean a new image (this matches "image replaced as a whole").
  5. Debug path: a separate "debug" image build flavour that does have a root console, never the default; marked in
     the boot banner.
- From Tails take: generated allow-lists with required justifications (adapt: each SELinux allow-rule or transition
  lives in a `.te` file with a comment), per-function UIDs for firewall matching, `timestamp_timeout=0` is moot.
- Keep a systemd `--user` manager for the desktop session. Tails' own system uses `run-with-user-env` shims to talk to
  the user manager from root hooks (dispatcher scripts); archvm should avoid root-to-user shims by using system-level
  units with `User=`.

---------------------------------------------------------------------------------------------

## 6. Application confinement (AppArmor in Tails, SELinux for archvm)

### How Tails does it (`https://tails.net/contribute/design/application_isolation/`)
- Main goal: filesystem isolation (e.g. a PDF reader cannot read the GnuPG keyring). AppArmor also mediates mounts,
  signals, user namespaces. Unix sockets and D-Bus are not yet in the isolation goals as of Tails 7.x / Debian 13.
- Profile sources: Debian packages, `apparmor-profiles(-extra)`, Tails' torbrowser-launcher repo, and
  `config/chroot_local-includes/etc/apparmor.d/` (in the checkout only OnionShare profiles remain there).
  Patches in `config/chroot_local-patches/apparmor-*.diff` adjust Tor, Pidgin, cupsd and add aliases so that rules for
  `/home/amnesia` also match the overlay paths under `/lib/live/mount/overlay`
  (`etc/apparmor.d/tunables/alias.d/tails`, `.../home.d/tails`). Hook `99-cache-AppArmor-policy` pre-compiles the
  policy at build time to avoid slow boots.
- Status per app (same page): Tor Browser confined by AppArmor since 7.8 **and** in a Flatpak (bubblewrap) with
  `xdg-dbus-proxy`; filesystem access mostly via portals; the Flatpak metadata
  (`usr/share/tails/build/flatpak/org.boum.tails.TorBrowser/metadata`, GPL-3 from Tails) shares `network`, `ipc`, X11/
  Wayland, `dri` and talks only to a short list of session-bus names. Thunderbird, OnionShare, Evince, Pidgin:
  "sandbox is ineffective" because of D-Bus session and dconf access (written in the page itself). cupsd: probably
  escapable to root. "Everything else generally runs unconfined, which the page calls a problem."
- Electrum is not mentioned on the isolation page and no Electrum profile is in the checked tree: it runs as
  `amnesia` unconfined (derived from absence; unverified for AppArmor files elsewhere).
- Known escape routes: unmediated D-Bus session bus (can ask systemd to start units), dconf writes.

### What each archvm application needs and a SELinux sketch
SELinux model: one type per application (`archvm_browser_t`, `archvm_electrum_t`, `archvm_psi_t`, `archvm_tox_t`,
`archvm_gpa_t`, `archvm_monero_t`, `archvm_editor_t`), one private home subtree per type
(`~/.librewolf`, `~/.electrum`, ... labelled `archvm_<app>_home_t`), MCS categories per app for extra separation, and
a network rule per type: `allow archvm_browser_t self:tcp_socket { create connect ... }` plus
`corenet_tcp_connect` only to the `tor_socks_port_t` label of that app's port. Port types: label each SocksPort
(9150..9154) with its own port type so the kernel check "this domain may connect to this port only" gives
per-app isolation in addition to nftables. A shared minimal "X client" interface (X11 socket for XFCE; Wayland is not
used in the plan) is the weak point: X11 lets any client read other clients' windows and keystrokes. Mitigate with
one X display per trust level? Not feasible for XFCE; accept and document, or run sensitive wallets with the
Xsecurity extension disabled. (unverified practical choice.)

| App | Needs | SELinux sketch |
|---|---|---|
| LibreWolf (through Tor, .onion) | network to its SocksPort only (no direct), X11, own profile dir, `Downloads` write, fonts, `/proc/self`, GPU not needed (no video), JIT (execmem) | `archvm_browser_t` with `execmem` allowed (JS JIT), user namespaces only if Firefox sandbox needs them (set `security.sandbox` accordingly), no `ptrace`, no access to other app homes, `dbus` limited to a private session bus or none. Firefox/LibreWolf in Tails (Tor Browser) uses a bubblewrap Flatpak: archvm gets the same effect from SELinux without a container |
| Electrum | SocksPort 9151, X11 (Qt), wallet dir, no other network | `archvm_electrum_t`, only `name_connect` to its SocksPort type, wallet file label `electrum_wallet_t`, no `execmem` unless Qt needs it |
| Psi+ | SocksPort 9153 for XMPP, Qt/X11, own history dir, GnuPG access via gpg-agent socket? (optional) | `archvm_psi_t`; allow to talk to `gpg_agent_t` socket only if OpenPGP in XMPP is required |
| GPA | gpg-agent socket, `~/.gnupg`, X11/GTK; no network | `archvm_gpa_t`; **no** network sockets at all; owns `gnupg_home_t` read/write |
| Monero client (monero-wallet-gui or CLI) | SocksPort 9152, large wallet/blockchain dir, Qt/X11 if GUI, daemon connection through Tor | `archvm_monero_t`, JIT/QML may need `execmem`; blockchain on tmpfs is huge (many GB): note remote-node mode is the only realistic choice in RAM |
| Tox in podman | container isolation, UDP/TCP: Tox uses UDP, which Tor cannot carry | see conflicts; if Tox is TCP-relay-only through Tor, run it as `container_t`-style type with its own netns and only the SocksPort (podman `--network=none` + a `socat` bridge to the SocksPort, or `pasta` restricted by nftables) |
| text editor | no network | `archvm_editor_t`, no network classes at all |

Concrete steps:
1. Start from the Fedora/RHEL SELinux reference policy shape used by the hardarch work (`staff_u` enforcing) and replace the
   `unconfined_*` interfaces; write one module per app with `corenet` rules naming only the app's own port type.
2. Make dconf/D-Bus problems impossible rather than mediated: run **no** session D-Bus for apps that don't need one, or a
   per-app `dbus-broker` instance; do not give any app `dbus-session` access to the user bus. This is exactly the escape route
   the Tails page names ("unmediated D-Bus session bus ... dconf write access is a complete sandbox escape").
3. Use `systemd` units for each app launch with `User=archvm` and `SELinuxContext=` so the domain transition happens at
   launch from the panel/menu (`systemd-run --user -p SELinuxContext=...` is allowed because the user manager is confined).
4. Add `NoNewPrivileges=yes`, `ProtectSystem=strict`, `PrivateTmp=yes`, `RestrictAddressFamilies=AF_UNIX AF_INET` on every
   service (Tails' `htpdate.service` shows the pattern: `CapabilityBoundingSet`, `PrivateDevices`, `ProtectHome`, `ProtectSystem`).
5. Tails' per-flavour polish worth copying: a separate window/theme for the one application that must reach clearnet (not needed
   in archvm because the Unsafe Browser is dropped).

---------------------------------------------------------------------------------------------

## 7. Electrum in Tails

- Wrapper `config/chroot_local-includes/usr/local/bin/electrum` (Python): warns if the Persistent Storage Electrum feature is
  off ("all of Electrum's data will be lost"), shows an optional donation prompt, then `exec`s `/usr/bin/electrum`.
  Electrum comes from Debian trixie-backports (`config/chroot_apt/preferences`, to drop Qt5).
- Tor setup comes from the default config skeleton `config/chroot_local-includes/etc/skel/.electrum/config`
  (GPL-3, from Tails): `"proxy": "socks5:localhost:9050"`, `"auto_connect": true`, `"check_updates": false`, `"server": ""`.
  So Electrum is told to use the SOCKS proxy explicitly (not the TransPort redirection) and update checks are off.
- Test: `features/electrum.feature` is tagged `@check_tor_leaks` (all Internet traffic only through Tor; see section 8).
- No AppArmor profile found for Electrum in the tree (unverified).

### Recommendation for archvm
- Ship a read-only default `config` in `/etc/skel` equivalent with `proxy: socks5:127.0.0.1:9151:<user>:<pass>`
  (Electrum supports a SOCKS user/password, which also gives IsolateSOCKSAuth), `check_updates: false`,
  `auto_connect: true`, and consider `oneserver: false`. Start with `--proxy socks5:...` on the command line from the
  launcher so a bad config file cannot override it.
- Preseed no `server` and let the owner pick one or several onion Electrum servers. The wallet has to be imported
  through the one-way clipboard/host channel since nothing persists; add a clear "wallet lost on poweroff" warning
  (Tails does this).
- Avoid Electrum's built-in update and "exchange rate" lookups (those use plain HTTP to third-party APIs through the proxy;
  disable the `use_exchange_rate` to reduce metadata; unverified setting name).
- For Monero: wallets over Tor use `--proxy 127.0.0.1:9152` (monero-wallet-cli/gui `--proxy` / `--daemon-address` onion).
  Take the Tails idea: configure through a read-only config file and check by the leak test.

---------------------------------------------------------------------------------------------

## 8. Automated test suite

### How Tails does it
- `features/*.feature` (Cucumber/Ruby), steps in `features/step_definitions/*.rb`, helpers in `features/support/helpers/`,
  config in `features/support/config.rb`, runner `run_test_suite` in the repo root. The system under test runs as a
  libvirt/QEMU VM (`features/support/helpers/vm_helper.rb`), controlled through a remote-shell service inside the guest
  (`tails-autotest-remote-shell.service`) and screen automation (Sikuli/OpenCV images in `features/images/`, `dogtail`,
  `screen.rb`).
- Leak check (the key idea): scenarios tagged `@check_tor_leaks` get a `Before` hook that starts `tcpdump` on the
  libvirt virtual network bridge (`features/support/helpers/sniffing_helper.rb`: `tcpdump -n -U --immediate-mode -i <bridge>
  -w <pcap>`; `features/support/hooks.rb`, Before/After `@check_tor_leaks`). The `After` hook stops the capture and, **if
  the scenario passed**, calls `assert_no_leaks(pcap, allowed_hosts, allowed_dns_queries)`
  (`features/support/helpers/firewall_helper.rb`):
  1. `tshark -T json` extracts for each packet: Ethernet/IP/IPv6 src and dst, ports, protocol, `dns.qry.name`.
  2. Every destination `(address, port)` must be in the allowed list = the Tor relays the test run knows it used (guards/
     bridges/directory authorities from the Tor state and consensus: `all_tor_hosts`,
     `allowed_hosts_under_tor_enforcement` in `features/support/helpers/misc_helpers.rb`) plus per-scenario extras.
  3. Every DNS query name must be in the scenario's allow-list (normally empty).
  4. Failure raises `FirewallAssertionFailedError` listing the offending flows. `debug_useless_dns_exceptions` warns about
     allow-list entries never used (keeps allow-lists tight).
- The test VM is powered off after each scenario so stray packets do not leak into the next capture; the Tor service is stopped
  first so TCP RSTs to guards do not confuse the check.
- Other test areas relevant to archvm (feature file names seen): `erase_memory.feature` (memory erasure checks by dumping
  RAM), Tor connection/bridges, electrum, thunderbird, time, `tails-autotest-*` systemd units that exist only in test images.

### Recommendation for archvm (QEMU on the host)
1. Capture on the host: run QEMU with `-netdev tap` (or `-netdev socket`/`-object filter-dump,id=f1,netdev=n0,file=/path/x.pcap`).
   `filter-dump` is QEMU-native and needs no root and no bridge: it writes every frame to a pcap. Use it for all runs; that makes
   the leak check available to the owner at any time, not only in CI.
2. Check with `tshark` or, to avoid the heavy dependency, a small Python reader using `-I`/stdlib on the pcap: the allowed set is
   only `(guest IP -> {relay IP:port from the tor state file `cached-microdesc-consensus` + the configured bridges})`. Everything else (any
   UDP, any DNS, any non-TCP, any IPv6, ARP only to the gateway, DHCP only at boot or none) fails.
   Strict form: with a fixed guest IP and slirp/tap, all frames must be TCP to a *current guard* only; the number of distinct
   destination IPs should be at most the guard set plus bridge. This is stronger than Tails because archvm has exactly one egress path.
3. Live leak monitor (owner: "monitoring of traffic leaks"): the host launcher keeps a small watcher process that reads the same
   pcap/`filter-dump` stream and raises a host desktop notification and **kills the VM** on the first violating packet.
4. Add an in-guest second line: the nftables LOG rule (section 3) with a journald/`ulogd` consumer that the panel shows as red.
5. Tests without images: use `qemu-system-x86_64 -serial` + a guest agent (virtio-serial) for commands, and QEMU monitor
   `screendump` + OCR/templates for the GUI parts. Keep the suite small: boot, Tor bootstrapped, each app starts and reaches
   its service through its own SocksPort, `curl --noproxy` fails, `dig @8.8.8.8` fails, IPv6 fails, `.onion` resolves, the memory-
   leak test below, `find / -perm /6000` allow-list, `sestatus` enforcing, `id` has no root.
6. Memory erase test (Tails `erase_memory.feature`): in archvm, test on the host by dumping guest RAM (`dump-guest-memory` or
   `pmemsave`) after shutdown requests and grepping for a canary string; only meaningful if the guest is still running at the
   dump (poweroff case: dump just before the QEMU quit). Unverified whether the guest-side poison test is worth it, since the
   host owns RAM.
7. CI: run under TCG without KVM on the CI host (slow but possible); boot-and-leak check only, per release.

---------------------------------------------------------------------------------------------

## 9. Upgrades

### How Tails does it
- Incremental upgrade kits (IUK) and automatic upgrades over Tor with signature checks, plus manual full re-install
  (the dedicated design page URLs I tried returned 404; details unverified). Repo users/units: `06-adduser_tails-upgrade-frontend`,
  `07-adduser_tails-install-iuk`, ferm rule giving `tails-upgrade-frontend` SocksPort 9050/9062 and a separate SocksPort
  9063 without isolation so the circuit to the Mirrorbits download mirror is reused (`etc/tor/torrc`).
- The warning page tells users to install only from a trusted OS (`https://tails.net/doc/about/warning/`).

### Recommendation for archvm
- Live-only, image replaced as a whole: no in-image updater at all. The host launcher is the updater:
  `archvm-update` fetches over Tor (host-side, `torsocks`) the new `image` + `image.sig` + `SHA256SUMS`, verifies the signature
  with the key pinned in the launcher, keeps the previous image for rollback, and refuses downgrades (monotonic version number
  in the signed manifest, checked against the last accepted version on the host).
- No `apt`/`pacman` in the image (remove package manager, `/var/lib/pacman`, `/etc/pacman.d`), no updater user, no extra SocksPort.
- Publish a changelog with each CVE fixed, Tails style; builds are time-based so a stale image is dangerous: the launcher shows the
  image age and warns after N days (Tails shows "your Tails is out of date" similarly; unverified UI detail).

---------------------------------------------------------------------------------------------

## 10. Known weaknesses and past incidents (relevant to archvm)

From `https://tails.net/security/` (titles and dates only; causes inferred from slugs, so unverified):
- 2019-06-20 "Critical security vulnerability in Tails 3.14.1"; 2019-05-04 "Tor Browser not safe without manual action"
  (NoScript); 2020-11-11 "JavaScript vulnerability in Tor Browser"; 2022-05-24 "Serious security vulnerability in Tails 5.0";
  2023-06-14 "Weak cryptographic parameters in LUKS1" (persistence); 2023-11-15 "Possible remote attack on onion services";
  2015-05-07 "Claws Mail leaks plaintext of encrypted emails to IMAP server"; 2023-11-10 audit of Persistent Storage and Tor integration.
  A series "Known security vulnerabilities in Tails 7.x" lists releases 7.12 to 7.19, i.e. frequent browser and kernel CVEs.

From the design pages and repo (primary sources):
- Sandboxes are often ineffective in Tails: D-Bus session and dconf access defeat AppArmor profiles of Thunderbird, OnionShare,
  Evince, Pidgin; unmediated user-bus access allows arbitrary code execution
  (`https://tails.net/contribute/design/application_isolation/`). Most other apps are unconfined. -> archvm: no session bus for apps.
- The Unsafe Browser's AppArmor/bwrap sandbox is "reasonable effort" only; D-Bus and dconf escape (Unsafe_Browser page).
- LAN is open and mostly not routed through Tor; time check by a clearnet fetch to a hotspot URL; IPv6 not supported
  (Tor_enforcement page). -> archvm: block LAN, no clearnet fetch, IPv6 compiled out.
- Memory erasure is best effort: "some kernel memory allocations are not poisoned and some kernel memory is not erased on shutdown"
  (memory_erasure page). In a VM the host also holds RAM.
- Tails in a VM: "the host can see everything", host swap may keep traces, MAC anonymisation does not apply
  (`https://tails.net/doc/advanced_topics/virtualization/`). archvm is exactly this case, by design, so the host is in the trusted
  computing base. The requirements must say so.
- Kernel LPE exploits keep appearing; Tails adds module blacklists in reaction (2026 `xt_TEE`, `act_pedit`, `esp4/6`, `algif_aead`
  entries in `etc/modprobe.d/` with named CVEs in comments). -> archvm: compile such code out; no user namespaces if possible.
- Tor bootstrap vs NetworkManager race: Tor needs a restart when the interface comes up (comment in `10-tor.sh`, Tor issue 1247);
  htpdate flakiness after reconnect (tails#21014 mentioned in the same file). -> archvm: static network, start Tor after NM is up
  with an explicit ordering unit.
- Control port exposure: apps must not reach 9052; Tails filter + firewall rule. Same for archvm.
- Traffic fingerprinting remains: all Tails users look alike to the network (Tor) but the local ISP sees Tor use; same for archvm.

---------------------------------------------------------------------------------------------

## Conflicts and risks

1. **No time sync / manual clock vs Tor bootstrap.**
   Tails syncs because Tor fails when the clock is off by more than about a day (about a few hours with obfs4). Risk: the owner sets the
   clock wrong and sees "Tor does not start". Recommendation: take the start time from the host through QEMU `-rtc base=utc,clock=host`
   (no network, no guest daemon), build-time clock floor (systemd `clock-epoch` idea), panel "set clock" dialog, and a Tor-failure message that
   names the clock first. Avoid obfs4 unless the clock is accurate to hours.

2. **Remove root entirely vs systemd/Tor/SELinux needing uid 0.**
   PID 1 and Tor's startup need uid 0; Tails keeps root. Recommendation: no usable root account, no su/sudo/pkexec/setuid, no `sysadm_r`/
   `unconfined_r` in the policy, SELinux enforcing hard-coded (no `setenforce`), everything configured at build time; separate debug image flavour
   with a root console. Accept that the debug flavour is the only way to troubleshoot.

3. **Clipboard to host vs isolation.**
   Tails has no host clipboard (it is a bare-metal OS), and the VM page of Tails says the host sees everything. A bidirectional clipboard lets the
   guest read host clipboard secrets and lets the host (or malware) inject text into guest apps (wallet addresses!). Recommendation: a custom,
   one-action channel: host-to-guest "paste" and guest-to-host "copy" are separate explicit buttons/hotkeys on the host launcher, one direction at a time,
   plain text only, size limit (a few KB), no automatic sync, no SPICE vdagent, transported via a virtio-serial port or QEMU `-chardev` read by one
   confined guest daemon that writes to the XFCE clipboard of one app only. Show a confirmation of the first and last 8 characters for crypto addresses.

4. **Everything through Tor vs Tox (UDP) and the QEMU/Tor ordering.**
   Tor carries only TCP; Tox uses UDP by default and DHT. Tails never ships Tox. Recommendation: run Tox in the podman container with TCP-relay only (no UDP,
   no local discovery, `udp_enabled=false`) and its only network path being its SocksPort; accept reduced reliability and test the leak check on it.
   Rootless podman needs user namespaces and `newuidmap`/`newgidmap` setuid helpers: conflicts with "no setuid" and with `user.max_user_namespaces=0`.
   Options: a rootful podman run by a dedicated unconfined-free SELinux domain started at boot by systemd (still uid 0 for the container launcher), or drop podman
   and confine Tox with SELinux alone (recommended: simpler, smaller attack surface; deviates from the owner's "podman" wording, so ask the owner).

5. **Transparent proxy convenience vs per-app isolation.**
   Tails redirects all `amnesia` TCP to TransPort, so mis-configured apps do not leak but share circuits. archvm should reject direct TCP and give each app its own
   SocksPort; reserve TransPort/DNSPort for system DNS only. Risk: some apps (Psi+, monero) honour only HTTP/SOCKS settings partially; the leak test must exercise
   every app. Fail-closed is the choice.

6. **Hardened malloc for the whole system vs software compatibility.**
   Tails does not use hardened_malloc system-wide (unverified; I did not check). It breaks software with huge allocations or `LD_PRELOAD` incompatibility (JIT browsers,
   Qt/QML, Monero). Recommendation: `/etc/ld.so.preload` for system, with per-service opt-out through a documented list; test each app on the QEMU image; Firefox/LibreWolf
   needs the `mmap`-based variant and more `vm.max_map_count` (set `vm.max_map_count=1048576`).

7. **Monero and Electrum data size vs RAM-only.**
   Tails relies on Persistent Storage for wallets, which archvm lacks. Monero full chain is far larger than RAM. Recommendation: remote-node only (through Tor to an onion node),
   wallet files kept on the host and passed in through a read-only second drive or the one-way channel; document that anything not exported is lost.

8. **Host is in the trusted base.**
   VM use removes Tails's physical-media protections (stick removal wipe, MAC spoofing, anti-forensics at RAM level) and exposes the guest to the host and hypervisor
   (Tails VM page). Recommendation: say so in README; harden QEMU (`-sandbox on,obsolete=deny,elevateprivileges=deny,spawn=deny,resourcecontrol=deny`, no `-usb`, no
   `-vga` beyond virtio-gpu/std, no SPICE agent, no shared folders, QMP socket only for the launcher, run QEMU as a dedicated host user under an SELinux/AppArmor/seccomp
   policy, use `mlock` so RAM never swaps, KVM only). Memory erasure on host side is the host kernel's job (document `init_on_free=1`).

9. **LAN access.**
   Tails allows RFC1918. In QEMU this would expose the host network and the QEMU gateway. Block fully; no clearnet helper user, no Unsafe Browser, no captive-portal flow;
   the host does portal logins.

10. **No audio/video in the kernel vs LibreWolf and XFCE.**
    LibreWolf must start without PulseAudio/ALSA (set `media.cubeb.backend` empty, `media.navigator.enabled=false`, disable WebRTC fully, which is also good for anonymity).
    XFCE needs only a framebuffer/virtio-gpu 2D; check Xorg modesetting driver works with the stripped DRM. Test early because this is a boot-time dependency of the whole desktop.

11. **Monitoring of exploitation attempts vs RAM-only logging.**
    The owner wants convenient Linux security alerts. Tails's logs stay in RAM (journal volatile). Recommendation: journald `Storage=volatile`, a small in-guest rule engine on
    AVC denials, nftables leak log, kernel `dmesg` lines (e.g. `Oops`), auditd with rules for `execve` from unusual domains, shown in the panel as red/amber; optional one-way export
    to the host by the same virtio-serial channel (no inbound control). Alerts for SELinux denials are the strongest signal of exploitation in a confined system.

12. **Kernel and package freshness.**
    Tails ships Debian kernels and updates fast after published CVEs; archvm's own kernel config means the owner must rebuild, test and sign for every kernel CVE. Recommendation:
    scheduled monthly rebuild, `linux-hardened`-style patch set tracking, and an age warning in the launcher (section 9). A stale image is a larger risk than a missing feature.

13. **Reproducible builds with a custom kernel and archiso.**
    Bit-for-bit builds across machines can fail on timestamps, kernel build metadata and squashfs ordering. Treat reproducibility as a CI check, not a release blocker
    until two independent builds match; record any divergence as an entry in `docs/KNOWN-ISSUES.md`.

14. **Unverified items list (for follow-up).** Reproducible-build status of Tails ISO; exact signature scheme and key handling for Tails images; greeter admin-password
    mechanics; content of `05-replace_swapon`; the exact failure messages of Tor under clock skew; Tails and hardened_malloc; upgrade (IUK) design pages (404). Each should be
    checked before archvm relies on the claim.
