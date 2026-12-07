# hardarch release candidate rc3 (2026-12-06)

RC2 plus the package updates from the CVE scan of 2026-12-06 ([report](20261206T2120Z-cve-scan-rc2.md)), with QEMU
built for x86 only. Built on the build host from the frozen snapshot `20261128-133935`; the updated packages use
current Arch PKGBUILDs.

## Image

| | |
|---|---|
| ISO | `/srv/hardarch/rc3/iso/hardarch-rc3-2026.12.06-x86_64.iso` |
| Size | 2297692160 bytes (2.14 GiB) |
| sha256 | `9cb5e166833ba657dac1e80dc83fad765750fee688306b309f97d3b10fbe6a66` |
| Test ISO | `hardarch-rc3-test-2026.12.06-x86_64.iso` (`ISO_TEST=1`: adds the "TEST unattended install" boot entry used by `installer/run-install-test.sh`), sha256 `698703a9c9106cc4828bb14a456fb4f86871bf72450ac16b88ff7fbead3562c4` |
| Source | `main` 3f0f72e = GitHub `main` 93f2a5b + 8362ffb, 7f459e7, dda927c, 3f0f72e |
| Kernel | unchanged: `linux-hardened-custom 7.3.6.hardened1-1` (GCC) + `lkrg-linux-hardened-custom 1.0.1.r0ec24e8-3` |
| Rootfs | 639 packages (as in RC2), 5.3 GiB, squashfs 2.1 GiB |

## Changes against RC2

Package changes in the image (`pacman -Q` of the rootfs, RC2 -> RC3). Every other package is unchanged.

| package | RC2 | RC3 | reason |
|---|---|---|---|
| qemu (the 10 split packages in the image) | 11.1.3-1.1 | 11.1.4-1.1 | 9 CVEs; x86 targets only (8362ffb) |
| expat | 2.10.0-1.1 | 2.11.0-1.1 | 4 CVEs |
| xz | 5.8.4-1.1 | 5.8.5-1.1 | 3 fixes (no CVE ids yet) |
| openssl-3 | 3.5.9-2.1 | 3.5.10-1.1 | 13 CVEs fixed in 3.5.10 |
| shadow-selinux | 4.20.0.arch1-1.1 | 4.20.4.arch1-1.1 | 1 CVE (newuidmap/newgidmap); PKGBUILD vendored (dda927c) |
| libvirt-selinux | 1:12.9.0-1.1 | 1:12.10.0-1.1 | 1 CVE (7f459e7) |
| hardarch-config | 0.6.0-5 | 0.6.0-6 | English comments in the dnscrypt-proxy config (93f2a5b) |
| selinux-hardarch-local | 1.0-5 | 1.0-6 | rebuilt: it is not certain that the RC2 package contains 4e554bc (3f0f72e) |

