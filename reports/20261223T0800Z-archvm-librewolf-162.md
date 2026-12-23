# archvm: LibreWolf 162.0.1 in the RC1 images (2026-12-23)

Package `librewolf-162.0.1_1-1.1-x86_64.pkg.tar.zst`, 121,792,594 bytes, sha256
`96981a333a6b47e2b9e23b52f197f5da17b2237e0123947f516beb1d26d64d01` (built on testserver, run dir `archvm-browser.hqboTlcM`, with 9e3efa9 =
KI-AV-049 and 892a512 = KI-AV-029). Hash checked on testserver, on workserver `tmp-av/lw162/out-final/` and in `world/out/librewolf/`.
Transfer testserver -> usa -> workserver over Tor, nothing stored on usa. A parallel agent had written a partial copy and a SHA256SUMS to the same
place (the first two attempts ended on wrong hashes); the final copy went in 20 MB resumable chunks into a `.part` file and was moved into place
only after the hash matched.

## Fixes of this session
| Commit | What |
|---|---|
| `913764f`, `b7abcce` | candidate tool puts the overlay launcher (and the desktop files) into the run dir; the x11 test failed only for that harness reason (two parallel fixes, `f12db91` removes the duplicate lines) |
| p7 test (this commit) | `shot()` wakes the guest display first (a blanked display gave 436-byte black PNGs, seen for strict and the onion step); new onion step: a v3 address with a wrong checksum, Tor answers F6 at once, the screenshot shows "Tor 0xF6" ([png](20261223T0800Z-archvm-librewolf-162/onion-error-f6.png)); the text itself cannot be read from outside the guest, so the check is browser running + no AVC and the PNG is for the reviewer |

## Tests on the package
| Test | Where | Result |
|---|---|---|
| `archvm-browser-offline.sh` (tool's own run) | testserver | PASS hardened, hardened-wasm, strict; 49 locked prefs; generic and eight extended SOCKS errors (F0-F7) incl. the note text |
| `archvm-browser-x11.sh` (only this, package not rebuilt) | testserver | PASS hardened ARCHVM-ACTIVE, hardened-wasm ARCHVM-WASM, strict ARCHVM-STATIC, exit 0; includes the package-shape asserts (no `/usr/bin/librewolf-mode`, one desktop entry) |
| `archvm-librewolf-recipe.sh` | testserver | PASS recipe and package fixture |
| `archvm-librewolf-dns.sh` (hostile user.js) | workserver | PASS, 49 prefs expected, 0 mismatches, leak counters t=0 final=0 |
| `archvm-librewolf-malloc.sh` | workserver | 17 pass, 0 fail |
| `archvm-librewolf-surf.sh` | workserver | RESULT PASS, 19 sites ok, leak counters 0, 0 minidumps (YouTube embed refuses, Facebook onion NSS error: site-side) |
| `archvm-librewolf-onion.sh` | workserver | RESULT PASS, 37 onion sites ok, 37 network-error (offline onions are reported, not fatal), leak counters 0 |

SHSTK (KI-AV-028): libxul.so and libgkcodecs.so unmarked; IBT also missing on libmozavcodec.so and libmozavutil.so.
Negative controls: the earlier x11 failure with the missing launcher (harness), and the pre-9e3efa9 offline failure `missing onion diagnostic F0`.
The DNS-lock negative control (package without lock) was not rerun, it is unchanged since a739a36.

## Repo swap (workserver)
161 moved to `/srv/hardarch/world/out-old/librewolf/` (with its status as `status.161`), 162 in `world/out/librewolf/`, `world/status/librewolf` = `ok 11100 2 162.0.1_1-1`,
`world/bases.txt` line changed to 162.0.1 (backup `bases.txt.pre-lw162`). `make vmrepo`: 1364 packages, signed 1 new package, MISSING 0, one librewolf version
only, no duplicate names.

## ISOs (`/srv/hardarch/archvm/`, same file names as RC1; the 161 ISOs are in `iso-old-20261223-lw161/`, nothing deleted)
| ISO | Size | sha256 |
|---|---|---|
| `iso/archvm-rc1-20261223-x86_64.iso` (release) | 1,119,551,488 | `e0321b8d372f4e124496725ade3ae7b64781c972c64343bc4b7d2dfe3dfe6824` |
| `iso/archvm-rc1-debug-20261223-x86_64.iso` | 1,121,714,176 | `441391b6d5e0702dad77e492476e21e178df2efc93df25fdb33bc6bf5e75eb0a` |
| `iso-releasetest/archvm-rc1-RELEASETEST-NEVERSHIP-20261223-x86_64.iso` | 1,119,551,488 | `7b787a71dd5ec2b6e198da458facaf7d3bce87385fd7cf0c31ac6f7297ea7787` |

`assert-image.sh`: 28 asserts ok in each of the three builds, 0 failures, incl. `user.pax.flags=m` on the LibreWolf binaries and "archvm SELinux module installed".

## Smoke tests of the new ISOs (workserver, outputs in `/srv/hardarch/tmp-av/lw162/{boot,p7,p7b,p7c,p7d}`)
| Test | Result |
|---|---|
| `archvm-iso-boot.sh` debug BIOS | 20 / 20 |
| `archvm-iso-boot.sh` debug UEFI | 20 / 20 |
| `archvm-iso-boot.sh --flavour release --noserial` (release-test ISO) | 5 / 5 |
| `archvm-p7-apps.sh` (debug ISO, full) | 89 checks, 1 failed: `monero-cli-synced-through-tor` (timing, KI-AV-054); the LibreWolf part all PASS: three modes in `mozilla_t`, hardened_malloc mapped, 14 sockets to 127.0.0.1:9150, no kill-switch drop, 0 AVC |
| `archvm-p7-apps.sh --only monero` rerun | 16 / 16 (synced 3834123/3834123) |
| `archvm-p7-apps.sh --only librewolf` (final test file, wake + F6 step) | 26 / 26; screenshots here; "Tor 0xF6" note visible on the error page |

`check.torproject.org` is the page of all three modes (IsTor true was shown by the 161 run; here the sockets and the page loading through Tor are the checks, as in the test).

## Known-issues changes
KI-AV-049 fixed (9e3efa9), KI-AV-029 fixed (892a512), KI-AV-028 updated (162 lists), KI-AV-048 still worked around (tool unchanged), new KI-AV-054 (monero sync check timing).

Scratch deleted on testserver: `lw162/{exp,exp2,src162}`. Kept: run dirs, the package, `out-final`.
