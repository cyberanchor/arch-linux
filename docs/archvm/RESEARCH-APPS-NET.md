# archvm research: applications, network, desktop, alerts (2026-12-21)

Scope: input for the archvm roadmap. Facts carry a source URL; "unverified" marks what I could not confirm from a primary
source in this pass (mostly general knowledge or secondary pages). Nothing was downloaded or built. Versions are the latest I
could see on 2026-12-21 and must be re-checked at build time.

Legend for JIT: OpenPaX MPROTECT forbids RW->RX switches; a binary that needs JIT needs `setfattr -n user.pax.flags -v m FILE`
(hardarch does this for LibreWolf: containers/librewolf/Containerfile:17). Flag m is per file, so every binary that maps
executable memory (and every content-process helper that is a separate file) needs it.

## 1. Applications

### 1.1 Tox client
- Client choice. qTox is maintained under the TokTok organisation (the old qTox/qTox repository was archived in 2025). Releases:
  1.18.3 (Feb 2026), 1.18.4 (May), 1.18.5 (Jul), 1.18.6 (1 Nov 2026) per
  https://github.com/TokTok/qTox/releases and https://www.blogspan.net/downloads/kommunikation/qtox/ (the 1.18.6 date comes
  from the GitHub asset list; the portableapps page confirms 1.18.5: https://portableapps.com/node/82256).
  uTox: latest tagged 0.18.1, and Debian tracks a path-traversal CVE affecting "through 0.18.1" (auto-accept file transfers can
  write arbitrary files): https://tracker.debian.org/utox, https://github.com/uTox/uTox/releases (CVE id as quoted by the
  search summary; unverified, re-check). Recommendation: qTox (TokTok) 1.18.x; uTox no.
  Other clients (toxic, aTox, TRIfAma) exist but are CLI or Android; not evaluated.
- Source and verification. TokTok/qTox release page: source tarballs and the x86_64 AppImage carry detached `.asc` signatures,
  the AppImage also has a `.sha256`; the tag is signed (key id DBE05085D874AB4A):
  https://github.com/TokTok/qTox/releases. Who the signer is and the full fingerprint are not stated on the page: unverified;
  verify out of band (maintainer announcement / second source) at build time and pin the fingerprint in the build script.
  Build from the signed source tarball inside the container (reproducible, no AppImage blob) is preferred; the AppImage is the
  fallback (needs FUSE or `--appimage-extract`, both unwanted in the image: extract at build time).
- Tor. Tox is UDP by default; Tor carries only TCP. Settings in qTox (Settings, General, Connection Settings): proxy type
  SOCKS5, 127.0.0.1:9050 (use the app's own SocksPort, section 2), "Always Use" proxy, UDP off, IPv6 off, local discovery
  (LAN) off. With UDP off toxcore uses TCP relays (TCP server mode nodes of the bootstrap list) and does not do UDP hole-punching:
  https://wiki.tox.chat/users/tox_over_tor_tot. A user reports the setup working with qTox 1.17.6 + Tor 0.4.7.8, with Tor log
  noise: https://forum.torproject.org/t/running-qtox-over-tor/4038. The wiki is community-maintained and old: re-test on 1.18.x
  (unverified). Bootstrap nodes: take the list from the signed qTox release or https://nodes.tox.chat/json at build time (via
  Tor), keep a TCP-capable subset; add `127.0.0.1` proxy by preseeding `~/.config/tox/qtox.ini` (keys `proxyType=2`, `proxyAddr`,
  `proxyPort`, `enableUDP=false`, `enableIPv6=false`, `enableLanDiscovery=false`; key names unverified, read them from
  src/persistence/settings.cpp of the pinned tag). Isolation: Tox identity is long-lived, so it should have its own
  SocksPort with its own circuit (IsolateSOCKSAuth + fixed credentials), not shared with the browser.
- Fail-closed check: with UDP off but the proxy field empty qTox would try direct connections; the nft kill switch (section 2)
  is what guarantees nothing leaks, not the app setting.
- JIT: qTox is Qt Widgets, no QML, no WebEngine (unverified for 1.18 builds with the optional Qt5/Qt6 Quick bits): no flag m
  expected. Test under the hybrid kernel and record it.
- Placement: podman container, as the owner asked. Reason: qTox pulls ffmpeg, OpenCV-less but large Qt + toxcore + sqlcipher
  libraries; the container confines parsing of untrusted peer data (images, file transfers) and keeps Qt off the host. Build the
  image from Arch or Debian, no audio/video (build qTox with `-DSPELL_CHECK=OFF -DUPDATE_CHECK=OFF -DUSE_FFMPEG=...` options
  disabled as far as upstream allows; option names unverified). Audio/video calls must be disabled (kernel has none).
- SELinux: new domain `archvm_tox_t`-style container type with MCS category like hardarch-browser
  (selinux/modules/hardarch_browser.te): X socket of its own nested X server only, a private volume for `~/.config/tox`
  (profile = identity; amnesic by default, offer an optional export to the host through the clipboard/file channel, section 7),
  network only to the Tor SocksPort via the container bridge.
- RAM: qTox about 150-300 MB resident (estimate, unverified); image layers in RAM as squashfs.

### 1.2 Electrum
- Version 4.9.0, dated 15 Dec 2026 and labelled a security update in the release notes:
  https://github.com/spesmilo/electrum/blob/master/RELEASE-NOTES; download page https://electrum.org/#download.
- Verification. Executables are reproducible and signed independently by ThomasV, SomberNight, Emzy, felixb_f321x and svanstaa;
  the site publishes no hashes on purpose. Fingerprints on the page: ThomasV `6694 D8DE 7BE8 EE56 31BE D950 2BD5 824B 7F94 70E6`;
  SomberNight (releases) `0EED CFD5 CAFB 4590 6734 9B23 CA9E EEC4 3DF9 11DC`; (git) `4AD6 4339 DFA0 5E20 B3F6 AD51 E7B7 48CD
  AF5E 5ED9`; Emzy: no fingerprint on the page (get it from a second source). Procedure: `gpg --verify
  Electrum-4.9.0.tar.gz.asc Electrum-4.9.0.tar.gz` with at least two independent signatures; https://electrum.org/#download.
  Source install needs Python 3.11+, PyQt6, libsecp256k1, cryptography (same page).
- Tor. Electrum has a Network dialog proxy setting (SOCKS5 127.0.0.1:port); starting with `--proxy socks5:127.0.0.1:9050`
  implies an enabled proxy (4.7.0 note, RELEASE-NOTES above). Auto-detection of Tor on 9050/9150 exists in the Network dialog
  (unverified in this pass; do not rely on it: preseed `proxy` in the config). Use onion Electrum servers where possible
  (`--oneserver --server host.onion:50002:s`), which also avoids exit nodes. Preseed `proxy_mode`/`proxy` via
  `electrum setconfig proxy socks5:127.0.0.1:9055` in the image build. Own SocksPort with IsolateSOCKSAuth.
  Electrum can also use the proxy for the exchange-rate/fee fetches: disable them (`use_exchange_rate false`).
- JIT: PyQt6 widget GUI, no QML (the QML GUI exists but is not the default: unverified); CPython 3.11-3.12 has no JIT. Risk
  is libffi/ctypes closures (libsecp256k1 via ctypes) and cryptography/cffi, which may map RWX trampolines; with MPROTECT
  this can kill Python. Plan: test, and if needed set flag m on the python3 binary used by Electrum only (a copy at
  `/opt/electrum/python3`), not on the system Python. Unverified until tested on the hybrid kernel.
- Placement: host package or a small container? Recommend host (a venv/tarball under `/opt/electrum`, a dedicated domain
  `archvm_electrum_t`), because it has no multi-MB native dependency stack apart from PyQt and the wallet GUI needs the clipboard
  channel; a container adds little over SELinux here. If SELinux effort is too large, container with the same X-socket pattern.
- SELinux: domain with network connect only to the Electrum SocksPort (tcp 9055), read/write `~/.electrum`, X client,
  no exec of other files, no ptrace. The wallet file is the secret: keep wallets in RAM-only tmpfs; save/export through the
  explicit host channel (section 7).
- RAM: about 200-300 MB (estimate, unverified).

### 1.3 Psi+
- Source. Upstream is psi-plus/psi-plus-snapshots (snapshots about twice an hour; tarballs for each git tag, signing not
  described): https://github.com/psi-plus/psi-plus-snapshots. Arch has `psi-plus` 1.5.2132-1 in the AUR (2026-02-13) and a
  `psi` 1.6_b1-2 in extra-testing (2026-10-22), Qt6 + qt6-webengine: https://aur.archlinux.org/packages/psi-plus,
  https://archlinux.org/packages/extra-testing/x86_64/psi/. Debian carries 1.4.1456 and marked it for autoremoval:
  https://tracker.debian.org/pkg/psi-plus. Conclusion: the project is alive but has no signed releases: unverified provenance.
