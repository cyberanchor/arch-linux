# archvm: libevent evdns fix (KI-AV-046, libevent#1983) built, proven and shipped in the RC1 ISOs

2026-12-23. Build and tests on the build server (workserver); all downloads through Tor (this run needed none: sources were in `srcdest`).
Evidence: [20261223T0905Z-archvm-libevent-fix/](20261223T0905Z-archvm-libevent-fix/).

## 1. Hook verification against the real Arch PKGBUILD (libevent 2.1.13-3)

The hook `world/patches/libevent.sh` was run in a container of the world image (snapshot 20261222, no network) on a copy of the real PKGBUILD
and the extracted `libevent-2.1.13-stable` tree. Findings:

| Item | Result |
|---|---|
| Source dir name | `libevent-2.1.13-stable`; the glob `$srcdir/libevent-*-stable` matches exactly one directory |
| Existing `prepare()` | yes (`cd libevent-$pkgver-stable`, 0001-EVENT__SIZEOF_TIME_T.patch). The hook inserts its block directly after `prepare() {`, in a subshell, so the later `cd` is unaffected; idempotent (second run is a no-op) |
| `$startdir` | works in this makepkg (patch found in the real build) |
| **Defect 1** | the `.patch` had the hunk header `@@ request_parse err cleanup @@` without line ranges: `patch` said "Only garbage was found". Fixed by regenerating a real unified diff against 2.1.13 `evdns.c` (applies at line 1303, no offset, no fuzz). Commit `5b08b04` |
| **Defect 2** | the patched build would have had the SAME version as the unpatched world build (2.1.13-3.1, build-one.sh appends `.1`). First attempt `3.1.1` was rejected by makepkg (`pkgrel` must be integer[.integer]), build failed in 3 s. The hook now raises the integer part: result **2.1.13-4.1** (newer than 3.1). Commits `14d0f75`, `fcb736c` |

## 2. Rebuild

Normal world machinery (`tools/world-run.sh libevent`, image `hardarch-world:20261222`, snapshot not changed, Tor SOCKS for downloads, main flags, SHSTK unmarked 0, 55 s).
The log shows `patching file evdns.c` followed by the unrelated 0001 patch. Old packages kept in `/srv/hardarch/world/out-pre-libevent-fix/`; the world status of libevent
is `ok 55 0 2.1.13-3` (base version), backup `status/libevent.pre-lev-fix`.

| Package | sha256 |
|---|---|
| `libevent-2.1.13-4.1-x86_64.pkg.tar.zst` | `5cd31ffc3bfe0888f0893c489e627d757b718101bf85cb6373387eb8de6cea85` |
| `libevent-docs-2.1.13-4.1-x86_64.pkg.tar.zst` | `8b7264360fb992989b17922e69d350f977e67f4c1c4f5ba6c6966464aad7d9ec` |
| (old) `libevent-2.1.13-3.1-x86_64.pkg.tar.zst` | `18aa28903f418475b793c335bb9e7d0dcbede7cdf95bc8bbba581bbe2603658e` |

`libevent_extra-2.1.so.7.0.2` (where evdns lives): old `8e423989...`, new `e20edbf1...`; `libevent_core` is byte-identical.

## 3. PoC before / after (tor-free)

`test/poc/libevent-evdns-run.sh LIBROOT LABEL` (new, with `udp-send.c` for the empty datagram) builds `libevent-evdns-shortpkt.c` against exactly the extracted package
and sends one datagram per fresh server process. Disposable container of the world image, `--network none`, no tor anywhere. Raw output: `poc-before-after.txt`.

| datagram | BEFORE 2.1.13-3.1 | AFTER 2.1.13-4.1 |
|---|---|---|
| 0 bytes | CRASH (SIGSEGV, exit 139) | alive |
| 1 byte | CRASH (SIGSEGV) | alive |
| 5 bytes | CRASH (SIGSEGV) | alive |
| 12 bytes | alive | alive |
| 17 bytes | alive | alive |
| 40 bytes | alive | alive |

## 4. Repo and ISOs

