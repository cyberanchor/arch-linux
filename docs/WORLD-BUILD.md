# World rebuild

Rebuild the pkgbases of the system image from Arch's own PKGBUILDs with the hardened flags: all x86_64 ones and, since
2026-11-29, the arch=any ones (`$W/bases.txt` had 537 on 2026-12-14, 66 of them `any`).
All state lives in `/srv/hardarch/world` (override with `W=`); scripts run from the `world` worktree.

## Design
- **Frozen snapshot** `snap/{core,extra}/os/x86_64` (dbs from one `pacman -Sy`, date in `SNAPSHOT`). Package files needed by
  builds (depends+makedepends of all PKGBUILDs, transitive, plus base-devel) are pre-downloaded by one pacman process
  (`tools/world-snap-download.sh`, `tools/world-deps.sh`) and act as a local mirror. Builds depend only on Arch binaries
  of this one snapshot, so build order is irrelevant.
- **Image** `localhost/hardarch-world:<snapshot>` (`world/Containerfile`): base-devel, git, sudo, user `builder` (uid 1000);
  `world/pacman.conf` has `file:///snap/...` first (snap mounted ro), the two https mirrors as fallback.
- **Flags** `world/makepkg-hardarch.conf` -> `/etc/makepkg.conf.d/zz-hardarch.conf` (-march=x86-64-v3, FORTIFY=3, CET,
  frame pointers, auto-var-init=zero, zero-call-used-regs, strict-flex-arrays=3, LTO). `world/makepkg-fallback.conf`
  is identical without the last three flags (still v3); it is mounted over the drop-in for the retry.
- **PKGBUILDs** `tools/world-fetch.sh`: `git clone --depth 1 --branch <version tag>` from gitlab.archlinux.org into `pkg/<pkgbase>`
  (epoch `:` -> `-`, pkgctl name mapping). gitlab rate-limits (HTTP 429): 3-4 parallel jobs, backoff; rerun to fill gaps
  (`fetch/failures.txt`).
- **One build** `world/build-one.sh` in a fresh `podman run --rm` container: copy PKGBUILD dir, import `keys/pgp`, recv missing
  validpgpkeys, run `/opt/arch-linux/world/patches/<pkgbase>.sh` if present, `pkgrel` += `.1`,
  `makepkg -s --noconfirm --nocheck`, then the SHSTK check (every ELF must have `x86 feature: IBT, SHSTK`; globs in
  `patches/<pkgbase>.shstk-allow` are tolerated) -> `shstk/<pkgbase>.unmarked`. Packages go to `out/<pkgbase>/`, sources to shared `srcdest/`.
- **Scheduler** `tools/world-run.sh`: heavy lane (1 worker, 11g RAM + 16g swap; `*_SWAP` is the swap size, world-run.sh passes RAM + swap to `podman --memory-swap`) for big pkgbases, biggest first;
  2 light lanes (3g / 6g). A light build killed by OOM is requeued to heavy. A failed main build is retried once in a new
  container with the fallback flags. Deferred to the end of the heavy queue and only built if a patch exists:
  zstd gnutls b3sum glycin librsvg nss xorg-server mesa gstreamer lapack (else status `waiting-patch`).
  No renice anywhere.

## Run / resume
    tmux new -d -s world 'WT=/opt/arch-linux-wt/world /opt/arch-linux-wt/world/tools/world-run.sh'
    tmux attach -t world          # or: tail -f /srv/hardarch/world/run.log
Re-running skips pkgbases with status ok/fallback for the same version; fail/waiting-patch/interrupted ones are retried.
`world-run.sh <pkgbase>...` builds just those. Stop: Ctrl-C in tmux (kills the `world-*` containers).

## Reading status
    /opt/arch-linux-wt/world/tools/world-status.sh
- `status/<pkgbase>`: `ok|fallback|fail|building|waiting-patch|requeued-heavy|nofetch <seconds> <unmarked-count> <version> [...]`
- `logs/<pkgbase>.log` (main + fallback attempt), `reasons/<pkgbase>.txt` (tail of the failed main attempt), `shstk/<pkgbase>.unmarked`.