QEMU for x86 only (owner's decision, `world/patches/qemu.sh`): 56 split packages instead of 84. The build took 897 s
instead of 7457 s, and SHSTK-unmarked binaries dropped from 70 to 4. The repository has 1262 packages (28 fewer).

## Build

One chain on the build host, 22:09-22:45 UTC (36 min including four restarts):

| step | result |
|---|---|
| world | qemu 897 s (unmarked 4), expat 14 s, xz 50 s, openssl-3 64 s; all `unmarked=0` except qemu |
| own | shadow-selinux 56 s, libvirt-selinux 60 s (`shstk-unmarked=0`) |
| hardarch-config, selinux-hardarch-local | built (see incidents 2 and 1) |
| repo-build | 1262 packages, 63 newly signed, `MISSING 0`; closure 644 (system 640, live 138): own 38, world 606, fallback 0 |
| rootfs | 639 packages |
| ISO | test ISO and release ISO, `xorriso` without errors |

Incidents (each recorded as a fix or a known issue):

1. `hardarch-selinux` did not start: AppArmor profile, but AppArmor has been off on the host since its reboot on
   2026-12-05. KI-RC3-001; built in a throwaway container with `--security-opt apparmor=unconfined`.
2. `make config-pkg`: `virt-fw-vars: command not found` in hardarch-builder. KI-RC3-002; built in
   `localhost/hardarch-live-builder:1`.
3. rootfs rc 126: `rootfs/build-rootfs.sh` and `installer/build-iso.sh` had mode 644 in git. Fixed in 50ba4d8.
4. rootfs rc 1: the inner podman refused to run ("boot ID differs", stale `/run/libpod` from before the host
   reboot). Worked around by deleting the directory; fixed in 5173044 (own `--tmpdir` in the wiped store, checked
   in the builder).

`mksquashfs` printed 13 warnings `Unrecognised xattr prefix system.posix_acl_{access,default}`: squashfs does not
store POSIX ACLs. Checked: the 8 paths with ACLs in the rootfs are `/var/log/{journal,audit,tetragon,hardarch,suricata}`,
`/var/log/sudo.log`, `/var/log/tetragon/tetragon.log` and `/var/lib/tpm2-tss/system/keystore`. tmpfiles sets these
ACLs again at every boot (`hardarch-mon.conf` `A+` lines; tpm2-tss `a+`), and new files inherit the default ACLs.
Nothing is lost.

## CVE status

Same method and feeds as the RC2 scan (Debian tracker by upstream version, CISA KEV; `tools/cve/`).

- "Older than the fix" rows: 111 -> 93. Resolved by version: qemu 9, expat 3, xz 3, shadow 1, libvirt 1. The fourth
  expat CVE (CVE-2026-137951) moved to "same version, Debian patch" (Debian 2.11.0-2).
- openssl-3 3.5.10: the version comparison still flags 63 CVEs because Debian fixes them in 3.6.x. The 3.5 branch
  changelog lists 58 of them as fixed in 3.5.6-3.5.10, including 13 in 3.5.10, which RC2 still had open. It does not
  mention the other 5: CVE-2026-120667, -28386, -35188, -42765 and -54876. They are probably 3.6-only code; not verified.
  In the image only python uses openssl-3.
- Still open: krb5 1.22.2 (19; Arch has 1.22.3-1 only in core-testing, since 2026-12-01) and libyaml 0.2.5 (1; Arch
  has nothing newer). False positives unchanged: libevent 8, bash-completion 1, xorg-xrdb 1.
- CISA KEV: no hits.

## Tests

Two runs on the build host, both with the test ISO, installing into blank disks (NVMe + USB stick) and booting the
installed system in QEMU/KVM (SeaBIOS = Legacy, OVMF = UEFI).

### Run 1 (2026-12-06 22:46 UTC): the test harness was wrong

`install-legacy` rc 0; `desktop-legacy`: every session check PASS, then the test waited 70 min for a power-off that never
came. The serial logs show `-bash: !m: event not found` twice. RC2's logs show the same two lines.

- The test password contains `!`. It went into the interactive serial shell unquoted, so bash ran neither the AVC query
  nor `systemctl poweroff`. RC2's "0 AVC" was never measured, and its Legacy desktop run hung until the build host
  rebooted on 2026-12-05.
- Plain `sudo` stays in `staff_t` (KI-ST-004). There, `ausearch` cannot read the audit log, `pacman -Qkk` cannot read
  most of `/usr`, and systemd hides the units that `staff_t` may not see from `systemctl --failed`. The install test
  printed "0" for all of these.
- The desktop test's session mark was MM/DD/YYYY, which `ausearch -ts` cannot parse in the test user's ru_RU locale.

Fixed in 400275f, ec97dd4 and 6697c9a: admin queries run as `sysadm_r:sysadm_t`, the password is quoted, history
expansion is off, `ausearch` runs in the C locale with its errors visible, a query that did not run is a FAIL, and the
power-off wait is limited to 180 s. Stopping the stuck runner closed its tmux window, and the test's exit trap killed
the VM before it could be inspected.

### Run 2 (2026-12-07 00:15-00:31 UTC, harness ec97dd4)

| | Legacy | UEFI |
|---|---|---|
| install | rc 0 | rc 0 |
| `hardarch-status` (sysadm_r) | Enforcing, auditd immutable (`-e 2`), Tetragon active with 27 policies, alertd, AIDE success, nftables + kill switch on, lockdown integrity, LSM stack, `modules_disabled=1`, LKRG loaded (validate 3, enforce 2, block_modules 1), 0 failed units | same |
| AVC since boot (install boot) | 374 lines, many of them caused by the test's own `systemctl --failed` as `staff_t` (fixed in 6697c9a) | 370 |
| desktop in Enforcing | PASS: XFCE processes, pipewire/wireplumber/pipewire-pulse, `pactl info`, AVC query as sysadm_t, power-off | PASS |
| AVC since the login | 40 lines, 7 unique | 12 lines, 5 unique |

The denials that remain after the fixes below are listed in KI-RC3-003. None of them broke the session. The test
user's login also raises Tetragon `high` alerts (KI-RC3-004).

### Defects found by run 2 and the probes after it

The working queries exposed two defects of the installed system. Both were already in RC2 (its Legacy install log shows
the same container failures). Both are fixed in `main` and need the next build.

1. **In some boots no container starts.** dnscrypt-proxy (the only DNS resolver), Loki, Prometheus, Alloy, Grafana
   and node-exporter restart forever with "kernel does not support overlay fs". Without the fix, every one of the 4 UEFI
   boots and both first boots failed. overlay is a module. The container units can start before
   hardarch-late-lockdown has loaded it. SELinux denies podman the autoload, and containers/storage caches the failed
   check for the whole boot (`/run/containers/storage/overlay/overlay-false`). Because the units are in auto-restart,
   `systemctl --failed` stays empty. Fix: bac03b3 loads overlay and tun via `modules-load.d` at sysinit. With it, two
   UEFI boots in a row had all six containers running with 0 restarts.
2. **dnscrypt-proxy cannot write its logs.** `/var/log/dnscrypt-proxy` was `initrc_var_log_t` and
   `/var/cache/dnscrypt-proxy` `var_t`, because `ExecStartPre=install -d` created them. `/var/lib/sing-box` is made the
   same way. Fix: 5a38af1 adds a tmpfiles rule that creates and relabels the directories. With it, dnscrypt-proxy wrote
   its three log files in two boots.

The probe scripts and logs are on the build host in `/srv/hardarch/rc3/` (`probe*.py`, `logs/run2/probe*.out`). The
test disks were modified by the probes.

### Not run for RC3

Live enforcing, detect, smoke, fullcheck, the TUI test. The CVE check of the kernel and the container images is also
still to do (see the RC2 scan).

## Known issues

New or changed with RC3 in [docs/KNOWN-ISSUES.md](../docs/KNOWN-ISSUES.md): KI-RC3-001 (AppArmor profile of
`hardarch-selinux`), KI-RC3-002 (`virt-fw-vars` missing in hardarch-builder), KI-CVE-002 (now partly fixed),
KI-RC2-002 (cause found: the test ran as staff_t; fixed in the test), KI-RC3-003 (AVC denials of the installed system), KI-RC3-004 (Tetragon alerts at login), KI-RC3-005 (no MCS category on the container state directories).

## Commits

In the image: 8362ffb, 7f459e7, dda927c, 3f0f72e.

After the build:
- 50ba4d8: scripts executable, KI-RC3-001/002.
- 603fb0e: README.
- 400275f, ec97dd4, 6697c9a: test harness.
- 5173044: rootfs tmpdir.
- 5a38af1, bac03b3: the two image defects above.
- c884e6c: hardarch-config pkgrel 7, carries them into the next build.

The RC3 ISO does not contain these fixes.
