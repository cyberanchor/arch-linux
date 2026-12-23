# archvm update 2026-12-22/23: world snapshot 20261222 and kernel 7.3.10

Plan and survey: reports/20261222T1727Z-archvm-update-survey.md. Result: 103 bases changed, 97 rebuilt (librewolf is handled separately, 5 bases are not in the archvm world), 97 ok, 0 failed,
kernel 7.3.10.hardened1 with LKRG 14b2dcc built and boot-tested. All downloads went through Tor (one deviation, below). Cut-over done 2026-12-23 00:35 UTC.

## What changed
- New snapshot `20261222` (Arch archive 2026/12/22). `/srv/hardarch/world/snap` is now the new one; the old is `snap-20261128-133935`. `SNAPSHOT` = 20261222, image
  `localhost/hardarch-world:20261222`, `bases.txt` replaced by `bases-20261222.txt` (backup `bases.txt.pre-20261222`; librewolf keeps its old line).
- Delta list: `delta-20261222.txt`. Old outputs: `out-pre-20261222/` (hardlinks), old status `status-pre-20261222/`, old SHSTK lists `shstk-pre-20261222/`, old PKGBUILDs `pkg-pre-20261222/`, old logs `logs-pre-20261222/`.
- Toolchain/ABI bases rebuilt: glibc 2.44+r78 -> r95 (patch level of 2.44), llvm 23.1.5 -> 23.1.7, openssl 4.1.0 -> 4.1.1, linux-api-headers 7.3 -> 7.4, sqlite 3.55.0, systemd 262.3, qemu 11.2.0,
  protobuf 37.1, libffi, pcre2, libunistring, libcap-ng 1.0, python-cryptography 51. gcc, binutils, python, icu, gtk, glib unchanged: no full rebuild was needed.
- Security-relevant: tor 0.4.9.18, nss 3.135, curl 8.24.0, krb5 1.22.5, libgcrypt 1.12.5, xorg-server 26.1.0, mesa 26.3.2, polkit, libsoup3, unbound, mbedtls3, qemu 11.2.0 (list in the survey).
- Own-package dev items of other agents (psi-plus, gpa, qt6-multimedia) are not part of this run.

## Builds (97 of 97 ok, none on fallback flags in the final state)
| item | result |
|---|---|
| light bases (83 incl. tor 518 s, pyqt6 2386 s) | ok |
| glibc 1616 s, edk2 2444 s, qt6-base 996 s, openssl 4517 s, llvm 17322 s, nss 53 s, librsvg 306 s, xorg-server 98 s, mesa 222 s, gstreamer 644 s, systemd, sqlite, linux-api-headers | ok |
| protobuf | main flags ok on the second run (1597 s); the first run ended on the fallback flags (2776 s), kept in `tmp/upd/protobuf-fallback` |
| qemu 11.2.0 | ok (910 s) after the pip fix; first attempt failed in 140 s (main and fallback) |
| python-dnspython | ok after the patch (first attempt failed in 6 s) |

SHSTK comparison (`/tmp/cmpstat.sh` on the server, status field and unmarked list per base): for all 97 bases the number and the list of unmarked files equals the previous build
(llvm 5, qemu 4, sqlite 1, python-cryptography 1, the rest 0). No regression. (glibc: the old status said 280, but the old `.unmarked` file was already empty; stale field.)