## Known failures / fixes (2026-11-28)
Per-package patches live in `world/patches/<pkgbase>.sh` (run in the build dir before the pkgrel bump; mounted as `/world/patches`,
also `/opt/arch-linux/world/patches` is searched). `world/patches/_lib-flex2.sh` has helpers (`flex2`, `addcflags`).
A second small run next to the main one: `Q=$W/q-extra LIGHT_LANES=1 NO_HEAVY=1 tools/world-run.sh <pkgbase>...` (own queue dir; status files are
shared; ok/fallback pkgbases of the same version are skipped - delete `status/<pkgbase>` to force one).

| pkgbase | class | cause | fix |
|---|---|---|---|
| e2fsprogs dosfstools dbus-glib | infrastructure (keys) | `keys/pgp/*.asc` of the Arch repo lacks the current signing *subkey* (`unknown public key <subkey>`) | build-one.sh: import keys/pgp, verify sources, on `unknown public key` refresh the validpgpkeys by exact fingerprint from keys.openpgp.org / keyserver.ubuntu.com (primary fingerprint checked). Fetched ones: `srcdest/_keys-fetched.txt`. All three needed the refresh. dosfstools: the signing key has expired (gpg warning only) |
| dtc | toolchain (swig 4.5.1 in the snapshot) | `pylibfdt/libfdt.i` uses the Python 2 names `PyInt_AsLong`/`PyString_FromString`, swig no longer defines them for Python 3 | `dtc.sh`: prepare() renames them to `PyLong_AsLong`/`PyUnicode_FromString` |
| elfutils | flag (`-fstrict-flex-arrays=3`) | trailing `data[0]` arrays + `-Werror=array-bounds` | `elfutils.sh`: level 2 for this package, rest of the hardening on |
| criu | flag (`-fstrict-flex-arrays=3`, `-ftrivial-auto-var-init=zero`) | `iovs[0]` -> array-bounds; then criu/tls.c "maybe-uninitialized" false positive under its own -Werror | `criu.sh`: level 2 + `-Wno-error=maybe-uninitialized`. Still 2 SHSTK-unmarked: usr/lib/criu/{amdgpu,cuda}_plugin.so |
| gdbm | upstream/network | git.gnu.org.ua (upstream host) returns HTTP 500 persistently | `gdbm.sh`: same signed tag from the Savannah mirror (git.savannah.gnu.org), signature still checked |
| gobject-introspection | snapshot skew | PKGBUILD pins `glib2=2.86.3` (+ glib source tag with b2sum) but the snapshot has glib2 2.90.2 | `gobject-introspection.sh`: pin to the snapshot's glib2, glib tag b2sum -> SKIP (tag PGP signature still verified) |
| llvm | resources (OOM) | the PKGBUILD calls plain `ninja -C build` (nproc+2 = 14 jobs, ignores NINJAFLAGS) -> memcg OOM in 11g/16g at ~40 % (clangSema) | `llvm.sh`: `ninja -j8` in all build() calls, `-DLLVM_PARALLEL_LINK_JOBS=2`. Sphinx stays ON (package() installs the docs-*-man components). Not rerun yet; edit `JOBS` in the patch for a bigger HEAVY_MEM |
| libasyncns | upstream (TLS) | git.0pointer.net serves a certificate for another hostname | `libasyncns.sh`: same pinned commit 68cd5af from the GitHub mirror Seafoam-Labs/libasyncns (third-party; the commit id is the integrity check), TLS verification stays on; pkgver() from `_commit` (mirror tags differ). Result identical version 0.8+r3+g68cd5af |
| libcanberra | git.0pointer.net TLS certificate mismatch | same pinned commit from the GitHub mirror Seafoam-Labs/libcanberra (world/patches/libcanberra.sh) |
| libdrm | cairo is only a checkdepend, the build runs with !check but modetest needs it | cairo added to makedepends (world/patches/libdrm.sh) |
| libedit | thrysoee.dk answers HTTP 454 | Debian orig tarball, byte-identical (same sha256/b2sum), pre-seeded into SRCDEST; no PKGBUILD change |
| libgcrypt | tarball signed by Niibe Yutaka (GnuPG release key AC8E115B…), which Arch ships in keys/pgp but has commented out of validpgpkeys | key enabled in validpgpkeys (world/patches/libgcrypt.sh) |
| less | www.greenwoodsoftware.com unreachable (connect timeout) | tarball from the NetBSD distfiles mirror pre-seeded into SRCDEST (same b2sum); the .sig exists only upstream and is dropped (world/patches/less.sh) |
| volume_key | upstream (releases.pagure.org answers HTTP 404) | Debian pool `volume-key_0.3.12.orig.tar.xz`, byte-identical (sha512 + b2sum pinned by Arch both checked), pre-seeded into SRCDEST as `volume_key-0.3.12.tar.xz`; no PKGBUILD change |
| libnewt (superseded, see below) | upstream (pagure.io `/archive/` endpoint answers 404 for every tag, also r0-52-24) | was not fixed; The pinned file is a pagure-generated git archive; neither `git archive` of tag r0-52-25 (pagure.io git works) nor the release tarballs (NetBSD/Alpine `newt-0.52.25.tar.gz`, different content: generated configure) match the b2sum. Retry first: the 404 may be a pagure outage |
| libtraceevent gtk3 | transient | git.kernel.org snapshot returned an EMPTY file (0 bytes stay in SRCDEST and later fail the checksum: delete `srcdest/libtraceevent-1.9.1.tar.gz` if it reappears); gtk3 git clone aborted ("initial ref transaction called with existing refs", concurrent clone of the shared `srcdest/gtk` by gtk3 and gtk4). Both fine on retry |

