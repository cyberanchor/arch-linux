# ArchVM RC3 packages, 2027-01-01

[Changes from RC2](updated.tsv) lists the old and new package versions, package base and image membership. The signed repository contains 1,366 archives. We replaced 63 archives from 41 package bases.

| Scope | Updated | Total packages |
|---|---:|---:|
| [Release](packages-release.txt) | 44 | 495 |
| [Debug](packages-debug.txt) | 45 | 499 |

Both images keep their RC2 package sets. Debug also updates `strace`. The 18 rows marked `repository` are outside both images. The manifests come from the guest pacman databases. They exclude the build tools and the separate qTox container store, which we reused from RC2.

## Build and verification

The build used two builders with the project's November 28 and December 22 snapshots. We checked SHA-256 on the transferred packages before staging them. The build includes 36 Arch package bases, three SELinux variants (PAM, D-Bus and shadow), linux-hardened 7.3.11 and a matching LKRG rebuild at `14b2dcc4d189`. See the [kernel source checksums](kernel-sources.sha256). We verified the upstream kernel and hardening patch signatures. Other source checks depend on each recipe. Some provide checksums only.

The dav1d release signature verified after refreshing the VideoLAN key from the publisher with the same fingerprint, `65F7C6B4206BD057A7EB73787180713BE58D1ADC`. We retained libnl 3.12.0-1.1 because the signing key for the proposed rebuild had expired.

The first RC3 build failed the socket checks. Its iproute2 7.4 `ss` reported that the guest kernel lacks `sock_diag` support, so the checks could not enumerate TCP or UDP connections. We discarded those images and restored the signed RC2 build of iproute2-selinux 7.3.0-1.1. The kernel configuration and socket checks remain unchanged.

Boost stays at 1.92 for the Monero ABI. The systemd packages stay together at 262.3 and SELinux libraries at 3.11. The project builds of LibreWolf 162.0.1_1 and libevent 2.1.13-4.1 remain in place. Monero and Monero GUI move to 0.18.5.5. Their lists of files lacking the SHSTK property match RC2 (13 and 1 respectively).

We checked both signed indexes and all archive signatures and SHA-256 digests before and after building the images. We then extracted each ISO's SquashFS, verified its embedded SHA-512 checksum and compared its installed package versions to the manifest and signed repository. The verifier also rejected altered data, a mismatched signature and a missing signature in negative tests. These checks do not cover every upstream package test suite.