- Verification: none upstream beyond the git tag. Mitigation: build from a pinned git commit (commit hash recorded in the
  repo, fetched over Tor, checked against two mirrors: GitHub and the Arch package source) and rebuild reproducibly in the
  image build. Treat Psi+ as the least-trusted code in the image and confine it hardest.
- Tor. Settings, Network, Connection: proxy type SOCKS5, host 127.0.0.1, port of its own SocksPort, "use proxy also for DNS" (Psi
  resolves via the proxy: unverified), disable "Use Jabber over HTTP", file transfer proxy off, no direct SOCKS5-bytestream
  (set `proxy`/`SOCKS5 Bytestream` to the XMPP server's proxy only through Tor). Prefer servers with a v3 .onion address; with
  an onion server the SRV/DNS step is skipped. OMEMO/OTR: Psi+ supports OMEMO plugin (Psi+ plugin; verify at the time). Remove
  plugins that fetch from the network (weather, url preview, "youtube", "gnome keyring"). Disable "Check for updates".
- JIT: Psi+ with QtWebEngine (chat view option, `webkit`/`webengine` build variants) needs flag m for QtWebEngine's helper
  `QtWebEngineProcess` (V8 JIT) as LibreWolf does; a build without the web view (basic text chat view) needs none. Recommend
  the build WITHOUT webengine: smaller (no Chromium ~ 150+ MB resident), no JIT, no flag m. The Debian split into
  `psi-plus` and `psi-plus-webkit` confirms the web view is optional: https://packages.debian.org/sid/psi-plus (webkit
  variant listed as a separate package).
- Placement: host package? No: podman container (untrusted-input XML/HTML/image parser with plugin system and no signed source).
  Same pattern as qTox. Qt, QCA (OpenSSL), libotr/libomemo optional.
- SELinux: container type with own MCS level, X socket of own nested X, tcp connect only through the bridge to its SocksPort.
- RAM: about 100-200 MB without WebEngine, 400+ MB with (estimate, unverified).

### 1.4 GPA (GnuPG GUI)
- Version: 0.11.0 (2024-12-10, ported to GTK3) at https://gnupg.org/software/gpa/; a 0.11.1 (2026-02-12) is visible in the
  GnuPG tracker and openSUSE spec but not on the project page: https://dev.gnupg.org/T7449 (and the Debian tracker still
  shows 0.11.0-3: https://tracker.debian.org/pkg/gpa). Maintainer says releases only on demand. Tiny, GTK3, low activity:
  acceptable but unmaintained-ish; unverified for 0.11.1 signature.
- Verification: signed tarball from https://gnupg.org/ftp/gcrypt/gpa/ with the GnuPG release keys (the keys are listed at
  https://gnupg.org/signature_key.html; unverified in this pass). Or use the Arch package `gpa` (Arch signs packages; the image
  already trusts the Arch keyring through hardarch's build).