## Failures and fixes (each its own commit)
| item | cause | fix |
|---|---|---|
| libgcrypt.sh, qemu.sh refused the new PKGBUILD | libgcrypt 1.12.5 lists the Niibe key itself; qemu 11.2.0 dropped 2 `_pick` lines (57 -> 55) | f39f2a1, 5fefe2e |
| python-dnspython rc=4 | pins `uv_build<0.14.0`, snapshot has 0.14.0 | 4e87fbd (`--skip-dependency-check`, pure-Python wheel) |
| protobuf rc=4 | Bazel: releases.bazel.build and bcr.bazel.build answer 403 to Tor exits | 9cc756f: bazelisk from GitHub, Bazel gets the HTTP bridge; rerun until a good exit |
| nss: hg source | Mercurial has no SOCKS | 5f1105c tools/tor-http-bridge.py + world/hgrc-tor |
| qemu 11.2.0 rc=4 | configure's mkvenv runs `pip install qemu.qmp==0.0.6`; pip stops "Missing dependencies for SOCKS support" | 47a497d: bridge as https_proxy for qemu. NOTE: this one package is fetched from PyPI at build time by version pin only (no hash) |
| gpg keyserver lookups direct | dirmngr ignores ALL_PROXY | e00dd00 `use-tor` (see deviation) |
| KI-AV-037 | `rmmod lkrg` crashes the SLAB_VIRTUAL kernel (also 7.3.6) | documented 17af332 |

## Deviation: direct keyserver contact (before e00dd00)
The key-refresh step of build-one.sh/prefetch-one.sh (`fetch_key ... all`) asks hkps://keys.openpgp.org and hkps://keyserver.ubuntu.com for the validpgpkeys fingerprint when source
verification says "unknown public key". dirmngr does not honour ALL_PROXY, so those lookups left the server directly (public key by fingerprint, source IP visible to the keyservers).
Affected: the prefetch containers and the build containers of **libnghttp3** (fingerprint F4F3B91474D1EB29889BD0EF7E8403D5D673C366) and **procps-ng** (5D2FB320B825D93904D205193938F96BDF50FEA5),
both around 17:55-18:35 UTC on 2026-12-22. No other delta base logged a keyserver lookup (checked: `grep 'refreshing validpgpkeys|not in keys/pgp'` in all 97 logs and prefetch logs;
`srcdest/_keys-fetched.txt` has the same two lines for this run). Builds started after e00dd00 (20:2x UTC) mount `world/dirmngr-tor.conf` (`use-tor`); a runtime check of that path was not made
because no later build needed a key refresh. Everything else (curl/git/pacman/hg/bazel/pip downloads) was proxied; the nss, protobuf and qemu helpers use the local bridge which exits via Tor.

## Steps done by hand (to reproduce)
1. Snapshot dbs: curl through Tor from archive.archlinux.org/repos/2026/12/22 -> `/srv/hardarch/world/tmp/upd/2026/12/22/{core,extra}/*.db`; `cmp.py` (same dir) compares them with `bases.txt`.
2. `cp -al snap/pool snap-20261222/pool`, new dbs into `snap-20261222/{core,extra}/os/x86_64`; backups `cp -al` of out/pkg, `cp -a` of status/shstk/logs for the delta.
3. **tdb 1.4.16 signature:** samba.org serves `tdb-1.4.16.tar.asc` with `Content-Encoding: gzip` (file stored gzip-compressed, 408 bytes starting 1f8b), makepkg verification said "SIGNATURE NOT FOUND".
   Fix by hand: `zcat srcdest/tdb-1.4.16.tar.asc > /tmp/tdb.asc`, replace the srcdest file (owner 1000, mode 644), rerun the prefetch (VERIFY OK). Original kept as `tmp/upd/tdb-1.4.16.tar.asc.gz-orig`.