- `make vmrepo` (log `/srv/hardarch/logs/repo-build-archvm-libevent.log`): 1364 packages, libevent and libevent-docs 2.1.13-4.1 signed (key `62A016723CDBE150278B7E1BD3F268C54320B4EB`),
  **MISSING.txt has 0 entries** (only its header comment), no package name with two versions. The assembler picks the newest version per name from `world/out`; the old
  3.1 files are in `world/out-pre-libevent-fix` and the whole previous repo is `/srv/hardarch/repo/archvm-archvm-pre-libevent-fix`. INVENTORY: `libevent 2.1.13-4.1 world`.
  (A first ISO attempt, started a few seconds before the repo db was finished, stopped with "hardarch.db missing"; rerun was clean.)
- Built from the worktree `/opt/arch-linux-wt/archvm` (25e6a6d; the commits since then change no file of the image) with `make vmiso FLAVOUR=release|debug`, `TESTCONSOLE=1`, `REPO=archvm-archvm`.
  `assert-image.sh`: 28/28 in each of the three builds. The squashfs of release and debug contains `libevent_extra` `e20edbf1...` (patched); packages lists show `libevent 2.1.13-4.1`.
- The ISOs of 2026-12-23 (LibreWolf 162) before the rebuild: `/srv/hardarch/archvm/iso-old-20261223-pre-libevent/` (nothing deleted).

| ISO | size | sha256 |
|---|---|---|
| `iso/archvm-rc1-20261223-x86_64.iso` (release) | 1 119 551 488 | `3179265423f0526a53d20ec4c98b31dfae39a2e5c02bdfa39051362a7fe50287` |
| `iso/archvm-rc1-debug-20261223-x86_64.iso` | 1 121 714 176 | `a29d90c8e8c58e0a9884b7b2b083697b210ce39bf4ecd8762345ab7eb2f5f699` |
| `iso-releasetest/archvm-rc1-RELEASETEST-NEVERSHIP-20261223-x86_64.iso` (never shipped) | 1 119 551 488 | `bcb7d040f221157bdccb91d4108adce083b6e7d3612acba2c94e949750511166` |

Release signing: `iso/SHA256SUMS` (release + debug only), detached armored `iso/SHA256SUMS.asc` and public key `iso/archvm-signing-key.asc` of the repo key
(fingerprint `62A0 1672 3CDB E150 278B  7E1B D3F2 68C5 4320 B4EB`, ed25519, "hardarch repo signing key"), signed on the build server only; `gpg --verify` in an empty keyring
(after importing the exported key) says good signature; `sha256sum -c` OK for both ISOs.

## 5. Tests in the image

| Test | ISO | Result |
|---|---|---|
| `test/archvm-p3-p4-p6.sh` | debug (new) | **50 / 50**; leakcheck 3075 frames, ARP 8, DHCP 2, 804 TCP frames to relays, **0 violations**; AVC of the flows 0; tor NRestarts=0 at the end |
| new check `tor-survives-short-dns-datagrams-without-nft-drop-libevent-fix` | debug (new) | PASS: nftables length drop deleted, datagrams of 0/1/5/12/0/3 bytes to the DNSPort, tor active, NRestarts=0; rule put back (the old check with the rule in place also PASSES, drop counter 5) |
| same test, **negative control** | previous debug ISO (libevent 3.1) | the new check **FAILS** (NRestarts=1), 49 / 50: so the test detects the bug and the fix is what keeps tor alive |
| `test/archvm-iso-boot.sh` debug BIOS | debug | 20 / 20 |
| `test/archvm-iso-boot.sh` debug UEFI | debug | 20 / 20 |
| `test/archvm-iso-boot.sh --flavour release --noserial` | release (the shipped ISO) | 5 / 5 |
| same on the release-test ISO | release-test | 5 / 5 |

The tests ran from a copy of the current `tools/` and `test/` of this branch (the shared worktree of the build server has another agent's uncommitted edits).

## Not done / notes

- P7 (apps) was not rerun: the rebuild changes only libevent (plus nothing else in the package set; LibreWolf, tor, Psi+ etc. are as in the previous ISO). tor 0.4.9.18 links libevent dynamically, so it uses the patched library.
- Pre-release of the Arch-side: if Arch ships 2.1.13-4 or a libevent release with d076d2df8, the patch must be dropped or the integer in `libevent.sh` raised again.