- Tor: GPA does not use the network except key server look-ups through `dirmngr`. Configure `dirmngr.conf`: `use-tor`
  (dirmngr 2.2+ talks to Tor's SOCKS port 9050 by itself, with stream isolation by connection) or `http-proxy`/
  `socks5h`, and prefer `hkps://keys.openpgp.org` (or its onion address) with `keyserver-options no-try-dns-srv`
  (unverified details; check `man dirmngr` of the shipped version). Automatic key refresh must be off, and no
  `auto-key-locate` WKD/DANE lookups (they leak which keys you look up to the destination, not to a clearnet resolver, but
  still correlate).
- JIT: GTK3 + GnuPG, no JIT. No flag m.
- Placement: host package (small, no network code of its own, runs `gpg` as a separate process). SELinux: reuse
  `gpg_t`/`gpg_agent_t` of refpolicy for gpg and agent (unverified that refpolicy confines GPA itself; a generic
  `archvm_gpa_t` user app domain may be simpler), pinentry through the X session. No `~/.gnupg` persistence: keys come
  through the host channel.
- RAM: about 50 MB.

### 1.5 Monero
- Version 0.18.5.5 "Fluorine Fermi" for both GUI and CLI: https://www.getmonero.org/downloads/.
- Verification: canonical SHA256 list `https://www.getmonero.org/downloads/hashes.txt`, PGP-signed by binaryFate; signing key
  is in the monero repository at `utils/gpg_keys/binaryfate.asc` (same page). Procedure: fetch hashes.txt and the key over Tor,
  `gpg --import binaryfate.asc`, compare the key fingerprint with a second source (the project's website over its onion
  service listed in the site footer; pin it in the build), `gpg --verify hashes.txt`, then `sha256sum -c`. Build step records the
  fingerprint; the image build fails on mismatch.
- No local blockchain. A RAM-only guest cannot hold the chain (full chain over 200 GB at the time of writing, pruned about a third:
  size figures are general knowledge, unverified). Use a remote node, never `monerod` locally. A wallet in RAM only needs the
  keys/seed and a view-only cache; the wallet file lives in tmpfs and is lost: the user must write down the seed, or restore from
  seed on each session (the restore height is mandatory, else the rescan takes hours).
- Tor. Wallet CLI/RPC: `--proxy 127.0.0.1:PORT` and `--daemon-address HOST.onion:18089`; the node must expose a restricted RPC
  hidden service; an `.onion` address authenticates and encrypts end to end, no TLS needed:
  https://raw.githubusercontent.com/monero-project/monero/master/docs/ANONYMITY_NETWORKS.md. GUI: Settings, Node, "Remote node"
  with the onion address and the "SOCKS5 proxy" field (GUI field names unverified; the getmonero downloads page says the GUI
  Simple mode connects to a remote node automatically, which would use clearnet public nodes: do not use Simple mode). Remote
  clearnet nodes through Tor work with `--daemon-ssl` and `--daemon-ssl-allow-any-cert` only if the node's certificate
  cannot be validated; prefer onion nodes. Remote-node trust: the node learns your IP (Tor hides it) and sees which blocks
  you scan only if you ask it for specific outputs: Monero wallets ask for all blocks, so scan privacy is acceptable; a
  malicious node can lie about fees/height and does not learn the keys. Use a handful of onion nodes (list kept in the repo,
  updated by hand) and change the node between sessions.
- JIT: `monero-wallet-cli` is plain C++, no JIT. `monero-wallet-gui` is Qt 5 QML (QtQuick -> QV4 JIT): would need flag m.
  Alternative: environment `QV4_FORCE_INTERPRETER=1` (Qt's switch to run QML in the interpreter, no JIT; documented in the Qt
  docs, not re-verified in this pass). Recommend CLI first (a terminal wallet, deterministic, tiny, no flag), GUI optional with
  `QV4_FORCE_INTERPRETER=1` and a static-binary check; the GUI also bundles Qt libraries: another reason for a container.
- Placement: CLI on host in its own domain (statically linked release binary: no package dependencies) is simplest;
  GUI in a container (bundled Qt, QML). Both: SELinux network connect only to its own SocksPort.
- RAM: wallet-cli about 100-200 MB (the wallet keeps its cache in RAM), GUI about 400 MB (estimate, unverified).

### 1.6 LibreWolf with .onion
- Already a podman image (containers/librewolf, Debian based, repo.librewolf.net key pinned by fingerprint
  662E3CDD...EF16, flag m on `librewolf` and `librewolf-bin`: Containerfile:5-17). LibreWolf's FAQ says: "don't use LibreWolf
  with Tor", Tor Browser is the tool for anonymity: https://librewolf.net/docs/faq/. The reason: no Tor Browser fingerprint
  uniformity, a LibreWolf user is a rare fingerprint class. Decision for the owner: archvm gives IP-level anonymity through Tor,
  not browser-fingerprint anonymity; document this in the README. LibreWolf FAQ also notes JIT can be disabled per site or by
  default (Privacy and Security, Additional Protections), which removes the need for flag m at a speed cost
  (WebAssembly then does not work): same page. Recommend `javascript.options.baselinejit/ion/wasm=false` in the overrides and
  keep flag m only as a documented option; the existing hybrid-kernel record shows LibreWolf aborts without it (Containerfile:7-9).
- Tor settings in `librewolf.overrides.cfg`: `network.proxy.type=1`, `network.proxy.socks=<bridge IP of host>`,
  `network.proxy.socks_port=9052`, `network.proxy.socks_version=5`, `network.proxy.socks_remote_dns=true`,
  `network.proxy.no_proxies_on=""`, `network.dns.disabled=true` (hostnames resolve in Tor), `media.peerconnection.enabled=false`
  (WebRTC), `network.proxy.allow_hijacking_localhost=true`, `network.dns.blockDotOnion=false` (Firefox blocks .onion
  unless this is false; a Tor Browser patch exists upstream, plain Firefox/LibreWolf: `network.dns.blockDotOnion` pref name
  from general knowledge, unverified). With transparent proxying (section 2) .onion also works without any proxy setting via
  AutomapHostsOnResolve; the SOCKS setting is the primary path, the transparent redirect only a net.
- Stream isolation: LibreWolf's SocksPort uses `IsolateSOCKSAuth` + `IsolateDestAddr`? Firefox sends no SOCKS auth unless a
  first-party isolation add-on does it. Option: SocksPort with `IsolateClientAddr IsolateSOCKSAuth IsolateDestPort` is default;
  add `IsolateDestAddr` for the browser only (more circuits, slower pages, but different sites never share a circuit): see
  https://2019.www.torproject.org/docs/tor-manual.html.en for flag semantics (IsolateDestAddr is off by default).
- Placement: container (existing); content process sandbox needs user_namespace create allowed for container_t, as
  hardarch_browser.te says (comment at lines 47-49; the sentence there is garbled "is IS allowed"). RAM: 600 MB to 1.2 GB per
  window; the VM needs at least 4 GB RAM (see risks).

### 1.7 Text editor
- Mousepad is already in hardarch (packages/desktop.txt: mousepad, nano). GTK3, no JIT, no network, no plugins by default.
  Placement: host package. SELinux: standard `staff_t`/user_t desktop application; no special domain. Source: Arch package
  (signed repo). Disable the D-Bus "Mousepad file monitor"? Not needed. Turn off session restore and backup files
  (`~/.local/share`/gsettings `org.xfce.mousepad` keys `session` and `file-backup`, key names unverified) so no files are written
  outside tmpfs. RAM about 40 MB.

## 2. Network design

### 2.1 Comparison
(a) SOCKS-only with per-application SocksPorts (Tails style for browsers and messengers).
  + Per-app circuits via separate SocksPort (IsolateClientAddr is on by default, IsolateSOCKSAuth on, IsolateDestAddr off):
    https://2019.www.torproject.org/docs/tor-manual.html.en. Name resolution is done by Tor (socks5h), no DNS leak by design.
  - Only works for software that supports SOCKS; anything else tries a direct connection and is only stopped by the firewall
    (a failure, not a function). `.onion` for system-wide tools (curl, git, apt) needs torsocks.
(b) Transparent proxy: TransPort + DNSPort + AutomapHostsOnResolve + VirtualAddrNetworkIPv4.
  + Every TCP connection of every process is carried by Tor, every name resolves through Tor, and `.onion` resolves system-wide
    because AutomapHostsOnResolve (suffixes default `.exit,.onion`) hands out a virtual address from VirtualAddrNetworkIPv4 (default
    127.192.0.0/10): https://2019.www.torproject.org/docs/tor-manual.html.en. This is Tails' mechanism for `amnesia`'s own TCP:
    https://tails.net/contribute/design/Tor_enforcement/.
  - TransPort needs OS support (nft/iptables redirect) and every transparent connection comes from 127.0.0.1 (one isolation
    class unless split by port/mark); DNSPort supports only A, AAAA, PTR, only UDP, no TCP DNS, no DNSSEC/TXT/MX;
    UDP and ICMP stay unsupported; no Tor-awareness means mixing identities (a single stream class).
    Same page.
### 2.2 Recommendation: combination
1. Firewall = kill switch: only the `tor` user may leave the VM (section 2.4).
2. Resolver = transparent: `resolv.conf` is `127.0.0.1`; nft redirects UDP/TCP 53 of every user to DNSPort 5353;
   AutomapHostsOnResolve makes `.onion` resolve for any program. All names resolve through Tor.
3. Applications that matter (browser, qTox, Psi+, Electrum, Monero, GPA/dirmngr) are SOCKS clients with their own SocksPort
   (stream isolation and identity separation). Everything else (curl, a program that ignores proxy settings, apt-like tools
   unwanted but possible) is redirected by nft to TransPort as a safety net, not dropped. A redirected connection to a
   non-onion address works but is clearly distinguishable in logs: the notifier raises an INFO when TransPort counters grow
   (section 3), so a misbehaving app is noticed.
4. UDP other than DNS, ICMP, IPv6: dropped and logged (section 2.4).

### 2.3 torrc (tor 0.4.8+; `tor` user, paths of the Arch package)
```
# /etc/tor/torrc (generated at build time; no DataDirectory persistence: DataDirectory on tmpfs)
DataDirectory /var/lib/tor
User tor
RunAsDaemon 0
Log notice syslog
ClientOnly 1
SafeSocks 1
AvoidDiskWrites 1
ClientUseIPv6 0
ClientUseIPv4 1
UseEntryGuards 1

# per-application SOCKS ports on loopback; every port isolates on client address and SOCKS auth by default
SocksPort 127.0.0.1:9050 IsolateClientAddr IsolateSOCKSAuth                 # system default / dirmngr / GPA
SocksPort 127.0.0.1:9051 IsolateClientAddr IsolateSOCKSAuth IsolateDestAddr # Electrum
SocksPort 127.0.0.1:9052 IsolateClientAddr IsolateSOCKSAuth IsolateDestAddr # browser (also on the podman bridge, below)
SocksPort 127.0.0.1:9053 IsolateClientAddr IsolateSOCKSAuth                 # Tox (long-lived circuits)
SocksPort 127.0.0.1:9054 IsolateClientAddr IsolateSOCKSAuth                 # XMPP
SocksPort 127.0.0.1:9055 IsolateClientAddr IsolateSOCKSAuth                 # Monero wallet
# containers sit on the podman bridge, they reach the host's bridge address (example 10.88.0.1), never loopback
SocksPort 10.88.0.1:9062 IsolateClientAddr IsolateSOCKSAuth IsolateDestAddr
SocksPort 10.88.0.1:9063 IsolateClientAddr IsolateSOCKSAuth
SocksPort 10.88.0.1:9064 IsolateClientAddr IsolateSOCKSAuth

# transparent proxy: TCP of every other process; .onion automap
VirtualAddrNetworkIPv4 10.192.0.0/10
AutomapHostsOnResolve 1
TransPort 127.0.0.1:9040 IsolateClientAddr IsolateSOCKSAuth IsolateDestAddr
TransPort 10.88.0.1:9041  IsolateClientAddr
DNSPort   127.0.0.1:5353
DNSPort   10.88.0.1:5354
# note: TransPort/DNSPort isolation flags are accepted like SocksPort flags (manual wording; unverified for this exact line)

# control: a unix socket for the panel switch, readable by one group only
ControlSocket /run/tor/control GroupWritable RelaxDirModeCheck
CookieAuthentication 1
CookieAuthFile /run/tor/control.authcookie
CookieAuthFileGroupReadable 1

# bridges are not set here: the panel switch (section 4) writes /run/archvm/tor-bridges.conf included via %include
%include /run/archvm/tor-bridges.conf
# (that file contains `UseBridges 1`, `ClientTransportPlugin obfs4 exec /usr/bin/lyrebird`, `Bridge obfs4 ...` or is empty)
```
Notes: manual semantics for TransPort, DNSPort, VirtualAddrNetworkIPv4, AutomapHostsOnResolve, isolation flags, ClientUseIPv6,
UseBridges: https://2019.www.torproject.org/docs/tor-manual.html.en (that is the 2019 mirror of the manual; check against the
shipped tor's `man tor` at build time). `VirtualAddrNetworkIPv4` is moved out of 127.192.0.0/10 to 10.192.0.0/10 so that
the loopback-wide exemption of the firewall is not needed; the manual itself suggests a private range for proxy setups. `%include` needs tor >= 0.3.1
(unverified, check). `ControlSocket` with `GroupWritable` is the only control channel; no ControlPort TCP.
Bridge transport `lyrebird` (obfs4 successor of obfs4proxy) is a separate package: unverified for Arch name.

### 2.4 nftables (inet family, whole guest)
```
#!/usr/sbin/nft -f
flush ruleset
define tor_uid = tor        # nft resolves the name via /etc/passwd at load time
define bridge = "cni-podman0"   # podman bridge ifname (netavark names it podman0): set at build time
define bridge_ip = 10.88.0.1

table inet archvm {
  counter ks_dropped_out { }
  counter ks_dropped_fwd { }
  counter ks_dropped_in  { }
  counter ks_v6          { }
  counter ks_udp         { }
  counter ks_icmp        { }
  counter redir_tcp      { }

  chain input {
    type filter hook input priority filter; policy drop;
    iif lo accept
    ct state established,related accept
    # containers reach Tor's listeners on the bridge address and nothing else of the host
    iifname $bridge ip daddr $bridge_ip tcp dport { 9041, 9062-9064 } accept
    iifname $bridge ip daddr $bridge_ip udp dport 5354 accept
    iifname $bridge ip protocol icmp drop
    counter name ks_dropped_in log prefix "ARCHVM-KS-IN " level warn drop
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
    counter name ks_dropped_fwd log prefix "ARCHVM-KS-FWD " level warn drop
  }

  chain output {
    type filter hook output priority filter; policy drop;
    oif lo accept
    # 1. tor, and only tor, may use the real network: TCP only (Tor needs TCP; UDP is not used by clients)
    meta skuid $tor_uid ip protocol tcp ct state new,established accept
    meta skuid $tor_uid ct state established accept
    # 2. replies and traffic that was redirected to loopback
    ct state established,related accept
    # 3. everything else: count and log by category, then drop
    meta nfproto ipv6 counter name ks_v6 log prefix "ARCHVM-KS-V6 " level warn drop
    meta l4proto { icmp, ipv6-icmp } counter name ks_icmp log prefix "ARCHVM-KS-ICMP " level warn drop
    meta l4proto udp counter name ks_udp log prefix "ARCHVM-KS-UDP " level warn drop
    counter name ks_dropped_out log prefix "ARCHVM-KS-OUT " level warn drop
  }

  chain nat_out {
    type nat hook output priority -100; policy accept;
    meta skuid $tor_uid return
    oif lo ip daddr 127.0.0.0/8 tcp dport { 9050-9055 } return          # explicit SOCKS clients stay on their SocksPort
    # DNS of every process -> Tor's DNSPort
    udp dport 53 redirect to :5353
    tcp dport 53 reject with tcp reset                                     # DNSPort has no TCP; apps retry via UDP
    # virtual addresses of AutomapHostsOnResolve and every other TCP connection -> TransPort
    ip protocol tcp counter name redir_tcp redirect to :9040
  }

  chain nat_pre {
    type nat hook prerouting priority -100; policy accept;
    iifname $bridge ip daddr $bridge_ip return
    iifname $bridge udp dport 53 redirect to :5354
    iifname $bridge ip protocol tcp redirect to :9041
  }
}
```
Design notes:
- Order matters: the nat `redirect` is evaluated before filter output; the redirected packet leaves with daddr 127.0.0.1 and passes
  `oif lo accept` in the filter chain. A packet that was not redirected (UDP other than 53, ICMP, IPv6) hits the drop counters.
  Because `redirect to :5353` for UDP 53 rewrites the destination to 127.0.0.1 only for the local output hook, the DNS
  query also passes through `oif lo`. (Standard iptables pattern from the Tor wiki; the wiki page returned 403 here:
  https://gitlab.torproject.org/tpo/core/tor/-/wikis/doc/TransparentProxy, unverified. The nft form is mine and must be tested.)
- tor user needs UDP? Clients do not (relays are TCP). Bridges with obfs4 are TCP. Snowflake/WebRTC would need UDP: not
  supported in archvm (document in the bridges menu). `meta skuid` also covers the pluggable-transport child process,
  which Tor runs as the same user.
- IPv6: `ClientUseIPv6 0`, kernel `net.ipv6.conf.all.disable_ipv6=1` (sysctl) and `ipv6.disable=1` on the command line, plus the
  `ks_v6` drop. Tails also lacks IPv6 to Tor (https://tails.net/contribute/design/Tor_enforcement/).
- LAN policy: nothing but the tor user may reach any address, including the slirp gateway 10.0.2.2/DNS 10.0.2.3 and
  RFC1918 (Tails allows LAN for the amnesia user; archvm is stricter: a VM has no LAN to talk to). With QEMU user networking
  the guest can talk to the host loopback services through 10.0.2.2 (hostfwd and `restrict=on` change this): use
  `-nic user,restrict=off,ipv6=off` only if the host runs no services, else use a tap + host nft (section 3). This is a
  host-side configuration of QEMU I did not verify in this pass (QEMU docs for `-netdev user` were not fetched).
- ICMP: dropped in and out (Tor cannot carry ICMP); this breaks PMTU discovery, so set `net.ipv4.tcp_mtu_probing=1`
  (RFC 4821, as Tails does: https://tails.net/contribute/design/Tor_enforcement/). `ping` therefore does not work: by design.
- Containers: podman bridge, containers see only `bridge_ip` Tor ports; their TCP is redirected to 9041, DNS to 5354. They have
  no way to the real network. Rootful podman needs netavark nft rules not to conflict: set `firewall_driver = "none"` in
  containers.conf so netavark does not add its own forward/masquerade rules (the forward chain is `drop` here anyway).
- Loading: a `nftables.service` ordered before `network-pre.target`, rules read-only in a root-owned file; `tor.service` After
  that. The ruleset is loaded in the initramfs as well (no window with an open network before userspace): QEMU user-network
  has an interface only after the kernel brings it up, so loading from `/etc/nftables.conf` before NetworkManager
  (`Before=network-pre.target`) is sufficient. Boot test: dump ruleset before `NetworkManager.service` (unverified).

### 2.5 NetworkManager in QEMU
- Interface: one `virtio_net` NIC with QEMU user networking, address 10.0.2.15, gateway 10.0.2.2: the guest-visible MAC is
  fixed by QEMU (`-nic user,mac=...`), no MAC randomisation is needed: the NIC is virtual and the host side is not exposed
  (the identity concern is the VM image, not the NIC). Set `-nic user,ipv6=off`.
- `/etc/NetworkManager/conf.d/archvm.conf`:
```
[main]
dns=none
rc-manager=unmanaged
systemd-resolved=false
plugins=keyfile
[connectivity]
enabled=false           # NM would otherwise fetch http://.../ and leak; also removes the clearnet dependency
[keyfile]
unmanaged-devices=
[connection]
ipv6.method=disabled
ipv4.dhcp-send-hostname=false
ipv4.ignore-auto-dns=true
```
  The connection profile `archvm-wired` is autoconnect, `ipv4.method=auto`, `ipv4.ignore-auto-dns=true`,
  `ipv4.dns=127.0.0.1` ignored; `/etc/resolv.conf` is a fixed file `nameserver 127.0.0.1` (immutable or on a read-only overlay).
  NetworkManager itself runs under the `NetworkManager` user with no network access except DHCP broadcast: the kill switch
  allows `udp sport 68 dport 67` for the `NetworkManager` user only, to the slirp address, and DHCP is the only exception (add a
  rule `meta skuid NetworkManager udp sport 68 udp dport 67 accept`; if NM uses its internal dhcp client it runs as root:
  use `dhcp=dhclient` replaced by the internal client with the exception keyed on `meta skuid 0` (unverified, test);
  a static address (10.0.2.15/24, gw 10.0.2.2) set in the profile removes the DHCP rule entirely and is the recommended
  choice for QEMU user networking).
- Wi-Fi, modem, VPN plugins removed from the NM build/package set (`NetworkManager` core only, no `nm-applet` applet needed:
  `nm-applet` is replaced by the panel's network/Tor indicator). `nm-dispatcher` scripts: none.
- `NetworkManager-wait-online` disabled, Tor starts independently of "online".

## 3. Leak monitoring

### 3.1 In the guest
- Source of truth: the named nft counters (`ks_*`, `redir_tcp`) and the `ARCHVM-KS-*` log lines in the kernel log (journald).
- `archvm-leakwatch` (a systemd user service, section 8 shows the common reader): `nft -j list counters table inet archvm` every
  5 s through a root-less path (nft needs CAP_NET_ADMIN: use a tiny setgid helper? No: root is removed). So: a
  system-level service `archvm-nftstat.service` (own user `archvm-mon`, `AmbientCapabilities=CAP_NET_ADMIN`, read-only
  `nft list counters`) writes `/run/archvm/nftstat.json` (mode 0644) every 5 s; the user-level notifier reads the JSON and
  `journalctl -k -g ARCHVM-KS` (user in group `systemd-journal`, read only; or the kernel lines forwarded to a unix socket).
- Alert rules: any growth of `ks_v6`, `ks_udp` (except DNS = redirected so not counted), `ks_icmp`, `ks_dropped_out` is a HIGH
  alert: "an application tried to leave Tor; the kill switch blocked it" with the process if known (the log line has UID and the
  `meta cgroup`/`skuid` can be added to the log prefix; process names come from audit, section 8). `redir_tcp` growth is INFO:
  an application bypassed its SocksPort (but still went through Tor). Counter reset or `nft` ruleset hash changed
  (`nft list ruleset | sha256sum` compared with the build value) is CRITICAL: the firewall was modified.
- Tor-state self test: `GETINFO status/circuit-established` over the control socket and a periodic `dig`-free check
  `curl --socks5-hostname 127.0.0.1:9050 https://check.torproject.org/api/ip` is a clearnet request via Tor (leaks timing to the check
  service, so only on demand from the panel menu, not periodic).

### 3.2 From the host
- With QEMU user networking all guest traffic appears as host-side sockets of the QEMU process: a pcap on the host sees
  only what the QEMU process sends (plus host-local things). Better: `-netdev tap,ifname=archvm0,script=no` with a host
  nft ruleset that only forwards guest TCP to the Internet, and `tcpdump -i archvm0 -w leak.pcap` (or `-i any` filtered
  by `ether host`). Tap needs host setup (root once; the VM runs unprivileged afterwards).
- Check script on the host (`tools/archvm-leakcheck`): read the pcap with `tshark -r leak.pcap -T fields -e ip.dst -e ip.proto -e
  udp.dstport` (or Python `scapy`/`dpkt`, no network), compare every destination IP with the set of relays: the guest exports its
  `cached-microdesc-consensus` router list over the clipboard/file channel (or the host fetches the same consensus
  through its own Tor; the set changes hourly, so compare with margin: union of the last 3 consensuses) plus bridge IPs of
  the session. Anything not in the set, any UDP except none, any IPv6, any ICMP is a leak. Tails does an equivalent thing in
  its automated test suite (a sniffer on the VM's virtual network checks that all packets go to Tor relays or authorities):
  https://tails.net/contribute/design/Tor_enforcement/ describes the firewall that this test exercises; the test-suite detail
  itself I did not fetch: unverified.
- Live alert on the host: `tcpdump -l -n -i archvm0 'not (tcp and (dst net RELAYSET))'` fed by an nft set of relays updated by the helper
  (the host helper is part of the host-side tools, section 7). A match raises a host notification and pauses the VM
  (`virsh/QMP stop`) as an option (default: alert only).
- CI/pre-release: the same check runs in the project's test plan (docs/TESTPLAN.md) against a built image; failing it is a release blocker.

## 4. "Tor switch in the panel"

### 4.1 What it must mean
Safe actions, all ending at the same kill switch:
1. Status indicator: Tor bootstrap percent, circuit established, bridges on/off, last NEWNYM time.
2. "New identity" = `SIGNAL NEWNYM` (clean circuits; also closes the application-level state is NOT done: the browser stays
   logged in; the menu entry must say so; optional "restart browser container").
3. "Restart Tor" = `systemctl restart tor` (re-bootstrap; guards persist only in RAM, so after the restart new guard selection
   happens only if the state is lost: keep `DataDirectory` on tmpfs for the whole session, restart keeps it).
4. "Bridges on/off + bridge type": writes `/run/archvm/tor-bridges.conf` and `SIGHUP` (or restart). Bridge lines are pasted by
   the user via the clipboard channel, validated (regexp for `obfs4 IP:PORT FINGERPRINT cert=... iat-mode=N`), never fetched
   from a clearnet URL.
5. NOT offered: "Tor off / direct connection / disable kill switch". With the kill switch on, "Tor off" means "no network"
   (stop tor; everything is dropped), which is a safe state: label it "Network off", not "Direct". A clearnet bypass would require
   a different image variant, not a menu entry.
- The kill-switch ruleset is not changed by any user-triggerable unit.

### 4.2 How to build it without root
- Mechanism: a system service template `archvm-tor-ctl@.service` per action with fixed `ExecStart` (no arguments from the user
  beyond a whitelisted instance name: `newnym`, `restart`, `bridges-on`, `bridges-off`), and a polkit rule that lets the
  active local session user start exactly these units:
```
// /etc/polkit-1/rules.d/50-archvm-tor.rules
polkit.addRule(function(action, subject) {
  if (action.id == "org.freedesktop.systemd1.manage-units" &&
      subject.active && subject.local && subject.user == "user" &&
      /^archvm-tor-ctl@(newnym|restart|bridges-on|bridges-off)\.service$/.test(action.lookup("unit")) &&
      action.lookup("verb") == "start") {
    return polkit.Result.YES;
  }
});
```
  (action id and lookup names `unit`/`verb` are from the polkit systemd documentation, general knowledge, unverified here.)
  Cheaper alternative without polkit: the control socket `/run/tor/control` group-writable for a group `torctl` containing the
  user (NEWNYM and SIGHUP over the socket need no unit at all; restart/bridges need the unit). The cookie file is readable by
  the same group, so the group equals "may control Tor", which includes `SETCONF` (could set `DisableNetwork`/`Socks...`);
  `SETCONF` cannot change the nft kill switch, so the worst case is breaking Tor. If that is judged too much, use the unit method
  only (a fixed list of actions, nothing arbitrary).
- hardarch note: a systemd user unit may not be started by staff_t from systemctl in hardarch ("module refused"); the polkit +
  system unit path above does not use user units. Test under SELinux enforcing (`systemctl start` as `user_u` needs
  `systemd_manage_...` permissions in policy: a rule in the new archvm module).
- Panel element: `xfce4-genmon-plugin` (one extra package, plugin runs a script every N seconds; unverified size/CVE
  history) printing `<txt>Tor 100%</txt><img>...</img><tool>...</tool><click>...</click>`; a click opens a small menu launcher
  (a Python/GTK `--popup` or `xfce4-appfinder`-free dropdown using `xfce4-popup`... ). The simplest hardened choice: no genmon.
  Use a ~100-line Python script as a StatusNotifier/tray item through `xfce4-panel`'s "Status Tray Plugin", or a Panel
  "Launcher" item with a `.desktop` file whose `Actions=` are the entries (right-click menu: New identity, Restart Tor,
  Bridges on/off) calling `systemctl start archvm-tor-ctl@newnym.service`; the status is shown by a second launcher
  icon updated by `archvm-torstatus` writing the icon name to a file read by the genmon plugin. Recommendation: genmon for
  status (read-only, shows bootstrap %) + a Launcher with Actions for the switch; both are small and need no root.
  Genmon execs a script as the user: keep it in a read-only path of the image, SELinux confines it to read
  `/run/archvm/torstatus` (written by a system service from the control socket).

## 5. Time

- Facts. Tor clients need a live consensus: valid-after has passed and valid-until has not (the client "does not build
  circuits until it has a live consensus" and descriptors for a significant share of relays):
  https://spec.torproject.org/dir-spec/client-operation.html. List thread on tor 0.4.1: skew within about +-24 h generally still
  bootstraps (because the client accepts a "reasonably live" consensus), about +-48 h fails:
  https://lists.torproject.org/pipermail/tor-dev/2019-November/014078.html (a user report, not a spec guarantee; the constant is
  `REASONABLY_LIVE_TIME` = 24 h in tor source, from memory, unverified). Tor can also fail silently when it sees a consensus
  whose valid-until is in the past: https://gitlab.torproject.org/legacy/trac/-/issues/19460.
- TLS certificates of relays are valid for days to months and accept some skew (unverified exact tolerance); HTTPS sites
  need the clock within the certificate validity (days), many with `notBefore` of the last days: a clock behind by more than
  hours can make a freshly issued site certificate "not yet valid".
- v3 onion services use time periods of 24 h derived from the consensus time (the client uses the consensus' valid-after for the
  time period): skew of hours is fine (unverified).
- Electrum, Monero: a wallet transaction timestamp / lock time uses the local clock; wrong clocks show wrong "age" but are not
  a security problem; Electrum rejects TLS certs by the clock.
- Tails sets its clock from an HTTP header over Tor (not used here by owner decision); the Tails time design page I
  tried returned 404, so no claim about its approach.
### Manual procedure (recommended)
1. No `systemd-timesyncd`, `chronyd`, `ntpd`, `NetworkManager` NTP; masked units; QEMU `-rtc base=utc,clock=vm`: the guest
   clock starts at the image build date (or a fixed epoch) so a wrong clock is visible, not a silently-host-derived one.
   Optional: `-rtc base=utc,clock=host` gives the host's UTC clock at boot with no network involvement, which is a
   convenient manual source and exposes nothing but the host's own time (the host clock is the "source" the owner trusts); QEMU `-rtc`
   semantics are general knowledge, unverified here. I recommend `clock=host` with `base=utc`, since the owner sets time "by hand"
   anyway and the host clock is a better hand than memory. Reject timezones: the guest is UTC always, the panel shows UTC.
2. `tor.service` has `ConditionPathExists=/run/archvm/time-confirmed`. A boot-time dialog (first-run helper, zenity-style
   in GTK) shows the guest time in UTC next to "set time" and "confirm"; the user types `YYYY-MM-DD HH:MM` (from the host clock
   or a wristwatch) and confirms. Setting uses `timedatectl set-time` via a polkit rule allowing `org.freedesktop.timedate1.set-time`
   for the active local user, or a fixed unit `archvm-settime@.service` in the section 4 style. `/run/archvm/time-confirmed`
   is created after the set; Tor starts only after that.
3. The helper accepts only plausible values (not earlier than the image build date, not later than +5 years) and shows the
   difference; it warns when the value differs from the host clock by more than 5 minutes (the host value arrives through the
   virtio channel one-way or as `-rtc` at boot).
4. Safety margin: aim at +-1 minute; Tor needs only about hours, TLS and onion time periods work at +-a few hours, but
   accuracy better than 1 minute avoids fingerprinting of a distinctive clock: a clock that is off by hours is a stable per-session
   signal visible in TLS handshakes? Tor itself does not send the client time, but servers see HTTP `Date`-less requests; many
   web-visible APIs (JS `Date`) reveal the offset: LibreWolf with `privacy.resistFingerprinting` rounds time but not the offset.
5. After bootstrap the notifier checks `GETINFO status/bootstrap-phase` and warns when Tor logs "clock skew" lines
   (`journalctl -u tor -g "clock"`); if the clock jumps (user changes time while Tor runs) Tor logs and may need `systemctl restart
   tor`: the time dialog does that automatically.
6. Never run time-setting while a wallet is open (Electrum/Monero history timestamps).

## 6. Desktop (XFCE)

hardarch's current set: packages/desktop.txt (xfwm4, panel, session, settings, xfdesktop, thunar, xfce4-terminal, notifyd,
power-manager, xkb-plugin, polkit, udisks2, gvfs, light-locker, LightDM, mousepad, nano, PipeWire stack).
Statements below are from general knowledge unless a URL is given.
### Remove
| Item | Why | Action |
|---|---|---|
| tumbler (thumbnailers) | parses untrusted files (images, PDF, video) in a helper | not installed (already: desktop.txt:2); keep it out |
| gvfs backends | auto-mount, network browse, MTP, SMB, afc, gphoto, google, onedrive | install only `gvfs` core if Thunar needs trash; no `gvfs-*` backends |
| udisks2, thunar-volman, automount | auto-mount of USB, no USB passthrough in a VM | remove `udisks2` (desktop.txt:25), no thunar-volman, no `xfce4-removable-media` |
| polkit agent | root removal (section 9) | keep only for the fixed rules of 4 and 5; no GUI agent prompting for passwords |
| xfce4-session saving | session restore writes `~/.cache/sessions` | `SaveOnExit=false` in xfce4-session.xml, autostart off |
| screenshot tools (xfce4-screenshooter) | host/clipboard exfil, ok in VM but unnecessary | not installed |
| screensaver | LightDM/light-locker in desktop.txt:11: a lock on a RAM-only single-user VM is pointless and `light-locker` is unmaintained upstream (general knowledge); use no locker, or `xfce4-screensaver` only if lock is desired | drop light-locker |
| xfce4-appfinder "Run Program" dialog | free-form command execution | remove binding Alt+F2 and `xfrun4`; app launching only through whisker menu, launchers |
| xfce4-power-manager | no hardware | replace with nothing; logind via `systemctl` unit shortcut for shutdown |
| xfce4-notifyd | needed for alerts (section 8), keep; disable "do not disturb" persistence |
| PipeWire stack | no audio in kernel (owner) | remove pipewire/wireplumber/pavucontrol/pulseaudio-plugin (desktop.txt:36-41) |
| xfce4-terminal | arbitrary shell: keep or remove? | keep (no root, SELinux user_t, only sandboxed commands); owner decision |
| panel plugins | clock (UTC), whisker, xkb, genmon (Tor), notification area, window buttons, actions (shutdown only) | remove: pager, launchers of mail/web, `xfce4-places`, `xfce4-pulseaudio-plugin`, `xfce4-power-manager-plugin`, directory menu |
| GTK file chooser history, recent files | `~/.local/share/recently-used.xbel` | `gtk-recent-files-enabled=false`, or tmpfs |
| xdg-open/mime handlers | default apps spawn arbitrary programs from untrusted links | custom `mimeapps.list` pointing to containerised viewers only; no `xdg-open` fallback |
| Wayland/X: xorg-server-xephyr stays for the nested-X containers (hardarch_browser.te uses it); X without TCP (`-nolisten tcp`), no `xhost +` |
### Configure
- Whisker menu: package `xfce4-whiskermenu-plugin` (not in desktop.txt now). Replace the application menu; set `favorites` to
  the seven archvm apps, hide categories (`show-category-names`, `category-icon-size`) and remove "Run command", "Settings"
  (keep Keyboard), "Log out" only; configuration in `~/.config/xfce4/panel/whiskermenu-*.rc`. Its run-command entry is a
  separate setting (`show-command-run=false`, key names unverified).
- RU/EN layout: `xfce4-xkb-plugin` is already in desktop.txt:23 (kept); set `layout=us,ru`, `options=grp:alt_shift_toggle`
  (xfconf `/Default/XkbLayout` or `setxkbmap -layout us,ru -option grp:alt_shift_toggle` at session start: both are standard
  X11 mechanisms). Fonts: noto-fonts has Cyrillic (desktop.txt:30). Containers get the layout from the nested X server
  (Xephyr: `setxkbmap` run in it by browser-run; unverified).
- Dark solid background: xfconf `/backdrop/screen0/monitor0/workspace0/{color-style=0,image-style=0,rgba1=[0.08,0.08,0.09,1]}` or
  `xfdesktop` with `last-image=""`; theme `arc-gtk-theme` is in desktop.txt (a dark variant "Arc-Dark").
- Custom right-click menus: the desktop menu is generated by `xfdesktop` from the `xfce4/desktop/menu.xml`-style file or the Whisker
  menu (xfdesktop: Settings, Desktop, Icons; `/desktop-menu/show`, `/desktop-menu/file` xfconf properties for a custom
  XFCE-menu XML; names from memory, unverified) and Thunar uses its own "custom actions" (`~/.config/Thunar/uca.xml`,
  entries with `<command>`, `<patterns>`, `<directories/>`; format is standard Thunar). The menu entries to offer: "Send to host
  (clipboard)", "Paste from host", "Open in editor", "Open in container viewer". Entries execute fixed paths only.
### Nautilus versus Thunar
- Nautilus requires `gvfs` and `localsearch` (the former Tracker miners) and `tinysparql`, plus libadwaita/GTK4/GNOME
  libraries (about 38 dependencies on Arch; Nautilus' own package is 2 to 14 MB but the tree is many times larger):
  https://archlinux.org/packages/extra/x86_64/nautilus/, https://linuxfromscratch.org/blfs/view/git/gnome/nautilus.html
  (localsearch needed for Nautilus to start properly: same page; Debian lists gvfs, gvfs-backends, localsearch as dependencies:
  https://packages-pkgmirror-csail.debian.org/da/sid/nautilus). It also brings the search indexer (localsearch-3 miner that reads
  and indexes file content with extractors for PDF/images/Office), `gnome-autoar`, `gdk-pixbuf` loaders, and D-Bus services
  that auto-start. Attack surface: file-content parsers running in the user session, gvfs daemons (gvfsd-*, a lot of mount
  backends) auto-started over D-Bus, GTK4 + libadwaita (GNOME runtime, no Xfce integration), thumbnailing via
  `gnome-desktop`/bubblewrap thumbnailer.
- Thunar: GTK3, needs `gvfs` only for trash/mount (can be built without it), `tumbler` is an optional thumbnail service
  (not installed), no indexer, tiny D-Bus footprint, custom actions integrate with the section 6 right-click design.
- Recommendation: Thunar, with "Nautilus look" settings (sidebar, list view, path bar; Thunar can show a location bar and uses
  GTK themes). If the owner insists on Nautilus: install it in the GNOME-stack-free form is not possible; the cost is the
  gvfs + localsearch + tinysparql + GTK4/libadwaita set (about 150 packages incl. dependencies is my rough estimate,
  unverified) and masked services (`localsearch-3.service`, `localsearch-control`, `tracker-*`, all `gvfs-*-volume-monitor`)
  with SELinux denying them `dac_override`; still the dependency of Nautilus on localsearch makes "mask the indexer" a
  fragile workaround. A decision for the owner: one more RAM-only 100+ MB of resident libs for cosmetic preference.

## 7. Display and clipboard (guest to host)

### 7.1 Compare
| Option | Guest component | Clipboard | Exposure |
|---|---|---|---|
| VNC (QEMU built-in) | none, QEMU's display backend | no clipboard sync by the built-in server (QEMU `-vnc` has no clipboard channel in the baseline; a newer QEMU has `vnc` cut-text events: unverified) ; no TLS unless configured; bind to a unix socket (`-vnc unix:/run/user/.../vnc.sock`) | smallest guest code, no agent in the guest; limited features, no resolution change |
| SPICE + spice-vdagent | `spice-vdagent` (a guest daemon with X11 access) | automatic two-way; `disable-copy-paste` option exists on the QEMU side; with it on, anything the host copies (passwords) is readable by the guest and anything the guest copies is pushed to the host: https://lists.freedesktop.org/archives/spice-devel/2013-May/013301.html, https://bugzilla.redhat.com/show_bug.cgi?id=1320263 (CVE-2016-3066, spice-gtk clipboard hijack, rated low) | the agent is a root-ish daemon in the guest and a large QEMU/SPICE code base (QEMU developer: clipboard sync only for a trustworthy guest: https://lore.kernel.org/qemu-devel/20210129100226.GD4001740@redhat.com/) |
| Custom virtio-serial channel | tiny guest daemon `archvm-clip` (own user, SELinux domain) | explicit, one-shot, text only | smallest well-defined interface; code we own and can fuzz |
### 7.2 Recommendation
- Display: QEMU with SPICE for display only (`-spice unix=on,addr=/run/user/UID/archvm.spice,disable-ticketing=on,disable-copy-paste=on,gl=off,
  streaming-video=off,playback-compression=off`) or the simplest: VNC over a unix socket, with `virtio-vga` (or `bochs`/std VGA) and kernel `simpledrm`/`bochs-drm`
  only (no GPU stack in the guest). Unverified QEMU option spelling: check against the shipped QEMU. I prefer SPICE display without the agent
  and WITHOUT clipboard (disable-copy-paste on) because resize/cursor handling is better than VNC; VNC is the fallback.
  Rule: do not install `spice-vdagent` in the guest.
- Clipboard channel: `-device virtio-serial-pci -chardev socket,id=clip,path=/run/user/UID/archvm-clip.sock,server=on,wait=off
  -device virtserialport,chardev=clip,name=org.archvm.clip.0`. Guest sees `/dev/virtio-ports/org.archvm.clip.0` (kernel needs
  `CONFIG_VIRTIO_CONSOLE`; no other virtio-ports consumers; one port, one direction per command).
- Protocol (line framed, binary-safe length prefix): `GUEST->HOST: "PUSH <len>\n<text>"`, `HOST->GUEST: "PULL <len>\n<text>"`. Text
  only: reject anything not valid UTF-8, strip control characters except `\n` and `\t`, no NUL, max 64 KiB (a size limit configurable
  to 1 MiB), one message per user action, a 2 s rate limit. Never auto-send: the sender action is a click on a panel
  item, a keybinding (Ctrl+Alt+C "send selection to host") or the right-click menu entry from section 6 ("Send to host" reads
  the PRIMARY/CLIPBOARD selection through `xclip` as the user and writes the port); "Paste from host" sets the guest clipboard only after
  the user pressed it, and shows a notification with length and the first 40 chars; password-length strings are not logged,
  only sizes and hashes. All transfers are logged (time, direction, size, SHA-256 prefix) to the journal.
- Guest daemon: `archvm-clipd`, user `clip`, domain `archvm_clip_t`: read/write one chardev, connect to the session user's X
  through a unix socket with `xclip`-equivalent child? Prefer a user-level helper in the user session (the user's own
  `archvm-clip-send` writing to the chardev, via file permission group `clip`; chardev node labelled `archvm_clip_dev_t`,
  accessible to `staff_t` only through the helper's domain). No root, no network.
- Host helper (`tools/archvm-hostclip`): a small Python/Go program that listens on the unix socket, asks the user to confirm on
  the host for pushes to the host clipboard (`wl-copy`/`xclip`/`pbcopy`), size-limits, and sends host clipboard to the guest only
  when the user presses a hotkey/tray item ("send clipboard to VM" with a visible preview). It runs unprivileged, never touches the
  QEMU monitor. A malicious guest can only produce clipboard text under the user's confirmation; a malicious host is out of scope.
- Large data (files, wallets, seeds): same channel with a second port `org.archvm.file.0` and an explicit file dialog: out of
  scope for clipboard; keep as a later feature, it needs size and name sanitising.

## 8. Security alerts without the monitoring stack

Design: one small user-level daemon `archvm-alertd` (Python, ~300 lines, no third-party libs except `python-gobject`/`notify-send`
via `Gio.Notification` or `notify-send`, or a plain D-Bus `org.freedesktop.Notifications.Notify` call), started by the XFCE
session autostart. It runs as the user, so it needs READ access to logs without root:
- journald: the user is in group `systemd-journal` (read-only). Kernel messages (LKRG, oops, nft, OpenPaX) are in the journal as
  `_TRANSPORT=kernel`. Command: `journalctl -f -o json -k` and `-u tor`, `-g`.
- audit: AVC records. Without `auditd` and root, the audit netlink socket is not readable by the user; with
  `systemd-journald-audit.socket` enabled, audit messages land in the journal (`_TRANSPORT=audit`, field `_AUDIT_TYPE_NAME=AVC`),
  readable by the group. Enable `audit=1` on the command line and journald-audit; no auditd.
- Severity map and filters (everything else INFO or dropped; each rule has a rate limit of one notification per minute per class and
  a counter in the panel):
  | Class | Source / pattern | Severity | Notes |
  |---|---|---|---|
  | LKRG | kernel lines `LKRG:` / `[lkrg]` ("ALERT", "exploit", "bad_tree") | CRITICAL | persistent notification, "LKRG" button: show text. Format of LKRG messages: from the LKRG project, unverified here |
  | Kernel oops / BUG / panic / KASAN / UBSAN | `BUG:`, `Oops:`, `kernel BUG at`, `general protection fault`, `WARNING: CPU:`, `KASAN:`, `UBSAN:` | CRITICAL (WARNING: HIGH) | |
  | OpenPaX denial | the hybrid kernel's message format (check kernel-hybrid/ patches for the log string; I did not read them) | HIGH | e.g. "PAX: ... MPROTECT" -> tells that an app needs flag m or was exploited |
  | SELinux AVC | `type=AVC ... denied` with scontext `archvm_*` or `user_t`/`staff_t` only; ignore `dontaudit`-ed, ignore known-benign denials list in `/usr/share/archvm/avc-benign.list` | MEDIUM; denial of `execmem`, `execmod`, `ptrace`, `sys_module`, `setuid`, `dac_override` | HIGH |
  | seccomp kill | audit `type=SECCOMP ... sig=31` / `sig=9`, actions kill | HIGH | an app hit its filter; name `comm=` and `syscall=` shown |
  | segfault / core | kernel `segfault at` ... `in lib...` | MEDIUM | repeated segfaults of the same program in a minute = HIGH (exploit attempts crash a lot) |
  | nft kill switch | `ARCHVM-KS-*` and counter growth (section 3) | HIGH (V6/UDP/ICMP/OUT), MEDIUM (IN), INFO (redir_tcp) | |
  | Tor | `tor` journal: `Bootstrapped`, "clock", "Problem bootstrapping" | INFO/MEDIUM | |
  | Tetragon | if kept: Tetragon JSON export file `/var/run/cilium/tetragon/tetragon.log` filtered for `process_kprobe` policy matches: readable by the group `tetragon-log`; but hardarch's Tetragon needs root BPF and a large policy: **not kept** in archvm by my recommendation (see conflicts) | HIGH | |
  | USER-visible noise | rate-limit; collapse identical lines | | |
- Delivery: `notify-send -u critical|normal|low -a archvm "..."` with icons (`dialog-error`, `dialog-warning`,
  `dialog-information`) and the XFCE notification daemon (xfce4-notifyd is in desktop.txt:21); CRITICAL notifications have `-t 0`
  (never expire) and set `urgency=2`; plus a panel genmon item (section 4 style) showing a red/yellow count and a click opens a
  GTK list of the last 200 alerts kept in tmpfs `/run/user/UID/archvm-alerts.jsonl`. "Acknowledge" removes the red state.
- Test: a test mode `archvm-alertd --selftest` replays a corpus of sample kernel lines (LKRG, oops, AVC, seccomp, nft drop)
  through the parser; part of the repo tests (the notifier must fail closed: unparseable audit lines count INFO, never crash).
- No root: the alert daemon cannot read `/proc/kmsg`, `dmesg` is restricted: use journald only; `kernel.dmesg_restrict=1` stays on.
  Sources I did not read in this pass: the kernel-hybrid patches for the exact OpenPaX/LKRG message strings: unverified.

## 9. Root removal

What "no root" can mean (levels):
1. Root account locked (`root:!`), no login shell for root, `/etc/securetty` empty: root cannot log in, but PID 1 and system services
   still run as UID 0.
2. No privilege-escalation tools: remove `sudo`, `su`, `pkexec` and `polkit` GUI agent (or keep polkit only with the fixed rules in
   sections 4/5), `doas`, `mount`/`umount` set-uid bits, `passwd`, `chsh`, `newgrp`, `unix_chkpwd` set-uid (use a PAM stack with
   no password prompts: the user has no password: `passwd -d` is dangerous; set `pam_permit` for the local autologin
   only; LightDM autologin). `find / -perm /6000` returns nothing: remove SUID by `rpm`-style stripping at build time and mount
   everything `nosuid`. Capabilities (file caps) removed from `ping` etc.
3. SELinux: the interactive user is `user_u` (`user_t` domain: no `sudo`, no `su`, no setuid transitions, no `execmem` unless allowed
   per app, `sysadm_r` not reachable). hardarch's interactive domain is `staff_t` with `sysadm_r` via sudo
   (selinux/modules/hardarch_staff.te, hardarch_sysadm.te): archvm replaces that with `user_u:user_r:user_t` and
   a custom per-app domain set. The domain labelled UID 0 processes (`init_t`, services) remain: root exists for PID 1,
   unreachable by any login path.
4. Services under their own users: `tor`, `NetworkManager`, `archvm-mon`, `clip`, `polkitd` (if kept), `messagebus`, `systemd-journal-*`
   (`systemd-journald` is root by design, as is `systemd` PID 1, `udevd`). The honest statement: UID 0 is still used by PID 1
   and a handful of daemons; "no root" = no login/escalation path to it for the interactive user and no UID 0 shell.
5. Kernel: `kernel.modules_disabled=1` (set after boot), `kernel.kexec_load_disabled=1`, `kernel.unprivileged_bpf_disabled=1`,
   `/dev/mem`, `/dev/kmem` removed, `CONFIG_MODULES=n` in a trimmed kernel (owner wants trimmed), `ptrace_scope=2`,
   `dmesg_restrict=1`, `kptr_restrict=2`, `perf_event_paranoid=3` (kernel-dependent): general kernel hardening knowledge, hardarch
   already ships cmdline matrices (docs/CMDLINE-MATRIX.md).
What the user cannot do in a session: change system config, install packages (the image is read-only), mount/umount, edit
`/etc`, set the clock without the section 5 unit, change the firewall, run `tcpdump`/`nft`/`ip`, start services (except
the fixed units), load a kernel module, run `strace`/`gdb` on others, change network settings in NM (no `nmcli` network
control: policy `org.freedesktop.NetworkManager.*` denied by polkit), `ping`, mount USB sticks. The only privileged acts are
the allowed unit starts: Tor control (4), set time (5), shutdown/reboot (logind), nothing else.
Preset at build time: all users and groups and their UIDs (fixed, no `useradd` at runtime); the user's home on tmpfs
with skeleton; `/etc/shadow` with locked accounts; `/etc/sudoers` absent; `nosuid,nodev` mounts; SELinux `semanage login -a -s user_u
__default__` and `/etc/selinux/archvm/contexts/users/user_u`; polkit rules; systemd units with `DynamicUser`/`User=`;
nft ruleset; torrc; NM conf; resolv.conf; time-set unit; the clipboard udev rule and device labelling; the app wallet
directories as tmpfs with label; `kernel.modules_disabled` via `/etc/sysctl.d`; the root filesystem is a read-only squashfs
(RAM overlay for /var, /tmp, /home). Open point: with no root, debugging a broken image needs a separate "maintenance"
boot entry (kernel parameter `archvm.maint=1` in a different image build, not in the production image).

## Conflicts and risks

1. LibreWolf over Tor is discouraged by LibreWolf itself (fingerprint class; https://librewolf.net/docs/faq/); the owner wants "better
   than Tails" anonymity. Recommendation: keep LibreWolf (owner's choice) but document that it gives IP anonymity only; offer Tor
   Browser as an option in a later build; keep `resistFingerprinting` and letterboxing on.
2. JIT vs OpenPaX: LibreWolf already needs flag m (Containerfile:7-17). Flag m on a browser weakens the MPROTECT of the biggest attack
   surface. Recommendation: JIT off by default in LibreWolf (the FAQ describes the switch), flag m only for the case of failure; Psi+
   without WebEngine; Monero GUI with `QV4_FORCE_INTERPRETER=1` or CLI only; Electrum python with flag m only if the test shows it
   is required.
3. RAM: the guest holds the OS, all container images (squashfs in RAM), Tor, a browser (600 MB-1.2 GB) and two Qt apps.
   Recommendation: minimum 4 GB guest RAM, 6 GB recommended; zram off (no swap, so no secrets on disk) and `vm.overcommit_memory=2`
   discouraged; test with the profile of the hardest workload.
4. Psi+ has no signed releases and the repo is a rolling snapshot tree: unverified provenance for the least-trusted component.
   Recommendation: pin a commit hash, build in the container, reject if the Arch AUR/extra build differs (second source).
5. Tox over Tor is TCP-relay only, slower and with some relays unreachable; wiki guidance is old (Tox wiki above). Recommendation:
   test on qTox 1.18.6 before shipping; keep a fixed TCP-relay list; accept no voice/video.
6. QEMU user networking gives the guest reachability to the host's loopback via 10.0.2.2 and no host-side leak capture; a tap
   interface needs one-time host root setup. Recommendation: tap + host nft for the leak-checked profile, slirp as a convenience profile
   with a warning.
7. Transparent proxying creates one stream-isolation class for non-SOCKS apps, `DNSPort` is UDP-only/no TXT, and `.onion` is mapped to
   virtual addresses that apps may log or cache. Recommendation: SOCKS for every named application, transparent only as a net,
   alert on `redir_tcp`.
8. Time: user report says about +-24 h works, +-48 h fails; no authoritative tolerance. Recommendation: accept an unconfirmed clock
   not at all: set from the host clock via `-rtc base=utc,clock=host` and confirm by hand; test with +-1 h, +-12 h, +-30 h in
   the test plan.
9. Root removal vs maintenance and vs hardarch's `sysadm_r`/sudo-based launcher (hardarch_browser.te comment: "The launcher
   (sudo -> browser-run, sysadm_t) starts podman"): LibreWolf is started through sudo in hardarch; archvm must replace this with a
   root-less path (rootless podman needs user namespaces and `newuidmap` set-uid helpers: conflict with "no SUID"), or a
   fixed system unit started through the polkit rule of section 4. Recommendation: system units per container, run by systemd as
   the container user, with socket activation of the X server; no rootless podman.
10. Nautilus is a large dependency tree (gvfs, localsearch, tinysparql, GTK4) against "remove everything that could weaken
    security". Recommendation: Thunar; Nautilus only on the owner's explicit decision.
11. Tetragon needs root BPF and is a large policy surface; the owner dropped the monitoring stack. Recommendation: not kept; the alert
    daemon covers LKRG, AVC, seccomp, nft instead; reconsider only for specific exec/ptrace policies.
12. SPICE agent clipboard is auto two-way (CVE-2016-3066 class). Recommendation: explicit virtio-serial channel (section 7) and
    `disable-copy-paste` on SPICE; no `spice-vdagent`.
13. Monero Simple mode of the GUI uses public remote nodes automatically (downloads page) and would bypass the chosen onion node
    unless the proxy is forced; the kill switch makes this fail rather than leak. Recommendation: CLI with `--proxy` and
    `--daemon-address *.onion`; GUI only in Advanced mode with a node preset.
14. Sources not fetched or unverified in this pass: the Tor wiki transparent-proxy page (403), the Tails time design page (404),
    qTox settings key names, polkit action names, OpenPaX/LKRG log strings, QEMU option spellings. They are marked
    "unverified" above and must be confirmed before implementation.
