# archvm A3 | LibreWolf candidate review

22 December 2026 · Review alongside [the comparison](../docs/archvm/BROWSER-HARDENING.md)
and [the original DNS and JS measurements](20261222T1405Z-archvm-librewolf-dns-js.md).

**Pre-build results only.** The candidate uses the existing signed LibreWolf
161.0-1 source. Keep the working package and the independent DNS build in
place until the candidate archive passes its own tests. There is no identity
reset or Tor controller integration.

## Changes to review

- [Recipe](../world/patches/librewolf.sh) applies a source patch before PGO
  and appends the parent-process channel filter to BrowserGlue. The optional
  `ARCHVM_NO_JIT=1` build checks the generated JS_CODEGEN_NONE setting and
  header in both PGO stages. The regular build retains the backend with the
  same locked runtime controls. Neither variant relaxes the Gecko sandbox.
- [Network and engine policy](../world/patches/librewolf-archvm.cfg) includes
  the SOCKS5 DNS key explicitly, first-party isolation, letterboxing, locked
  JS compiler preferences, WebAssembly off in both modes, WebRTC and HTTP/3
  off, and WebGL disabled. Ordinary JS runs in Hardened. Strict disables page
  scripts. Pages depending on these features can lose functionality.
- [SOCKS filter](../world/patches/librewolf-isolation.js) partitions tokens by
  Gecko first-party domain, private browsing and container IDs. A fresh UUID
  is used for an unknown domain. The 4096-entry limit bounds memory. Eviction
  can cause a returning site to receive a new token. The token also keys
  Gecko's connection pool. A and B can still have the same exit IP.
- [Onion patch](../world/patches/librewolf-onion.patch) carries eight distinct
  SOCKS replies through the socket layer and DocShell into a fixed English
  message on the existing connection error page. Review the new network error
  numbers 150–157 on each rebase. The [Tor listener](../overlay-archvm/rootfs/etc/tor/torrc)
  enables ExtendedErrors only on the browser port.
- [Desktop launcher](../world/patches/librewolf-mode) starts a private Xephyr
  display, temporary profile, xfwm4 and D-Bus session for each entry. Desktop
  links open a new Hardened session. Both entries accept HTTP, HTTPS, local
  file URLs and about:blank. The raw CLI remains usable for headless testing.
  This is desktop separation. The user ID, home directory and kernel are
  shared. SELinux restrictions on direct display and file access require a
  real enforcing guest. The wrapper alone cannot contain a compromised process.

## Evidence for reviewers

| Test | Observed result | Boundary |
| --- | --- | --- |
| [Recipe fixture](../test/archvm-librewolf-recipe.sh) | Both settings applied twice, partial patch rejected, installed both desktop files and retained policy entries | Placeholder assets and original Arch PKGBUILD |
| [SOCKS and mode driver](../test/archvm-browser-offline.py) | 49 locked settings per mode. A and B used distinct groups. Shared image matched the page group. A reused its group on return. | Actual 161 binary, isolated mock SOCKS, pre-build JS filter injection |
| Script fixture | Hardened sum 2399992, Wasm unavailable in page and dedicated worker, RTCPeerConnection unavailable. Strict title stayed static. | One synthetic page per site, three navigations per mode |
| [Desktop test](../test/archvm-browser-x11.sh) | Hardened title changed, Strict title stayed static. Both rejected unauthenticated X access and cleaned up on nested display shutdown. | Xvfb parent, actual Xephyr, xfwm4, project glycin, previous browser plus new preferences |
| Source preflight | Source signature passed, five patch targets applied, syntax checks passed, mach configure completed with profile generation and --disable-jit | Initial header probe ran before the header existed. The recipe checks it after compilation. |
| Guest model and inventory | All four release/debug and SELinux model combinations reported zero discrepancies. Wrong-target and incomplete kernel inventory tests passed. | No guest boot in these tests |

The first X test relied on a legacy window title lookup and could not see
the marker. The test now checks the window manager's client list and UTF-8
titles. The fixture deliberately closes Xephyr after each check, which causes
X disconnect messages. Fresh profiles emitted lockstore messages for the
HTTP cache key. The GUI check covers neither cache persistence nor ordinary
user shutdown.

## Reproduction

Run on the builder from a matching checkout. These examples use the saved
old archive only for pre-build tests. Select exact archive paths.

```bash
bash test/archvm-librewolf-recipe.sh /srv/hardarch/world/pkg/librewolf/PKGBUILD
PREBUILD=1 bash test/archvm-browser-offline.sh "$LW" "$HM"
PREBUILD=1 bash test/archvm-browser-x11.sh "$LW" "$HM"
ARCHVM_NO_JIT=1 bash tools/archvm-browser-candidate.sh
```

[The candidate builder](../tools/archvm-browser-candidate.sh) creates fresh
output, source, recipe and test paths and verifies input hashes after waiting
for the world job. Both package tests run without injection and without
external networking. The installed package must pass the SOCKS matrix for
the generic reply and all eight extended replies. Keep the archive path and
SHA-256 together because different candidates can have the same package name.

The initial run was queued on workserver at 14:44 UTC under
`/srv/hardarch/tmp-av/lw-hardening.z54tyCR5/final/archvm-browser.eMRfOkmM`.
The run directory contains SHA256SUMS and run.log. build.log starts after
the independent world build exits.

## Remaining release checks

1. Verify the archive, source integration, SHSTK, mode tests and graphical
   tests. Reject a build if its built-in filter or network error mapping fails.
2. Repeat the Tor DNS and surf tests with the final archive. Confirm group
   boundaries for cross-site redirects, frames, workers and pooled requests.
3. Test enforcing guest labels, socket permissions, loss and restart of Tor,
   browser sandbox status, uBlock Origin, downloads, memory, fonts, and
   ordinary desktop shutdown. Keep KI-AV-003, KI-AV-026 and KI-AV-027 open
   until their evidence is complete.