4. Kernel sources: curl -L through Tor into `/srv/hardarch/archvm-kernel-src-7.3.10/` (tarball sha256 42d0e97a...1030a1 equals kernel.org's sha256sums.asc; the first download of the two hardened files without `-L` produced 0-byte files and was redone), `config.x86_64` copied from `/srv/hardarch/pkgbuilds/linux-hardened-custom`; LKRG: `git fetch` of `/srv/hardarch/src/lkrg` through Tor, then `chown -R 1000:1000`.
5. LKRG was rebuilt once by hand with the exact commands of tools/archvm-kernel.sh after 833e332 (package version follows the commit); the repo db was regenerated with repo-add.
6. protobuf: status file removed and the build rerun once main failed on a bad exit; qemu: rerun after 47a497d. Queues were moved between two `world-run` instances once (second heavy lane for ~1 h, then back to one).
7. Cut-over (snap mv, bases.txt, SNAPSHOT) and `tools/repo-build.sh --target archvm --kernel archvm` (log `/srv/hardarch/logs/repo-build-archvm-20261222.log`; old repo kept as `/srv/hardarch/repo/archvm-archvm-pre-20261222`).

## Kernel 7.3.10.hardened1
- Same series (7.3). 7.4 is stable at kernel.org; linux-hardened has no 7.4 release: staying on 7.3.10 as decided.
- Config: `kconfig/apply.sh archvm` with the 46 hybrid patches on 7.3.10: identical option set, no new or changed symbol (diff of final-archvm.config: header line only, 23aac21).
- Packages in `/srv/hardarch/pkgs/archvm`: linux-hardened-custom(-headers)-7.3.10.hardened1-1, lkrg-linux-hardened-custom-1.0.1.r14b2dcc-1 (LKRG upstream 16 commits ahead of 0ec24e8; the /sbin/reboot allow-list edit of the PKGBUILD still applies). Old 7.3.6 packages: `/srv/hardarch/pkgs/archvm-old`.
- Boot test (test/archvm-kernel-boot.sh, stock QEMU, same checks as reports/20261221T1905Z-archvm-kernel-boot.md): all PASS (no modules, virtio net/dhcp/gpu/rng/input/serial, squashfs zstd mount + xattr config, overlay, no USB, LSM list, OpenPaX enforcing, clean dmesg).
- LKRG load test (insmod in the same QEMU setup): loads and initializes, no issue without `rmmod` (6/6 boots). KI-AV-037: `rmmod lkrg` leads to a BUG in slub_tlbflush_worker (SLAB_VIRTUAL): 7 of 8 boots on 7.3.6 + LKRG 0ec24e8, 3 of 7 on 7.3.10 + 14b2dcc. Not a regression; the image never unloads LKRG.

## Repo check (archvm-archvm, assembled after the cut-over)
- `MISSING.txt`: empty. 1364 packages staged, closure of packages/archvm-*.txt = 502 names (system 499, live 116); 467 world + 35 own.
- No file of the 250 old package files of the delta bases (`out-pre-20261222`) is in the repo; no name appears in two versions.
- Dependency check with a pacman.conf that knows only this repo (`/tmp/repocheck.sh` on the server, offline container): `pacman -Sp` of all 86 names of the archvm lists resolves 499 packages, rc 0, no unresolved soname or provides
  (krb5 1.22.5-1.1 -> libverto 0.3.2-6.1, which provides libverto.so=1-64 and libverto-module-base; glibc 2.44+r95, openssl 4.1.1, nss 3.135, tor 0.4.9.18, linux-hardened-custom 7.3.10 are in it).
- The "krb5 requires libverto.so=1-64" report could not be reproduced on the assembled repo: libverto was not changed (0.3.2-6, out/libverto from 2026-11-28 provides that soname). Probable cause: the image was built while the repo was assembled/signed
  (repo db rewritten 23:14 and 00:3x UTC) or against a mixed intermediate state; rerun `make vmimage` now.
- Resolving every one of the 1364 repo packages alone: 166 fail on dependencies outside the repo (texlive-*, ruby, python-markupsafe, m4, nodejs, sdl2, rtkit, ...): these are world rebuilds of packages that no archvm list needs; not part of any closure.
- librewolf in the repo is still the 161 build (separate task).

## Open
- librewolf 162 (recipe 162.0.1_1-3 in /srv/hardarch/tmp-av/lw162/recipe-3; firefox-pgo-data in the new pool is 162.0.2-1, not 162.0.1).
- KI-AV-037 (rmmod lkrg) and the 2 direct keyserver lookups (above) are the only open findings of this run.
