# hardarch release candidate rc1 (2026-11-29)

## Image

| | |
|---|---|
| ISO | `/srv/hardarch/iso/hardarch-2026.11.29-x86_64.iso` (not `-testfill`) |
| Size | 2454470656 bytes (2.29 GiB) |
| sha256 | `7e2d5fb13f9282ab1428640cb28181b336caead456198ef9550a8fa646554593` |
| Build | `tools/repo-build.sh` (release, `--kernel gcc`) -> `build-rootfs.sh --repo hardarch` -> `build-iso.sh --repo hardarch` under `nice -n 10` |
| Base | main `bc1044a` + branch `rc1` (see "Defects and fixes") |
| Kernel | `linux-hardened-custom 7.3.6.hardened1-1` (GCC) + `lkrg-linux-hardened-custom 1.0.1.r0ec24e8-3` |

## Repository

- Mode `MODE=release`, `MISSING = 0`, test-fill not used, not a single Arch binary package.
- 1182 packages in `/srv/hardarch/repo/hardarch/x86_64`; the image closure has 593 names: own 38, world 555, world-fallback 0, any-snapshot 0, MISSING 0. The rootfs has 585 packages.
- Signing key (public part): ed25519 `62A0 1672 3CDB E150 278B 7E1B D3F2 68C5 4320 B4EB`, `keys/hardarch-repo.asc`.
- Signatures: all 1182 `.sig` checked with the public key, 0 errors; `hardarch.db.sig` is valid. The first run signed all packages anew (the repository directory was empty), the second signed only the new `hardarch-config`.
- slang 2.3.3-4.1, gdbm 1.26-2.1, grub 2:2.16-1.1, protobuf/python-protobuf 36.1-1.1, iproute2-selinux 7.3.0-1.1, llvm 23.1.5-1.1: every repository file is a hard link to the newest build in `world/out` or `own/out` (build times slang 07:53, gdbm 08:22, iproute2-selinux 08:42, protobuf 10:33, grub 10:42, llvm 10:49 UTC) and correctly signed. Details: `reports/20261129T1148Z-repo-rc1.txt`.

## Defects and fixes

1. **hardarch-config was older than the overlay** (a real defect, found by the first selftest run). The package `0.6.0-1` was built on 28.11 at 20:41, before the fx branch was merged; pkgver did not change, so `repo-build` took the old package. The image had the old `20-credential-files.yaml`, `90-system-writes.yaml`, `hardarch-images.service`, `hardarch-suricata.container`: tetragon killed `podman` while it unpacked layers (2 of 8 images loaded: grafana/loki/prometheus/alloy/node-exporter/suricata did not start), suricata went into a restart loop. Fix: `pkgrel=2` in `pkgbuilds/hardarch-config/PKGBUILD`, package `0.6.0-2-any` rebuilt (`makepkg -f -d` in `hardarch-builder`, like `make config-pkg` but without `make sync`, which would have overwritten the pkgrel), repository rebuilt (1 new package signed), rootfs and ISO built again. Repeated selftest: 8/8 images in one boot, monitoring stack up, suricata inactive without tun0 and starting/stopping with tun0, a system write to `/etc/passwd` in the host mount ns is killed, in a separate mount ns it is not. Lesson: **after any change in `overlay/` the `hardarch-config` pkgrel must be bumped**, otherwise `repo-build` does not notice (already described as P2-1 in `docs/TESTPLAN.md`).
2. `installer/run-install-test.sh`: the report stopped at the echo of `echo ==END==` and lost the `findmnt`/`lsblk` results. Now the end marker is built by the shell (`==EN""D==`), the wait is 420 s, and `lockdown`, the number of lkrg modules, the number of failed units, `pacman.conf`, `pacman -Qkk` were added; logs go to a separate folder `logs/rc` and a copy per mode (`vm/inst-rc`), so as not to collide with other runs (someone used `vm/inst` in parallel).
3. `test/sysimg-selftest`: a false `TOOLCHAIN-RESULT: FAIL` because its own file `/usr/local/bin/sysimg-selftest` was in the "extra" list. Fixed in rc1 (own scripts excluded), NOT re-run: in the run all real toolchain binaries have the status DENIED.

## Test matrix

