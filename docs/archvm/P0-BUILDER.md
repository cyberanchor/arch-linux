# Source integrity and build parameters

2026-12-21 · baseline `1b0a17c0fe0e9848792ab4906cdf5b00db08f7b8`

**No evidence of intentional substitution was found in the local comparison.** Several choices can produce
unexpected results. The recorded history and inputs explain the observed differences. This review cannot
authenticate authors, establish intent, or attest to production artifacts. See [findings](P0-FINDINGS.md).

## Source comparison before the documentation changes

| Check | Result |
|---|---|
| `git fsck --full --no-reflogs --no-dangling 1b0a17c` | Exit 0 |
| Baseline tree versus working files | All 1,287 baseline paths matched the blob IDs and Git file modes. The check read regular file bytes and the one symbolic link target. It covered 1,107 regular non-executable and 179 executable files plus that link. The new model was outside the baseline. |
| Local main `ae74902` → baseline | 24 changed paths. Shared `kconfig`, `kernel-hybrid`, `world`, `tools`, `rootfs`, `conf` and `pkgbuilds` unchanged. Makefile adds the guest include and adjusts help output. |
| Skeleton `10db073` → merge `1b0a17c` | The merge imported one shared known-issues update and three comment changes in the shared nftables, LKRG and browser policy files. No change to guest scripts, lists or overlay. |
| Local tracking reference | `origin/main` pointed to `09b2b3e`. The four subsequent main commits account for those same documentation and comment changes. No remote was fetched. |
| Authorship | Git reported no commit signatures for the skeleton and merge. A local content match alone cannot authenticate the source. |

File modes in Git distinguish the executable bit and object type. They do not record the checkout's full
permission mask or directory modes. This explains how KI-AV-008 coexists with a clean working tree.

## Hybrid settings and patch selection

`tools/hybrid-build.sh:12–50` reads `kernel-hybrid/series`, adds the hybrid version suffix, selects the
hybrid Kconfig fragments and copies the generated config. The 46 distinct patch entries all exist. The two
additional tracked files below the patch directories are README files. Patch application and compilation were
not performed. `pkgbuilds/linux-hardened-custom/PKGBUILD:85–89` runs olddefconfig again and reports a diff.
Archive the build tree's final .config alongside the generated input for a real build.

The independent comparison parsed assignments and explicit unset lines in application order, kept the last
value for each symbol and treated an absent final symbol as disabled, matching `kconfig/apply.sh:12–40`.

| Fragment | Settings |
|---|---:|
| 10-remove | 200 |
| 20-hardening | 63 |
| 30-required | 54 |
| 50-hybrid | 20 |
| Distinct effective settings | 335 |
| Differences in `generated/final-hybrid.config` | 0 |

The two overrides enable SECURITY_IPE and add ipe to LSM. KFENCE is off as requested in 50-hybrid.
The shared configuration already lacked the virtio network, graphics and input drivers in `bbf8405`
on 2026-12-07, before archvm appeared on 2026-12-21. They are also off in the recorded GCC and Clang
configurations. The pipeline starts with laptop localmodconfig. The four fragments never request those
drivers. The previous hardarch desktop test used USB networking and standard VGA (`test/run-sysimg.sh:9–11`).
This accounts for a passing historical desktop test and the incompatible guest device plan.

## Arguments observed with make -n vmimage

| Variables | Effective builder arguments |
|---|---|
| none | `--flavour release` using the documented local test path |
| FLAVOUR=debug | `--flavour debug` using the same local path |
| REPO=hardarch-hybrid | `--flavour release --repo hardarch-hybrid` |
| REPO=hardarch-hybrid FLAVOUR=debug | `--flavour debug --repo hardarch-hybrid` |
| REPO=hardarch-hybrid SELINUX=0 | `--flavour release --repo hardarch-hybrid` |
| REPO=hardarch-hybrid VARIANT=clang | `--flavour release --repo hardarch-hybrid` |

`archvm.mk:7–8` forwards FLAVOUR and REPO only. The builder defaults to SELinux enabled. The test-only
`--no-selinux` is a direct script option. VARIANT cannot change the kernel inside a selected repository.
Kernel and LKRG selection happens upstream through `tools/repo-build.sh --kernel hybrid`. The hybrid
output path shared by ordinary and test-fill builds dates to `0307c71` on 2026-12-07. See KI-AV-010.

The signed repository template requests required package and database signatures. The local branch is
documented for testing. The compatibility model uses simulated package and key commands. It does not
validate a signature, repository fingerprint, container contents or compiler invocation. The image builder
assembles binary packages. Compiler flags in `conf/makepkg-hardening.conf` and `world/makepkg-hardarch.conf`
belong to earlier builds and require their own build logs.

## Evidence needed from the build server

The local machine lacked the expected `/opt/arch-linux`, `/srv/hardarch` and `/build` trees, pacstrap,
arch-chroot and QEMU. The above checks cannot describe what a remote builder actually executed. For a release,
compare an independently approved revision against the synchronized inputs, record the container image digest,
effective arguments, repository MODE and inventory, package versions, final kernel config, module dependencies
and digests of the kernel, initrd and SquashFS. Keep the signed release manifest and boot report outside the
temporary work tree. Exclude private keys, user profiles and credentials.