Prefetch: `tools/world-prefetch.sh <pkgbase>...` (3 containers at a time, `world/prefetch-one.sh` = key import + patch + `makepkg --verifysource`, no build)
downloads and verifies all sources into the shared SRCDEST before the build lanes reach them. Logs/results: `$W/tmp/prefetch/`. 2026-11-28: 257 queued
pkgbases checked, all verified except libnewt (above) and nss (hg source: the image has no mercurial, it is installed by `makepkg -s` in the real build; hg.mozilla.org reachable).
| libnotify (and libdrm) | configure needs a checkdepend (gtk4 / cairo), the build runs with !check | build-one.sh appends checkdepends to makedepends for every package (Arch builds with check) |
| libtpms | pod2man not found: non-login shell, perl bin dirs missing from PATH | build-one.sh adds /usr/bin/{site,vendor,core}_perl to PATH for every package |
| libxcrypt | glibc 2.44 C23 const-preserving strchr -> -Werror=discarded-qualifiers in crypt-{sm3,gost}-yescrypt.c (any flags); the pointer targets a writable buffer | -Wno-error=discarded-qualifiers for this package only (world/patches/libxcrypt.sh) |
| highway | OOM at 3g and 8g (make -j12, template-heavy SIMD test TUs) | `cmake --build build -j4` (world/patches/highway.sh) |
| libnewt | upstream (pagure.io `/archive/` 404) | built from the official git pinned to the commit of tag r0-52-25: `git+https://pagure.io/newt.git#commit=9b9e7e8936f51f83a7259c5f0a9b4ff909cbd39a`, checksum SKIP (the commit id is the check); the same id is served by the independent GitHub mirror mlichvar/newt (tags r0-52-25 and 0.52.25). Dir name `newt`, makedepends git, pkgver stays 0.52.25 (world/patches/libnewt.sh). Supersedes the "NOT fixed" row above |
| libgpg-error | flag (`-ftrivial-auto-var-init`/`-fstrict-flex-arrays=3` family, struct hack) | doc/yat2m.c (man page tool) uses `char name[1]` + `xcalloc(sizeof *m + strlen(name))` + `strcpy`: with `-fstrict-flex-arrays=3` + FORTIFY=3 the trailing `[1]` is a real 1-byte array -> `*** buffer overflow detected ***` (yat2m-stamp, rc 134). Source fix: `name[]` + 1 byte for the NUL at the 4 allocation sites (world/patches/libgpg-error.sh); all flags stay on |
| mdadm | flag (`-fstrict-flex-arrays=3`) | trailing `[0]` arrays in super-ddf.c + the Makefile's own `-Werror -Warray-bounds`; `mdadm.sh`: level 2 (flex2) |
| spice | resources (OOM) | PKGBUILD runs plain `ninja -C build` (nproc+2 jobs), parallel lto1 ltrans of the test binaries exceed the 3g light-lane cgroup ("Killed signal terminated program lto1" + half-written asm); `spice.sh`: `ninja -j3`, flags unchanged |
| gcc | flag (`-ftrivial-auto-var-init=zero`) | libgcc/unwind-dw2.c: `sorry, unimplemented: Stack realignment not supported with '__builtin_eh_return'` (zero-init of the aligned _Unwind_Context locals needs a realigned stack). Reproduced alone with the system gcc 16.2.1 on the exact commit: only this flag triggers it. `gcc.sh`: `CFLAGS-unwind-dw2.c += -ftrivial-auto-var-init=uninitialized` appended to libgcc/Makefile.in in prepare() (per-file hook already in `gcc_compile_bare`); the rest of gcc/libgcc/libstdc++ keeps the flag. NOT yet rebuilt (2.5 h) |
| acl | flag (`-fstrict-flex-arrays=3` + FORTIFY=3), runtime abort | zero-length flexible arrays `s_str[0]` (libacl/libobj.h), `x_entries[0]` (libacl.h), `a_entries[0]` (acl_ea.h), `name[0]` (tools/getfacl.c) are real 0-byte arrays at level 3: `__acl_to_any_text` / `getfacl` abort in `__strcpy_chk` ("buffer overflow detected"; getfacl, `systemd-tmpfiles --create` with `A`/`a` lines). Compile showed it as `-Wstringop-overflow ... region of size 0` | `acl.sh`: prepare() turns the four `[0]` into `[]` (same layout), fails loudly if an anchor is missing. Level 3 and FORTIFY stay on; the 4 warnings are gone |
| gnupg | flag (`-fstrict-flex-arrays=3`/`2` + FORTIFY=3), runtime abort | ~35 struct-hack `T x[1]` members (common/iobuf.c `fname[1]`, g10/packet.h `data[1]`, dirmngr/http.h `buffer[1]`, tools/gpgtar.h `name[1]`, g13, agent, ...) allocated as `sizeof *p + strlen(s)` and filled by strcpy/memcpy: `gpg --check-trustdb`/`--list-keys`, `pacman-key --init` abort in `__strcpy_chk`. Level 2 still treats `[1]` as a real array | `gnupg.sh`: `flex1` (new helper in `_lib-flex2.sh`): `-fstrict-flex-arrays=1` for this package only (trailing `[1]`/`[0]`/`[]` flexible, as before level 3). Converting every member to `[]` would need +1 in every allocation. FORTIFY=3 stays on |
| libksba | same as gnupg | struct hack in cert.h `key[1]`, certreq.h `der[1]`/`data[1]`, crl.h, cms.h `parm[1]`, ocsp.h, asn1-func.h with mixed `+ n - 1` / `+ strlen` allocations: `make check` t-reader, t-crl-parser, t-cms-parser, cert-basic abort (gpgsm, dirmngr) | `libksba.sh`: `flex1`; check() 7/7 |
| libgpg-error | same | besides the yat2m fix: src/argparse.c `name[1]` x2, logging.c, init.h, public `gpgrt_strlist_t d[1]`: t-strlist and t-argparse abort | `libgpg-error.sh`: yat2m source fix kept, plus `flex1`; check() 15/15 |
| libsasl | same | public `sasl_secret_t.data[1]` + 17 `malloc(sizeof(sasl_secret_t) + len)` sites in the plugins (CRAM-MD5/DIGEST-MD5/SCRAM server side abort in `__strncpy_chk`; `[]` would shrink sizeof by 8 and break external users of the header) | `libsasl.sh`: `flex1`; the 4 stringop warnings are gone. No test suite, so verified by the build only |
| attr | flag (level 3), runtime abort | `include/attributes.h` `attrlist_ent_t.a_name[1]` (legacy attr_list API): `attr -l FILE` aborted in `__strncpy_chk` | `attr.sh`: `a_name[]` (entries are addressed by byte offset in the caller's buffer, never allocated by sizeof); `attr -l` verified |
| cpio | flag (level 3), runtime abort | src/copyin.c `struct delayed_link` `char target[1]` + `xmalloc (sizeof (*p) + strlen (oldpath) + newlen + 1)` + strcpy: restoring symlinks aborts (testsuite 14 CVE-2015-1197, 17 linktime01) | `cpio.sh`: `target[]` and allocation `+ 2` (the old sizeof included the 1 byte); 17/17 tests |
| libteam | flag (level 3), latent | libteamdctl/teamdctl_private.h `char id[0]` (strcpy in reply_cache_update), teamd/teamd_per_port.c `long priv[0]` | `libteam.sh`: both `[]`; the 4 stringop warnings are gone (no test suite) |
| libarchive | flag (level 3), runtime abort | archive_read_open_filename.c `struct read_file_data` ends in `union { char m[1]; wchar_t w[1]; } filename` (+ `sizeof + len`): `archive_read_open_filenames_w` aborts in `__strcpy_chk` (libarchive_test test_archive_match_path). A flexible array member is not allowed in a union (gcc: error), level 1 would silence it | `libarchive.sh`: the union becomes one trailing `wchar_t filename[]` (char access via cast), allocations get the NUL explicitly (`+ 1` / `(wcslen + 1) * MB_LEN_MAX`) |
| arch=any pkgbases (65, 2026-11-29) | side run `any` | All 65 pkgbases whose closure packages were `any-snapshot` in INVENTORY (python modules, fonts, icon/cursor themes, linux-firmware 21 packages, edk2 4, filesystem, base, licenses, ca-certificates, mkinitcpio, xorgproto, ...) added to `bases.txt` with arch `any` (backup `bases.txt.pre-any`), fetched with `JOBS=3`, makedepends via `world-snap-download.sh` (190 names, pool 3.3G), prefetch 65/65 rc=0 with no integrity workarounds, built with `Q=$W/q-any LIGHT_LANES=1 NO_HEAVY=1 LIGHT_MEM=4g LIGHT_SWAP=8g HEAVY_MEM=4g HEAVY_SWAP=8g` (edk2 is in the HEAVY list of world-run.sh; without HEAVY_MEM the end-of-run heavy worker would take 11g). 65/65 `ok` on main flags, no fallback, no patches. Wall time ~1.5 h (linux-firmware 15 min, edk2 40 min, the rest seconds to 2 min). Output versions are `<snapshot version>.1` like the rest of the world. INVENTORY after the run: any-snapshot 0 |
| checksec (arch=any, but ships an ELF) | Arch packaging bug | `arch=(any)` in the PKGBUILD although it builds a Go PIE binary `usr/bin/checksec` (the snapshot package contains the same x86-64 ELF). Built unchanged; it is the one SHSTK-unmarked file of the any set (Go runtime objects carry no CET note; `-z shstk` is not forced because Go switches goroutine stacks, same situation as podman). Sanity scan of all 89 any packages: no other host ELF |
| seabios | firmware blob | `usr/share/qemu/bios-coreboot.bin` is a 32-bit ELF payload (firmware for the guest, not a host binary), out of scope for the SHSTK check (ELF32) |

**Side runs with check() (tests)**: `touch $W/srcdest/_check-<pkgbase>` (chmod 666), `rm $W/status/<pkgbase>`, run as in the side-run recipe above. build-one.sh then runs `makepkg --check` for that package (default without the marker stays `--nocheck`; the container user cannot delete the marker, remove it afterwards). A failing check() is logged as `== CHECK FAILED` with the tail of test-suite.log / testlog.txt, then the package is repackaged from the built tree (`makepkg -R`), so out/ still holds a main-flags build and no fallback retry happens. Optional `$W/srcdest/_diag-<pkgbase>.sh` runs in the build dir after a failed check (e.g. gdb on the failing test binary). Warning signs for the struct-hack class in a log: `-Wstringop-overflow ... region of size 0/1`, `destination object 'x' of size 0/1`, `__builtin___strcpy_chk`. Sandbox noise (not bugs): "Current root is not booted", no kernel build tree (kmod bb-rootfs), `personality: Function not implemented` (gawk pma), C locale (gawk unicode tests), no D-Bus session/X11 (glib gdbus-peer, x11-autolaunch).

Key refresh asks *all* keyservers: keys.openpgp.org lacked Philip Withnall's newest signing subkey, keyserver.ubuntu.com had it.

## Second heavy lane
`tmux new -d -s lane2 "tools/world-lane2.sh llvm"` builds llvm first with 16g/22g, then pulls packages from the main run's heavy/defer queues (same flock as world-run.sh) until they are empty. Logs go to run.log with the tag `[lane2]`.

## Own packages
Our own packages (`*-selinux` set, SELinux userspace, `passwdqc`, `hardened-malloc`, `aide`, `dnscrypt-proxy`, `libvirt-selinux`, `tetragon-bin`)
were first built with stock Arch flags. `tools/own-build.sh` rebuilds them from source in the world image with the **same** drop-in
(`world/makepkg-hardarch.conf`: v3, FORTIFY=3, CET, frame pointers, auto-var-init, zero-call-used-regs, strict-flex-arrays=3, LTO), the same
build script (`world/build-one.sh`: key import, `world/patches/<name>.sh`, pkgrel `+.1`, SHSTK check), one fresh container at a time.
Not rebuilt: kernel + LKRG (own pipeline), arch=any packages (no ELF; only `pambase-selinux` is built, because `pam-selinux` depends on it),
SELinux packages that no image installs (mcstrans, restorecond, selinux-gui, ...). List and order: `tools/own-packages.txt`.

    tmux new -d -s own 'tools/own-build.sh'                     # everything, in order (about 1.5 h with 12 shared cores)
    tools/own-build.sh pam-selinux sudo-selinux                 # selected names
    tools/own-build.sh --check coreutils-selinux                # run check() too (marker file in srcdest, as in world side runs)
    tools/own-build.sh --side --check systemd-selinux           # long check run: output to out-side/, repo and status untouched

State in `/srv/hardarch/own` (override `O=`): `out/<name>/*.pkg.tar.zst` (**read by `tools/repo-assemble.py`**, tag `own-hardened`), `logs/<name>.log`,
`status/<name>` (`ok <secs> <shstk-unmarked> <version>`), `shstk/<name>.unmarked|.noibt`, `srcdest/`, `repo/` (repo-add db), `pacman.conf`.
- **Sources**: `pkgbuilds/<n>` = `/opt/arch-linux/pkgbuilds/<n>` (git); `selinux/<n>` = `/srv/hardarch/src/selinux/<n>` (the archlinuxhardened/selinux tree,
  *not* in git). Downloaded sources (tarballs, `.sig`, bare git mirrors) found next to the PKGBUILD are hard-linked into `srcdest/`, the rest is staged in `stage/<name>`.
- **Build dependencies**: container `pacman.conf` = `[hardarch-own]` (a repo-add db of our previous outputs, mounted at `/own`, rebuilt after every successful build) **before**
  the frozen snapshot. Our packages therefore have to be built in dependency order (libsepol, libselinux, ..., pambase-selinux, pam-selinux, ..., systemd-selinux before dbus-selinux).
  libselinux is not in the snapshot at all. Conflicts (pam-selinux replaces pam, ...) are answered with yes: `PACMAN_OPTS+=(--ask=4)` in a second drop-in
  (same trick as `build_hardarch.sh`). Missing snapshot packages: `tools/world-snap-download.sh <names>` (additive).
- **Version**: pkgrel gets `.1` like in world (`3.11-1` -> `3.11-1.1`), so `repo-assemble.py` (highest version per name wins) takes the new build over the old
  `/srv/hardarch/{pkgbuilds,src/selinux}/*/*.pkg.tar.zst` files without deleting them. Own beats world for the same name. Check: `tools/repo-build.sh --inventory-only`,
  column detail `own-hardened/<name>`.
- **Containers**: `own-<name>`, 6g RAM (8g coreutils/util-linux, 10g systemd/libvirt), +4g swap, `nice -n 10`.

### check() results (2026-11-29, sandbox = podman container without boot/seccomp-free kernel features)
| package | check() | result |
|---|---|---|
| coreutils-selinux | yes | 583 pass, 174 skip, 0 fail (unit test run) |
| findutils-selinux | yes | 2/2 and 334 pass, 90 skip, 0 fail |
| pam-selinux | yes (meson) | 81 ok, 0 fail |
| sudo-selinux | yes (`make check`) | passes |
| shadow-selinux | added by `world/patches/shadow-selinux.sh` (`make check`, cmocka) | 9/9 |
| dbus-selinux | yes (meson) | 26 ok, 2 skip, 0 fail |
| util-linux-selinux | yes | 367 of 368; only `setarch/setarch-options` fails: `personality: Function not implemented` (container seccomp), the "KNOWN FAILED" ones are upstream-known |
| systemd-selinux | `--side --check`, 16 min test run | 1934 ok, 36 skip, 2 not ok: `test-sd-device` (expects ETOOMANYREFS for a sysfs device, gets ENODEV: container sysfs) and `test-process-util` (30 s timeout). Sandbox, not hardening related |
| hardened-malloc | added by `world/patches/hardened-malloc.sh` (`make test`) | 38 tests OK |
| secilc, logrotate-selinux, dbus-broker-selinux, openssh-selinux | yes | all pass (dbus-broker 50 ok / 0 fail; openssh file-, interop- and unit tests pass; logrotate test-*.sh pass; secilc policy + optimizer diff) |
| libsepol, libselinux, libsemanage | no check() in the PKGBUILD; the upstream suites need the whole SELinux monorepo (checkpolicy/secilc sources next to libsepol, selinuxfs) | not run |
| iproute2-selinux, psmisc-selinux, passwdqc, aide, dnscrypt-proxy, libvirt-selinux | no check() / tests need root, netns or a running hypervisor | not run |
No FORTIFY / flex-array abort (`buffer overflow detected`) showed up in any of these runs; no source fixes were needed.

### Patches / findings
- `hardened-malloc.sh`: the upstream Makefile appends `-march=native` after our CFLAGS, so the *build host's* CPU decided the instruction set (the stock-flag
  build had the same problem). Removed; check() added.
