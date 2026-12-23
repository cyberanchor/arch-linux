# Second builder ("testserver") and the LibreWolf 162.0.1 build on it (2026-12-22/23)

Result: LibreWolf 162.0.1-1 built on testserver (package below). X11 test passes in all three modes. The offline test passes
everything except the onion diagnostic text on about:neterror (new defect KI-AV-049). SHSTK check fails as in KI-AV-028.
The PGO profile merge that broke the build on workserver succeeded here (no "hanging at shutdown", no profraw errors).

## Package
- `/srv/hardarch/tmp-av/lw162/out-testserver/librewolf-162.0.1_1-1.1-x86_64.pkg.tar.zst` on testserver and on workserver (same path), 121,767,236 bytes
- sha256 `cc7a4a2017d7235d172765524fdb63a18e0da858065dac305c30e4b24defded4` (checked on both ends; `SHA256SUMS`, `librewolf.unmarked`, `librewolf.noibt` next to it)
- built from recipe sha256 PKGBUILD bc11c27b...ddc94f, source sha256 bd73aa4a...13a3, hardened-malloc 91ef4ed0...b5, image 42e6e670...3500 (ID verified after load)

## What was changed on testserver
1. The one config change: `apt-get update` + `apt-get install tor` (Ubuntu 24.04 repository, tor 0.4.9.11-0ubuntu0.24.04.1), unit `tor@default` enabled and
   started by the package. The package's default torrc is untouched: SocksPort 127.0.0.1:9050 only, no ORPort, no exit, no ControlPort. Bootstrapped to 100 % in 15 s.
   This one download (apt, with its dependencies) went direct: the bootstrap exception. Everything after it went through Tor
   (`socks5h://127.0.0.1:9050`, one SOCKS username per transfer).
2. New directories only: `/srv/hardarch/{world/{snap,srcdest,status,logs},own/out/hardened-malloc,tmp-av}`, `/srv/hardarch/world/out/glycin`, `/opt/arch-linux-wt/archvm`
   (git clone through Tor, branch archvm). Podman image `localhost/hardarch-world:20261128-133935` loaded. Nothing existing was touched, no reboot, no sysctl, no swap change.
3. Runtime only (nothing persistent): during one failed attempt I `SIGSTOP`/`SIGCONT`ed the clang++ jobs inside the build container.

## Transfers (all through usa and Tor, no direct server-to-server path, nothing stored on usa)
| What | Size | Time | Speed | Check |
|---|---|---|---|---|
| world image, workserver -> testserver (`podman save | zstd -3 | podman load`) | 344.9 MB compressed (1.15 GB image) | 719 s | 0.48 MB/s | image ID 42e6e670...3500 equal |
| LibreWolf source tarball + .sig, testserver direct through Tor | 1,176,837,661 bytes | 266 s | 4.4 MB/s | sha256 bd73aa4a...13a3 equal; GPG GOODSIG/VALIDSIG, primary key 662E3CDD6FE329002D0CA5BB40339DD82B12EF16 |
| recipe, hardened-malloc, glycin (2 packages), SNAPSHOT | about 8.6 MB | seconds | | sha256 list made on the source, 0 mismatches |
| snapshot subset (229 packages + .sig + core.db/extra.db) | 430.7 MB | 681 s | 0.63 MB/s | 460 files, sha256 list, 0 mismatches; `pacman -Sw` dry run in the image: all present, signatures OK |
| package, testserver -> workserver | 121.8 MB | 147 s | 0.83 MB/s | sha256 on both ends |

The workserver side of the Tor path is the limit: about 0.5-0.8 MB/s for one stream, and 4 parallel streams were slower (0.22 MB/s total), so the full snapshot
(3.6 GB, 3660 pool files, hard-linked three times on the source) was not copied: at that speed it would have taken 2 h or more. Instead I computed the closure
with `pacman -Sp` in the image on workserver (depends + makedepends + checkdepends of the recipe, the X11 test's package list, glycin's dependencies, hardened-malloc),
copied exactly those 229 packages and the two dbs into `snap/{core,extra}/os/x86_64` and verified with the dry run. `snap/pool` is NOT on testserver (build.log and tests never needed it).
One earlier image transfer died after 43 MB with "Read error / premature end" (stream cut, no error text); the rerun with stderr captured went through.
A first 4-stream attempt at the full snapshot was stopped after about 100 MB and deleted.

