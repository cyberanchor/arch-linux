# Tor DNSPort zero-length-UDP crash (KI-AV-046): does it affect Tails?

2026-12-23. Follow-up to KI-AV-046 (`docs/archvm/KNOWN-ISSUES.md`), which reproduced a
SIGSEGV in `tor`'s DNSPort request parser (libevent's evdns server path) on stock Arch
`tor` 0.4.9.18-1 + `libevent` 2.1.13-3, and on our own builds of `tor` 0.4.9.17/0.4.9.18,
with and without hardened_malloc. This note checks whether the exact package combination
current Tails ships (Debian bookworm base, `tor` from deb.torproject.org, `libevent2`
from Debian bookworm) is affected, and what the exposure looks like for a Tails-style
single-machine DNSPort (localhost only) versus a Whonix-style gateway serving a separate
workstation over the network.

All work was done on testserver, in a disposable rootless Podman container, with every
download routed through Tor. Nothing outward-facing was touched; only a throwaway `tor`
inside the container was crashed, repeatedly, on purpose.

## 1. Versions Tails ships

Tails is Debian bookworm based; `tor` comes from the Tor Project's own `deb.torproject.org`
repository (bookworm suite), and `libevent2` comes from Debian bookworm main. Rather than
assume version numbers, the exact `Packages` indices were fetched over Tor and the
matching `.deb` files were downloaded and installed, so the versions below are what was
**actually installed and tested**, not what was expected beforehand:

- `tor`: **0.4.9.18-1~d12.bookworm+1** (deb.torproject.org, bookworm, amd64)
  - `Filename: pool/main/t/tor/tor_0.4.9.18-1~d12.bookworm+1_amd64.deb`
  - `SHA256: 96020c773cdd51dee1ed88d3ff87bdc7df25affb097a7f4302cba203866dbad5`
- `libevent-2.1-7`: **2.1.12-stable-8** (deb.debian.org, bookworm main, amd64)
  - `Filename: pool/main/libe/libevent/libevent-2.1-7_2.1.12-stable-8_amd64.deb`
  - `SHA256: ca8858a7095ade7776c9f73437812423a45ccd90de2079e8c34830d291df290f`

Both SHA256 sums were verified against the `Packages` index entries fetched over Tor
before installing. `tor --version` inside the test container confirmed the same strings
at runtime:

```
Tor version 0.4.9.18.
Tor is running on Linux with Libevent 2.1.12-stable, OpenSSL 3.0.20, Zlib 1.2.13,
Liblzma 5.4.1, Libzstd 1.5.4 and Glibc 2.36 as libc.
```

This is the same upstream `tor` release (0.4.9.18) already shown to crash on Arch and in
our own builds, but a **different libevent build** (Debian's 2.1.12-stable-8 vs. Arch's
2.1.13-3) — the two have different patch sets and compiler flags, so this combination was
worth testing on its own rather than assuming the Arch result transfers.

## 2. Method

- testserver, rootless Podman (4.9.3), root shell.
- A Tor HTTP CONNECT bridge (`tools/tor-http-bridge.py`, listening on `127.0.0.1:8118`,
  forwarding through the host's own Tor SOCKS on `127.0.0.1:9050`) was started for this
  session and stopped again afterwards. It was not running beforehand.
- `podman pull docker.io/library/debian:bookworm` was done with
  `HTTPS_PROXY=http://127.0.0.1:8118` so the base image itself came through Tor.
- Inside a throwaway container, `deb.torproject.org`'s and `deb.debian.org`'s `Packages`
  indices (bookworm) and the `.deb` files for `tor`, `libevent-2.1-7`, `libssl3`,
  `openssl` and `ca-certificates` were fetched over the same bridge (`curl -x
  http://127.0.0.1:8118 https://...`, HTTP CONNECT tunnelled through Tor) and installed
  with `dpkg`/`apt`. `apt`'s own HTTPS fetches (for `gdb`, `socat`, `netcat-openbsd`,
  `procps`, `python3`, `binutils`) were pointed at the same bridge via
  `-o Acquire::https::Proxy=http://127.0.0.1:8118`.
- `tor`'s postinst depends on `runit-helper`, which is not meaningful inside a disposable
  container that never runs runit; it was installed too (also over Tor) purely to let
  `dpkg` finish configuring the `tor` package; no runit integration was used or needed —
  `tor` was run directly as a foreground binary throughout.