- `dnscrypt-proxy.shstk-allow`, `tetragon-bin.shstk-allow`: Go binaries carry no CET property (the toolchain does not emit it), exempt like in the world run.
  tetragon-bin is only a repackaged upstream tarball (static Go binaries + eBPF objects), flags cannot apply.
- `libvirt-selinux` (meson `arch-meson`), `systemd-selinux`, `pam-selinux`, `util-linux-selinux`, ... take the flags from the environment unchanged; SHSTK check: 0 unmarked.

### SHSTK
Every ELF64 of all 29 rebuilt packages (1087 files, scanned again after the build) carries SHSTK and IBT; exceptions are only the three Go binaries
`usr/bin/dnscrypt-proxy`, `usr/bin/tetragon`, `usr/bin/tetra` (listed in `world/patches/*.shstk-allow`). Per build: `/srv/hardarch/own/shstk/<name>.unmarked`.

### RC2 additions (2026-11-30): 43 pkgbases for sound and maintenance tools
Side runs `Q=$W/q-rc2*` (one container at a time, `LIGHT_MEM=4g`): pipewire (+wireplumber, pavucontrol, xfce4-pulseaudio-plugin and the
PipeWire dependency closure: bluez, fftw, lv2/lilv/serd/sord/sratom/zix, libfdk-aac, libldac, liblc3, libfreeaptx, libmysofa, libnice,
spandsp, sbc, webrtc-audio-processing-1, vmaf, vulkan-icd-loader, xdg-desktop-portal(-gtk), gupnp/gssdp/gupnp-igd, the *mm C++ bindings,
libkeybinder3, libebur128, libva), patch, inetutils, unzip, htop, tcpdump, ldns, dnssec-anchors. All `ok`, SHSTK unmarked 0.
| pkgbase | cause | fix |
|---|---|---|
| libsigc++-3.0 | podman container names allow no `+` (rc=125) | tools/world-run.sh, world-prefetch.sh: `+` -> `p` in the name |
| libebur128 | CMake 4: `cmake_minimum_required` < 3.5 removed | `-DCMAKE_POLICY_VERSION_MINIMUM=3.5` (world/patches/libebur128.sh) |
| serd zix lilv | sphinxygen assertion (Python 3.14 / doxygen) in the API docs | built without docs and without the -docs package (world/patches/_lib-nodocs.sh) |
| unzip | Fedora rewrote `unzip-zipbomb-switch.patch` on rawhide, pinned sha512 no longer matches | same file at Fedora commit a6d716a (immutable URL), sha512 check stays on; remove a stale `srcdest/unzip-zipbomb-switch.patch` after patching |
Own packages `selinux-hardarch-local` and `hardarch-config` are arch=any and are built from `pkgbuilds/` by `makepkg` in the hardarch-selinux
container (PKGBUILD paths /build/overlay, /build/selinux/modules point to the work area: stage a copy and rewrite them for a side tree).