| Test | Result |
|---|---|
| 3a. Install legacy, LKRG on (`reports/*-install-legacy-rc1.txt`) | PASS: LUKS prompt, login, SELinux Enforcing, `staff_u:staff_r:staff_t`, LKRG loaded, failed units 0, `/usr` ro, `/boot` ro,nosuid,nodev,noexec, lockdown `[integrity]` |
| 3a. Install UEFI, LKRG on (`reports/*-install-uefi-rc1.txt`) | PASS (the same checks) |
| 3b. TUI in Russian up to the summary (`reports/*-tui-ru-rc1.txt`) | PASS: 20 screens, the summary screen ("Check before installing" in the Russian UI), cancel without writing; screenshots are not committed |
| 3c. sysimg selftest (`reports/*-sysimg-rc1.txt`) | PASS: XFCE/LightDM + tester session in `staff_t`, NetworkManager, nftables `hardarch` and `hardarch_mon`, kill switch ON, Tetragon 10 policies enforce/monitor, 8 images in one boot (`hardarch-images` active, Result=success, NRestarts=0), loki/prometheus/alloy/grafana/node-exporter up, targets up, ports only on 127.0.0.1, suricata inactive without tun0, AIDE last check success, auditd enabled=2, LKRG active validate=3 enforce=2, TOOLCHAIN: all binaries DENIED (see item 3 above) |
| 3c. hardened_malloc on system services | PASS: auditd, chronyd, NetworkManager, polkit, systemd-logind, udisks2 have hardened_malloc in their maps; virt* are socket-activated and were inactive at check time (SKIP) |
| 3d. `smoke-binaries.sh all` (`reports/*-smoke-rc1/`) | PASS with a caveat: 1826 binaries, 10962 runs; services 81 PASS / 2 FAIL (`tc`, `ping`: the same as in the previous QA) / 0 CRASH. The crashes (SIGSEGV 38, SIGABRT 26+2) are the same set as in `20261129T083327Z-smoke-testfill-qa-after-fixes` (imlib2_*, at-spi*, gst-hotdoc-plugins-scanner, xfce4-find-cursor, llvm-gpu-loader, llvm-ifs, pp-trace, pzstd FILE, unixcmd, v4l2-sysfs-path, gi-decompile-typelib); orc-bugreport, spirv-as, showjournal are gone. One is new: `spirv-link FILE` SIGSEGV: the cause is found, it is the zeroed `/usr/lib/os-release` in the test image (during smoke some tool with the FILE argument truncated it), `spirv-link` dereferences NULL on empty input (SEGV_MAPERR addr 0x10), on non-empty input it fails cleanly. An upstream bug on an empty file, not hardening. No `buffer overflow detected`, no SIGILL, no FORTIFY errors |
| 3e. SHSTK closure (`reports/*-shstk-closure-rc1.txt`) | PASS: only 12 objects are unmarked: podman (podman, podman-remote, quadlet, rootlessport), tetragon-bin (tetra, tetragon), libcap `captree`, `checksec`, compiler-rt (asan, hwasan, hwasan_aliases, tsan). All of them Go binaries and sanitizer runtimes. dnscrypt-proxy, libomp, libunwind are not in the list (dnscrypt-proxy is already marked, libomp and libunwind are not in the image). Nothing unexpected. grub and python-protobuf: marked |
| 3f. `pacman -Qkk` (`reports/*-qkk-rc1.txt`) | PASS with an explanation: no lost files and no content changes. Only expected mismatches: mode 0750 on the toolchain (gcc, clang, llvm, binutils), removed suid/gid bits (fusermount, utempter etc.), backup files (`/etc/pacman.conf`, fstab, mkinitcpio, passwd etc.), `/usr/lib/os-release` (branding) |
| 3f. `pacman.conf` | PASS: only `[hardarch]`, `SigLevel = Required DatabaseRequired`, `LocalFileSigLevel = Required`; the keyring holds only pacman's local master key and the hardarch key, no Arch keys |
| 3f. `hardarch-update` on a repository copy on a second disk | PASS: database signature OK, `pacman -Syu`: "there is nothing to do", `pacman -Qu` empty. Negative test (corrupted `hardarch.db`): "database signature is NOT valid", rc=1 |

## Known limitations

- **CET/SHSTK can only be checked on the laptop**: the server (Xeon E-2236) and QEMU have no shadow stack; the binaries are marked, but the actual enabling on the hardware is not checked.
- The Clang kernel variant is experimental (`docs/CLANG-LKRG.md`), the release uses GCC.
- The repository signing key is on the server without a passphrase (`/opt/arch-linux/private/repo-key/`): the owner should replace it with an offline key (`docs/UPDATES.md`), then rebuild the repository and the image.
- Residual Tetragon risks (`docs/MONITORING.md`): the Sigkill of the `credential-files` policy acts only in the host mount namespace; root with `CAP_SYS_ADMIN` can create a new mount namespace (`unshare -m`) and write the real `/etc/passwd` from there; it is not killed, there is only an alert (checked by the selftest: rc=0 and alert POST); SELinux and lockdown protect; there is no allow-list by `/proc/self/exe`; a manual `podman load` as root in a normal shell is still killed (`systemd-run -p PrivateMounts=yes` is needed); policies 10/11/50 do not see inside the stack containers; Suricata takes ~1.3 GB RAM, watches only `tun0` and does not work without the tunnel.
- The `40-ptrace-modules` policy is noisy: tens of thousands of `KPROBE_ACTION_POST` events per boot (systemctl, ss, systemd, journald); the alerts are in `alerts.jsonl`, but they need filtering.
- `sudo` from `staff_u` gives no access to the systemd state (`Failed to retrieve unit state: Access denied` in `hardarch-status`): administration needs a role change; on the test install `hardarch-status` from staff shows incomplete data.
- The install was checked with one configuration (aes-xts-plain64, no integrity, no random fill), both boot modes, USB stick + NVMe.
- In the test image the smoke test truncates `/usr/lib/os-release` and replaces `/etc/os-release` with a socket (a side effect of the tool, does not affect an installed system).

## What the owner has to do on the laptop

1. Write the ISO (check the sha256 above), install, boot.
2. Check CET: `grep x86_Thread_features /proc/<pid>/status` for several processes (e.g. `systemd`, `NetworkManager`, `Xorg`, `xfce4-session`, `bash`): `shstk` is expected. Go binaries (podman, tetragon) will have no mark, as expected.
3. If something does not start because of the shadow stack: in the GRUB menu add `clearcpuid=user_shstk` to the command line (escape hatch) and report which process crashed.
4. Verify the repository key fingerprint over an independent channel and replace the key with an offline key before real use.

## Commits of the rc1 branch

Branch `rc1` in `/opt/arch-linux-wt/rc1` (from main `bc1044a`), at the time of this report not merged into main and not pushed.
