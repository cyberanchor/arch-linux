# Archvm RC1 P2 artifact review, 2026-12-22 19:41 UTC

**Boot milestone passed.** This review covers the two images identified by the
[original P2 report](20261222T1925Z-archvm-iso-boot.md) (image sources at
`ed17974`). I rechecked the artifacts and saved logs on the build server.
I did not rebuild or reboot them. Filenames can be reused during RC1.

| ISO under /srv/hardarch/archvm/iso | Bytes | Recomputed SHA-256 |
|---|---:|---|
| archvm-rc1-20261222-x86_64.iso | 921042944 | `82c4ebe92a67302e156ab62568caccd320955e5e21d9525dfc38b4146b8a069b` |
| archvm-rc1-debug-20261222-x86_64.iso | 923140096 | `933a5b818ef5ab78cdaa0038c17b0f4d6d15306fc67b3dd4a77a20da8038e457` |

Both match the recorded values. Streaming `arch/x86_64/archvm.sfs` from
the release ISO with bsdtar gave the same SHA-256 as the inspected
`work/archvm/archvm-release.sfs` file,
`b5a5e7a0380d79170abf93b5ab5cbf736185a2ca523f0334e0a9171d2d4833ca`.
Its pacman database contains `linux-hardened-custom-7.3.6.hardened1-1`,
`librewolf-161.0.0_1-1.1` and `tor-0.4.9.17-1.1`. I found no Psi+
or qTox executable or bundled qTox container in that filesystem.

## Boot evidence

The four `/srv/hardarch/archvm/test/final-*/results.txt` files contain
56 PASS rows. The same checks recur across runs.

| Run | Passed | Scope |
|---|---:|---|
| final-debug-bios | 20/20 | Debug guest with serial root console |
| final-debug-uefi | 20/20 | Debug guest with serial root console |
| final-release-bios | 11/11 | Release variant with extra console and logging arguments |
| final-release-noserial | 5/5 | Unmodified release, BIOS only |

I inspected the last run's `screen.png`. It shows LightDM waiting for
a password for user `user`. The automated screen check only tests PNG size.
The other checks cover capture, eject, continued operation and poweroff.
P2 ran without a network adapter. A working desktop session, release UEFI,
Tor routing, DNS containment and application behavior still need separate tests.
The six logged AVC denials in the serial release run are tracked in KI-AV-034.

## Two false positives reproduced in the boot test

I evaluated the individual assertions from
[`test/archvm-iso-boot.sh`](../test/archvm-iso-boot.sh) at `3712a5a`
with synthetic command output. Both actual P2 logs support the intended result.

1. **Line 159, lkrg-loaded.** With rc 1, no LKRG module row,
   `kernel.modules_disabled = 1` and
   `sysctl: cannot stat /proc/sys/lkrg/block_modules: No such file or directory`,
   the check returns PASS because the error includes the substring `lkrg`.
   Require a successful query, a live LKRG row in /proc/modules and
   `lkrg.block_modules = 1`. Both debug guest logs show the live row and
   both sysctls set to 1.
2. **Line 228, release-initrd-ran.** Moving the return to enforcing after
   the first `systemd[1]:` line still yields PASS. The four independent
   searches only check presence. Require ordered matches for the loop,
   permissive transition, overlay, enforcing transition and first PID 1
   systemd message. In the actual serial log enforcing resumed at 14.903284 s,
   before the first systemd message at 15.085806 s.

## Before approving a complete RC1

The separate 7.3.10 kernel build finished at 19:37:52 UTC, after the release
ISO at 19:07. The [LibreWolf 162 PGO failure](20261222-1836-archvm-librewolf-162-build-failure.md)
left the candidate output directory empty. Recheck versions on the next ISO.
Commit `3712a5a` adds desktop and network changes after P2. Repeat boot and
network tests on the new hashes, including Tor startup and loss of connectivity.
Verify Psi+ and qTox startup under SELinux Enforcing and track the Podman
blocker [KI-AV-005](../docs/archvm/KNOWN-ISSUES.md).