## archvm P7 additions (2026-12-22)
- `qt6-multimedia` (world, patch `world/patches/qt6-multimedia.sh`): only the core library is built (`-DFEATURE_ffmpeg=OFF -DFEATURE_gstreamer=OFF`), so the package no longer depends on `qt6-multimedia-backend` and neither FFmpeg nor GStreamer reach the image (KI-AV-018). Psi+ needs the library to build. `qt6-svg` is built unpatched. Both were run from a small queue of their own: `BASES=$W/bases-p7.txt Q=$W/q-p7 LIGHT_LANES=1 NO_HEAVY=1 LIGHT_MEM=8g LIGHT_SWAP=8g TORPROXY=127.0.0.1:9050 tools/world-run.sh qt6-multimedia` after `world-fetch.sh` with the same `BASES`.
- Own packages not in Arch (`tools/own-packages.txt`, `pkgbuilds/`): `psi-plus` (tag tarball of psi-plus-snapshots, sha256 and commit id pinned; downloaded through Tor into `$O/srcdest` before the build) and `gpa` (gnupg.org tarball, signature by Werner Koch's dist key, key in `pkgbuilds/gpa/keys/pgp`; `world/patches/gpa.sh` builds with `-fstrict-flex-arrays=1`). `tools/own-build.sh` takes `pkgbuilds/<name>` from the worktree it runs in when the PKGBUILD exists there, so branch-only packages build without being copied to `/opt/arch-linux`.

## Snapshot update 2026-12-22 (archvm RC1 prep)
Snapshot `20261222` (Arch archive 2026/12/22), delta of 97 pkgbases, report `reports/*-archvm-update.md`. Procedure, all through Tor:
1. dbs from `https://archive.archlinux.org/repos/<y>/<m>/<d>/{core,extra}/os/x86_64/*.db`; compare every pkgbase of `bases.txt` with them; new `bases-<snapshot>.txt`.
2. New dir `$W/snap-<snapshot>` (`cp -al` of the old pool, new dbs), `TORPROXY=127.0.0.1:9050 SNAP=... tools/world-snap-download.sh <names>` for the
   makedepends of the delta (`PKGS=... tools/world-deps.sh`), image `podman build --network none -v $W/snap-<snapshot>:/snap:ro ... -t localhost/hardarch-world:<snapshot>`.
3. `BASES=... TORPROXY=... tools/world-fetch.sh <delta>`, patch scripts checked in a container (`bash patches/<base>.sh` in a copy of the PKGBUILD), `tools/world-prefetch.sh`.
4. Old outputs/status/shstk/pkg kept with `cp -al` into `out-pre-<snapshot>`, `status-pre-...`, `shstk-pre-...`, `pkg-pre-...`; build with
   `IMG=... SNAP=... BASES=... TORPROXY=... WT=<archvm worktree> Q=... tools/world-run.sh <delta bases>` (light lane 4g while another big job runs, heavy 11g, one heavy at a time).
5. Cut-over: `mv snap snap-<old>; mv snap-<new> snap; cp bases-<new>.txt bases.txt; echo <new> > SNAPSHOT` (backup `bases.txt.pre-<new>`), then `tools/repo-build.sh --target archvm --kernel archvm`.
Tor specifics: `TORPROXY` puts the build containers on the host network with `ALL_PROXY=socks5h://...` (own circuit per build); Mercurial (nss), Bazel (protobuf) and pip
(qemu 11.2.0, mkvenv) cannot use SOCKS, they get `tools/tor-http-bridge.py` (`python3 tools/tor-http-bridge.py 8118 127.0.0.1:9050`, tmux) via `https_proxy`;
`releases.bazel.build` and `bcr.bazel.build` answer 403 to Tor exits (bazelisk uses GitHub; a 403 on bcr is a bad exit: retry); gpg keyserver lookups use `world/dirmngr-tor.conf` (`use-tor`).

## Second builder
A second Ubuntu 24.04 server ("testserver", 8 threads, 31 GB RAM, 4 GB swap) can build and test one package when the first is busy. Layout as on the first: `/srv/hardarch/{world,own,tmp-av}`,
repo clone in `/opt/arch-linux-wt/archvm`. All downloads go through its own Tor (`socks5h://127.0.0.1:9050`, the only installed service besides podman); data between the servers
moves through the admin machine over the Tor ssh connections, streamed (`podman save | zstd | podman load`, `tar | tar`), about 0.5-0.8 MB/s, so copy only what the build needs:
the closure from `pacman -Sp` in the image (about 430 MB instead of the 3.6 GB snapshot), checked with a `pacman -Sw` dry run. The LibreWolf PGO build needs a 30 GB container limit
(`MEM=30g RECIPE=... tools/archvm-testserver-build.sh`, tool default is 24g, KI-AV-048) and took 11,100 s. Report: `reports/20261223T0230Z-archvm-testserver-builder.md`.