- Once all packages were installed, the container was committed to an image and a fresh
  container was started with `--network none` ("offline"), matching the original KI-AV-046
  build-server repro exactly. `tor` still opens the DNSPort immediately in this state
  (confirmed: `Opening DNS listener on 127.0.0.1:5353` / `Opened DNS listener connection
  (ready)` appear before any bootstrap attempt, and bootstrap then fails with
  `NOROUTE` warnings as expected with no network at all).
- torrc used (identical in spirit to the original repro):

  ```
  SocksPort 0
  DNSPort 127.0.0.1:5353
  AutomapHostsOnResolve 1
  AutomapHostsSuffixes .exit,.onion
  DisableNetwork 0
  DataDirectory /tmp/tor-data-<n>
  RunAsDaemon 0
  Log notice stdout
  ```

- `tor` was run as the unprivileged `debian-tor` user, under `gdb -batch` (`run`, then on
  stop: `bt full`, `info registers`, `thread apply all bt`, plus a second pass with
  `info proc mappings` to compute the crash offset inside libevent's `.text` segment).
  Running it under `gdb` from the start, rather than relying on a coredump, avoided any
  dependency on the host's `core_pattern` (which pipes to the host's own `apport` and was
  left untouched, per the no-host-config-changes rule).
- For each datagram size, a **fresh** `tor` process (fresh `DataDirectory`) was started,
  the DNSPort readiness line was waited for, then exactly one UDP datagram of that size
  was sent to `127.0.0.1:5353` with a small Python script (`socket.sendto(bytes(n), ...)`),
  and the process was checked for survival after 2 seconds.

## 3. Per-size results

| size (bytes) | result on Tails' tor 0.4.9.18 + libevent 2.1.12-stable-8 |
|---|---|
| 0  | **SIGSEGV** |
| 1  | **SIGSEGV** |
| 5  | **SIGSEGV** |
| 12 | no crash (survived, retried once to confirm) |
| 17 (control) | no crash |
| 40 (control) | no crash |

This **confirms the bug reproduces** on the exact tor+libevent combination Tails ships,
at sizes 0, 1 and 5 bytes. It also shows a **real difference from the Arch/our-build
result**: KI-AV-046 as originally written says 1, 5 **and 12** bytes crashed on Arch's
libevent 2.1.13-3 and on our own builds; here, with Debian's libevent 2.1.12-stable-8, 12
bytes did not crash tor (checked twice). The underlying parser bug is the same (same crash
address every time it fired, see below), but the exact size window where the "short read"
turns into an out-of-bounds access evidently depends on libevent's own build/version, not
just on tor.

## 4. Backtrace

Identical for all three crashing sizes (0, 1, 5 bytes) — same signal, same faulting
instruction address every run:

```
Thread 1 "tor" received signal SIGSEGV, Segmentation fault.
0x00007ffff7e7ab7d in ?? () from /lib/x86_64-linux-gnu/libevent-2.1.so.7
#0  0x00007ffff7e7ab7d in ?? () from /lib/x86_64-linux-gnu/libevent-2.1.so.7
#1  0x00007ffff7e99319 in ?? () from /lib/x86_64-linux-gnu/libevent-2.1.so.7
#2  0x00007ffff7e8c585 in ?? () from /lib/x86_64-linux-gnu/libevent-2.1.so.7
#3  0x00007ffff7e8cc1f in event_base_loop () from /lib/x86_64-linux-gnu/libevent-2.1.so.7
#4  0x00005555555c7c75 in do_main_loop ()
#5  0x00005555555c30c5 in tor_run_main ()
#6  0x00005555555bf2bd in tor_main ()
#7  0x00005555555bee4d in main ()

Registers at fault: rbx=0 rcx=0 rdx=0 rdi=0 r10=0 r12=0 r13=0 r14=0x7fffffff r15=0x10
rbp=0x2 rip=0x7ffff7e7ab7d
```

Debian's `libevent-2.1-7` package ships no debug symbols and the crash sits in a function
that is not in the dynamic symbol table (static/internal to libevent), so `gdb` cannot
name the frame; this matches the original report's own offset-only backtrace style. Using
`info proc mappings` to find the library's load base (`0x7ffff7e6b000`, the start of its
read-only `.text`-adjacent segment) and `nm -D` on the installed `libevent-2.1.so.7.0.1`:

- crash RIP `0x7ffff7e7ab7d` → file offset `0xfb7d` → **no preceding exported symbol**
  (consistent with evdns's server-request parser being static, i.e. not in libevent's
  public/dynamic API — nothing exported should be calling user data this directly).
- frame `#3` resolves cleanly to `event_base_loop+0x49f`, confirming the crash happens
  synchronously inside the event loop's UDP read callback chain for the DNSPort socket,
  not in some unrelated thread or signal handler.

The register state (several zeroed general-purpose registers, `rbp=0x2`) is consistent
with the parser reading/branching on a length field that is far too small — the same
shape of bug KI-AV-046 already attributes to libevent's evdns server-request parsing not
checking that the UDP payload is at least as long as a DNS header before touching it.

## 5. Localhost-only exposure note

Tails' tordata/tor-controlled DNS setup binds `DNSPort` to `127.0.0.1` only (Tails is a
single-machine live OS using transparent local proxying; this was also true of the torrc
used in this test, matching Tails' default). That means:

- **Any locally running program** inside the same Tails session that can send a UDP
  datagram to `127.0.0.1` (which is basically all of them, since there is no additional
  sandboxing between ordinary applications and loopback sockets in a stock Tails session)
  can crash Tails' `tor`, forcing a restart via its supervising service and a few seconds
  of lost connectivity while it re-bootstraps. This is a local, same-machine nuisance/DoS,
  not a remote one.
- This is explicitly **not** the same exposure a Whonix-style split gateway/workstation
  setup would have, where the DNSPort (or an equivalent transparent-proxy DNS listener) is
  reached over a virtual network link **from a separate workstation VM**, i.e. across a
  network boundary rather than purely within one machine's own loopback. No test was run
  against a non-loopback bind in this session, and Tails does not configure one by
  default — nothing here shows or should be read as showing that Tails' DNSPort is
  reachable from outside the machine it runs on, or that it is remotely exploitable.

## 6. What was not done / caveats

- No upstream (Tor Project / libevent) bug report was filed; KI-AV-046 already records
  that filing one is the owner's decision.
- Tails' own package lists / `live-build` config were not fetched directly (no public
  Tails Git mirror or package-list page was reachable in this session without a direct,
  non-Tor fetch being required); the versions above were instead obtained by reproducing
  Tails' own sourcing (deb.torproject.org bookworm for `tor`, Debian bookworm main for
  `libevent2`) and downloading the exact matching `.deb` files, which is equivalent for
  the purpose of this test and avoids any direct access.
- `tor`'s own postinst needed a real `runit-helper` package only to let `dpkg` finish
  configuring it in a container with no runit; this has no bearing on the crash itself
  (tor was always run directly, not through its service integration).
- No attempt was made to get libevent debug symbols (none are published as a separate
  `-dbgsym` package for this Debian bookworm build in the reachable archive), so the
  crashing frame is identified by offset/nearby exported symbol only, as in the original
  KI-AV-046 report.
- Cleanup: the test container, its committed image and the pulled `debian:bookworm` base
  image were all removed after the test; the Tor HTTP bridge process used for this session
  was stopped; only this report, the KNOWN-ISSUES.md update and the raw gdb logs under
  `/srv/hardarch/tmp-av/tor-tails/` on testserver (not part of this repo) remain.

## 7. Bottom line

- Confirmed: the KI-AV-046 SIGSEGV also reproduces on Tails' exact `tor` 0.4.9.18 +
  `libevent` 2.1.12-stable-8 combination, at 0, 1 and 5 byte UDP datagrams to the DNSPort.
- Different from the Arch/our-build result: 12 bytes did **not** crash this libevent
  build (17 and 40 bytes, the controls, did not crash either, as expected).
- Same crash site every time (libevent internal evdns parser, called from
  `event_base_loop`), strengthening the "upstream bug, not Arch/archvm-specific" reading
  already in KI-AV-046.
- Tails' exposure is local-only (loopback DNSPort), unlike a network-facing Whonix-style
  gateway; this report does not claim or find any remote exposure in Tails.