## Build
- Third attempt succeeded: container started 2026-12-22 23:05:43 UTC, `makepkg` finished 02:10:53 UTC = about 11,100 s (3 h 05), tests until 02:12.
  Workserver's 161 build: 7241 s on 12 cores (the 162 attempt there ran at load 11 and failed after 86 min).
  Stage split on testserver: instrumented build 84 min (mach), profile run + merge a few minutes, final build about 80 min.
- Attempt 1 (tool as is, `--memory 24g --memory-swap 36g`): killed by me after 82 min. The container sat at memory.max (memory.events `max` 159118), I/O pressure 95 %,
  rustc (`gkrust`, 18.8 GB RSS) stopped making progress (CPU time frozen at 32:43 for 12 min). Cause: testserver has 4 GB swap, workserver much more.
- Attempt 2 (`MEM=27g`): the kernel OOM-killed rustc (`gkrust`) at anon-rss 24.5 GB (+ about 4 GB swapped), build failed after 69 min. Logs: `/srv/hardarch/tmp-av/attempt{1,2}-*.log` on testserver.
- Attempt 3 (`MEM=30g`, swap allowance 4g): passed. Peak rustc RSS 26.3 GB, container at the limit for short moments (events `max` 562 in total), swap peak 3.97 GB, no OOM kill.
  Memory log: `/srv/hardarch/tmp-av/mem-attempt3.log`. So a Firefox-class PGO+LTO build of LibreWolf needs about 30 GB of RAM+swap in the container; 31 GB RAM with 4 GB swap is just enough, with nothing else running.
- Tool: `tools/archvm-browser-candidate.sh` hard-codes `--memory 24g --memory-swap 36g` and `W=/srv/hardarch/world`, `OUTBASE=/srv/hardarch/tmp-av`, hardened-malloc at
  `/srv/hardarch/own/out/hardened-malloc/`, the glycin package under `$W/out/glycin/` (x11 test), and waits for a container `world-librewolf-main`. New wrapper
  `tools/archvm-testserver-build.sh` (`MEM`, `SWAPX`, default 27g/4g; I used `MEM=30g`) runs a temporary copy with other limits; the original is unchanged.

## Tests (package cc7a4a20...)
- SHSTK: FAIL as in KI-AV-028. Unmarked: `usr/lib/librewolf/libgkcodecs.so`, `usr/lib/librewolf/libxul.so`. No IBT: `libmozavcodec.so`, `libmozavutil.so` (`librewolf.noibt`; list not seen before, probably the bundled ffmpeg parts).
- Offline test (tool as is): hardened mode: 48 locked preferences PASS, page/worker/image through SOCKS without credentials PASS (no wasm), generic SOCKS error (reply 4) -> `about:neterror?e=dnsNotFound` PASS;
  then FAIL at the first extended error: `missing onion diagnostic F0`. The tool stops there, so the other two modes did not run in that call.
  To get the rest I ran a scratch copy of the test (not committed) with only that check turned into a printed note: hardened 48 prefs PASS; hardened-wasm 48 prefs, wasm
  object/object/42 only there, PASS; strict 48 prefs, static page PASS; no SOCKS credentials in any mode. All eight replies F0-F7 end on
  `about:neterror?e=connectionFailure&...&s=archvm-onion-0..7`, so the SOCKS layer, the error mapping and docshell part of `librewolf-onion.patch` work on 162.0.1.
- Missing: the text `Tor 0xF0 ...` on the page (KI-AV-049). `document.body.innerText` is empty even after 10 s, also for the generic error: body class `felt-privacy-body`.
  In 162 `aboutNetError.mjs` `main()` only calls `initPage()` (where the patch adds the note) when `NetErrorCard.isSupported()` is false; otherwise it replaces the body with the custom element
  `net-error-card` and `initPage()` never runs. The patch needs a change in `net-error-card` (or a pref that selects the legacy page), the test needs to read the card's shadow DOM.
- X11 test: PASS hardened, PASS hardened-wasm, PASS strict (`empty cookie rejected` on the nested display for each).
- The tool's final result is "Exit 1" because of the SHSTK check and the offline FAIL; the package itself was built and is intact.

## Not done / open
- `snap-20261222` was not touched. The workserver copy of the package is only in `out-testserver/`, not in `world/out`.
- The tool should take its memory limit from an env var (KI-AV-048); recipes needing less than 30 GB are not affected.
