# Full functional check of hardarch RC1 (2026-11-29)

Test bench: RC1 installed onto a clean QEMU disk (`/srv/hardarch/vm/fc`, LUKS, SELinux Enforcing, root shell `sysadm_r:sysadm_t` on ttyS1, the XFCE desktop of the user `tester` in `staff_t`). Scripts: `test/fullcheck/g01..g14`. Logs: `logs-final/` (after the fixes), `logs-first-pass/` (before the fixes, plus runs with `setenforce 0`/permissive domains to find out what the policy hides). Screenshots (not in git): `/srv/hardarch/logs/fc/shots/` (list in `screenshots-on-server.txt`).

| Group | PASS | FAIL | SKIP | Note |
|---|---|---|---|---|
| g01 coreutils/find/grep/sed/awk/diff/patch/file | 109 | 4 | 0 | no `patch` and no `hostname` in the image |
| g02 archivers | 31 | 1 | 5 | no squashfs-tools, 7z, unzip, lzip, lzop, pigz |
| g03 users/auth | 38 | 5 | 1 | enforcing; permissive: 40/3/1 |
| g04 systemd | 53 | 6 | 0 | permissive: 56/3/0 |
| g05 storage | 26 | 16 | 3 | enforcing; with permissive fsadm/lvm/mount: 41/2/3 |
| g06 processes/debugging | 33 | 3 | 5 | no htop, gdb, ltrace, perf, bcc |
| g07 network | 36 | 15 | 5 | permissive: 43/9/2 |
| g08 cryptography | 28 | 14 | 4 | gpg does not work for sysadm_t (policy) |
| g09 pacman | 13 | 7 | 1 | repository disk: symlinks on an unlabeled filesystem (KI-FC-013) |
| g10 security stack | 33 | 6 | 0 | tetra not available to sysadm_t |
| g11 containers | 28 | 6 | 0 | after the fixes 6 units active |
| g12 virtualisation | 9 | 11 | 1 | libvirt: SCHED_CORE/no SMT (environment) |
| g13 GUI | ~77 | ~18 | ~5 | 40 .desktop entries: 28 start, the rest in KI-FC-014 |
| g14 languages/toolchain | 40 | 0 | 3 | gcc with the hardening flags, FORTIFY abort, SHSTK note, tester denied |

## Real defects (fixed, one commit each)

1. `fix(monitoring)` the hmon-* users/groups were never created (a colon in GECOS), and the block 970-979 overlapped systemd's dynamic uids; Alloy without the journal (KI-DET-001: confirmed on the installed RC1, gids 981/969 instead of 190/977). Now 900-909 + an ACL on the journal.
2. `fix(selinux)` the stack containers could not write their state (Prometheus in a crash loop, ~200000 denials, Alloy did not start): module `hardarch_containers`, fixed MCS levels.
3. `fix(installer)` honeyfiles created `~/.config`, `~/.ssh`, `~/.local` as root: the desktop did not start for the first user.
4. `fix(selinux)` the XFCE session died in Enforcing right after login (glycin loader, memfd, D-Bus activation of xfconfd): changes in `hardarch_desktop.te`.
5. `fix(selinux)` `/etc/shadow` got `shadow_history_t` after every `passwd`/`chpasswd`: module `hardarch_auth`.

Checked live in the VM (applied on top of RC1 and restarted); the packages `hardarch-config` (pkgrel 4) and `selinux-hardarch-local` (pkgrel 2) have to be rebuilt and the repository/ISO assembled by hand (the repository was read-only for me).

## Not fixed

See `docs/KNOWN-ISSUES.md`, KI-FC-001..014 (missing packages, tetra/sysadm, tetragon.log permissions after rotation, libvirt, sysadm_t gaps, newgrp, podman run as root, AVC noise, no sound server, hardarch-update from a medium, the list of GUI applications).

## What can only be checked on the laptop

CET/SHSTK, libvirt with SMT and KVM, real hardware (sound, V4L, Wi-Fi, GPU), `hardarch-update` from a FAT stick, screen lock with password entry, LibreWolf (the browser image was not loaded on this install).
