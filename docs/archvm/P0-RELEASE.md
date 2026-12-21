# archvm guest modules and release tools

Review of `1b0a17c`, 2026-12-21. See the [build analysis](P0-ANALYSIS.md) and [findings](P0-FINDINGS.md).

## What can actually be counted

- The [hybrid configuration](../../kconfig/generated/final-hybrid.config) has **119** settings equal to `m`. The
  [complete TSV](P0-MODULES.tsv) preserves source lines and marks planning groups. A setting can select several
  objects or be a dependency. LKRG is packaged separately.
- A [hardarch self-test](../../reports/20261207T121459Z-hybrid.txt) recorded **66** names on line 30.
  Its [preload list](../../overlay/rootfs/usr/lib/hardarch/late-lockdown) includes host and laptop functions.
  archvm omits `hardarch-config`. That log cannot predict the guest's loaded count.
- archvm has no boot log or initrd. The following is a **candidate load plan** for a file-backed RAM root.
  Resolve names and dependencies against the actual kernel package. The draft estimate of about five modules
  has no measurement behind it for this hybrid configuration.

| Stage | Candidate modules | Evidence and check |
|---|---|---|
| P2 initrd | `loop`, `squashfs`, `overlay` | For an SFS file on tmpfs with a writable upper layer. See `installer/live/initcpio/install/hardarch_live:5–7`. Include dependencies in the initrd. Verify the lower mount and a write to the upper layer. |
| Early system | `lkrg` | The separate LKRG package installs a unit that runs modprobe. Confirm the service runs against the matching kernel. P0 has no explicit guest enable step. |
| P4 network | `nf_tables`, `nf_conntrack`, `nft_ct`, `nf_nat`, `nft_chain_nat`, `nft_redir`, `nft_limit`, `nft_log`, `nf_log_syslog` | Candidate components for the actual expressions and logging backend. Confirm rule loading and event delivery. Resolve `nf_defrag_ipv4`, `nf_defrag_ipv6` and other dependencies from the package. Check whether `nft_nat` is needed separately. |
| P10 verified root | `dm_mod`, `dm_verity`, plus dependencies | Required in the initrd if the root uses dm-verity. Check `dm_bufio` and the selected hash implementation against the build. |
| P7 applications | Measure on first start | Check Podman with the intended storage driver, desktop, wallets, browser and Tox. The container design uses its own network namespace without an external interface. |

The kernel includes tmpfs with xattrs, virtio PCI and console, the serial console, SELinux and IPE.
The SquashFS module includes zstd and xattr support. The guest needs a decision on **virtio net,
input and display** before reducing anything else. Those drivers are disabled, so preloading them is impossible
with the recorded kernel. See KI-AV-007.

## What to leave out

Keep the shared hybrid configuration intact under PLAN A1/A10. Start with an archvm-specific preload list.
Leave out host KVM acceleration, physical AMD graphics, NVMe, optical drives, USB storage and networking,
removable FAT/exFAT media, zram and disk encryption when those devices and functions are absent. Only add
bridge, veth and TUN if a guest feature requires them. Check indirect dependencies before excluding files.
Keep module verification, LKRG, SELinux, logging and the drivers needed to boot. Do not copy the hardarch
late-lockdown module list wholesale.

Before the planned module lock, record the exact kernel release, `modules.dep`, `modules.builtin` and sorted
`/proc/modules` at initrd, desktop and first application start in a diagnostic boot. Repeat a clean boot with
the proposed preload list and the planned lock. Check the same workloads and service logs. Keep the two lists
with their corresponding kernel and image versions.

## Release utilities

| Group | Recommendation | Current evidence |
|---|---|---|
| `strace`, `tcpdump`, `lsof` | Keep in debug only | Already separated in `packages/archvm-debug.txt`. The model checks direct requests. |
| `gdb`, `perf`, `traceroute`, `tracepath`, `mtr` | Omit from release when optional | No explicit request in the six lists. Inspect the installed package set and the files supplied by dependencies. |
| `ping` and other iputils tools | Omit optional diagnostics from release. Keep a required package intact until consumers have been tested. | `iputils` is absent from direct lists. Its presence in an older hardarch inventory says nothing conclusive about archvm. |
| `ip`, `ss`, `nft`, `journalctl`, `systemctl`, SELinux utilities | Retain the service and diagnostic functions used by the image | Check dependencies and the guest's user policy separately. |
| SSH, OpenBSD `nc`, terminal | Keep for A8 | The SSH drop-in calls `/usr/bin/nc`. Verify the path in the installed package. |
| `mkinitcpio` and build tools | Keep at build time. Review removal after generating the initrd. | P2 has yet to implement the removal described in `packages/archvm-base.txt:10`. |

For each real image, compare the generated package manifest, owners of actual executables and reverse dependencies.
Prefer package-level changes. Deleting individual files from installed packages makes their recorded contents
inaccurate. Retest boot, NetworkManager, the Tor panel, SSH, desktop alerts and container startup after any trim.

## What ping would show

Assume a running guest, the intended rules loaded, a route, and permission to use ICMP. An external IPv4
`ping` sends ICMP Echo. The draft offers no Tor transport for Echo, so expect no replies and a timeout or
a local send error. With a hostname, lookup can fail first or yield a virtual address. Neither a successful
lookup nor a loopback reply measures the Tor path. The IPv6 stack is intended to be disabled. A missing binary,
insufficient permissions or no route can stop the test earlier. No ping was sent in this review.

For a user-facing connection indicator, separate clock confirmation, Tor bootstrap, name resolution and a
user-initiated HTTPS check through the configured SOCKS endpoint. Avoid automatic background probes.
