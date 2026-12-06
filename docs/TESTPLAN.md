# Testing the hardarch build

Run date: **2026-11-28**  
Code checked: `0678f0d` + fix `a31096c` (see "Defects found")  
Test bench: build host Ubuntu 24.04, Xeon E-2236, 31 GB RAM, QEMU 8.2.2 + KVM, podman containers

Recommendations for stronger isolation: [ISOLATION-ROADMAP.md](ISOLATION-ROADMAP.md)
Kernel parameter matrix: [CMDLINE-MATRIX.md](CMDLINE-MATRIX.md)
Clang build: [CLANG-REVIEW.md](CLANG-REVIEW.md)

---

## 1. Summary

The build was checked at the level of the kernel, boot, LKRG, SELinux, services, network, desktop and
build pipeline. The kernel and its runtime settings are the **strong part of the project**: 91 checks PASS,
the only FAIL is the RETBleed warning on the Intel test bench; the protection could not be weakened through
boot parameters.
The system part is **unfinished**: SELinux in enforcing breaks the network and the graphics, Tetragon
does not start, libvirt does not work, `/usr` and `/boot` are not read-only, and there is no ISO
and no installer yet.

| Layer | Score | Comment |
|---|---|---|
| Kernel and attack surface | **9/10** | 117 modules instead of ~6000, no io_uring/kexec/sysrq/devmem/debugfs, module signatures, lockdown |
| Runtime integrity (LKRG) | **8/10** | LKRG in enforce, block_modules, policy applied |
| MAC (SELinux) | **4/10** | The policy exists but is permissive; enforcing breaks NetworkManager, LightDM, dnscrypt |
| Monitoring | **4/10** | auditd/AIDE work, Tetragon does not start, alerts are local only |
| Isolation (VMs/containers) | **3/10** | libvirt does not connect, podman storage with a broken path, the browser container not checked |
| Boot integrity | **5/10** | LUKS2 with a detached header is good; open `/boot`, Legacy BIOS, no GRUB password, no verified boot |
| Build pipeline | **4/10** | Two build blockers, no ISO/installer, the rootfs is built from an outdated `hardarch-config` |
| Overall "as a finished product" | **6/10** | An excellent prototype, but the protection is not "switched on" as a whole yet |

For comparison: plain Arch Linux / Ubuntu are not hardened in this sense at all (thousands of
modules, debugfs/devmem/kexec available, no MAC and no LKRG). Fedora is stronger on SELinux
enforcing and Secure Boot out of the box, but weaker on attack surface. Kicksecure is the closest
in philosophy, but hardarch cuts subsystems more aggressively. Qubes wins on isolation,
but it is a different architecture. Tails solves anonymity, not kernel hardening.

---

## 2. What was tested

| Artifact | Size | Version / note |
|---|---|---|
| `vmlinuz-gcc` | 14 MB | `7.3.6-hardened1-1-hardened-custom`, built 2026-11-28 07:18 |
| `initramfs-gcc.img` | 22 MB | test initramfs without `autodetect` |
| `rootfs.sfs` | 1.2 GB | rebuilt from HEAD, squashfs+zstd |
| `sysimg.img` | 16 GB | ext4, full system + test user `tester` |
| `test-gcc.img` | 6 GB | minimal image for kernel checks |
| Containers | 40 MB | `hardarch-sing-box:1.14.6`, `hardarch-dnscrypt-proxy:2.1.21` |

### There is no ISO image

This is an important result, not an oversight of the testing:

- the directory `/srv/hardarch/iso/` is empty;
- the `Makefile` has no `iso` target (only `testimg`, `sysimg`);
- in `README.md` the item "ISO (archiso), full install test in QEMU" is not checked;
- `find / -name '*.iso'` finds nothing but an empty `/tmp/vmt/dummy.iso`.

So the boot artifacts that really exist were tested: the minimal test
disk and the full system built from `rootfs.sfs`. The installer and the LUKS layout were not
checked: they are not in the code yet.

---

## 3. Test bench and limits

- QEMU/KVM, `-machine q35`, `-cpu host`, NVMe, serial console `ttyS0`.
- The test kernel boots with `root=LABEL=...`, `console=ttyS0` and the full production cmdline
  from `overlay/rootfs/usr/lib/hardarch/cmdline`.
- The checks run as a probe script on a systemd timer (`OnBootSec=25s/45s`), so that
  `systemd-analyze` has recorded the end of the boot. The result goes to
  `ttyS0` and to `/var/log/probe.log` on the disk.
- Line format: `PROBE|PASS|name|details`, `PROBE|FAIL|...`, `PROBE|WARN|...`,
  `PROBE|INFO|...`.

Limits to keep in mind when reading the results:

1. **The test host is Intel, the target machine is AMD.** So the logs contain `kvm_amd: CPU 0 isn't AMD or
   Hygon` and the RETBleed warning. On the target machine these lines will most likely not
   appear; this is an artifact of the test bench, not a build defect.
2. **The minimal test image** has no SELinux userland and no auditd. The SELinux and
   auditd checks were done on the full system.
3. `mk-sysimg.sh` overwrites `/etc/fstab`, so read-only `/usr` and `/boot`
   were only checked as "is there a separate mount"; the test image has none.
4. `hardarch-config` in the checked rootfs is version **0.3.0, built before commit
   `0678f0d`**. So the image lacks `hardarch-honeyfiles`, `hardarch-cve-check.timer` and the
   panic button, although they are in git. A pipeline defect, not missing code.

---

## 4. Run scenarios

| ID | Scenario | Cmdline | What was checked |
|---|---|---|---|
| T1 | Basic boot | production + `hwtest=baseline` | kernel, lockdown, LSM, modules, sysctl, LKRG, audit, timings |
| T2 | Without SELinux | `+ selinux=0` | boot without SELinux, LSM list |
| T3 | Attempt to weaken the protection | `+ lockdown=none module.sig_enforce=0` | can lockdown/module signatures be removed |
| T4 | Full system, permissive | `hwtest=permissive` | SELinux, services, network, desktop, libvirt/podman |
| T5 | Full system, enforcing | `hwtest=enforcing`, `SELINUX=enforcing` | is the policy ready for enforcing |
| B1 | Build | - | `make rootfs`, `make images`, `make sysimg` |

---

## 5. Run results

### 5.1 Kernel boot

| Metric | T1 baseline | T2 `selinux=0` | T3 weak flags |
|---|---|---|---|
| PASS / FAIL / WARN | **91 / 1 / 0** | **91 / 1 / 0** | **90 / 2 / 0** |
| Kernel | 2.103 s | 2.081 s | 2.078 s |
| initramfs | 2.468 s | 2.473 s | 2.447 s |
| userspace | 3.532 s | 3.392 s | 3.384 s |
| **Total to graphical** | **8.105 s** | **7.946 s** | **7.910 s** |
| LSM | `lockdown,capability,landlock,yama,selinux,bpf` | without `selinux` | with `selinux` |
| lockdown | `integrity` | `integrity` | **`integrity`** (not removed) |
| `modules_disabled` | 1 | 1 | 1 |
| `module.sig_enforce` | Y | Y | **Y** (not removed) |

The only FAIL in T1/T2 is the kernel warning
`RETBleed: WARNING: Spectre v2 mitigation leaves CPU vulnerable...` on the Intel host.
Expected for a bench with `-cpu host` and `spectre_v2=on`; on the AMD laptop it needs
a separate check.

T3 is an important result: the parameters `lockdown=none` and `module.sig_enforce=0` **did not
weaken the protection**. `lockdown` stayed `integrity`, module signatures stayed `Y`,
`modules_disabled=1`, `modprobe`/`insmod`/`rmmod` still get `EPERM`.
So even with a "soft" cmdline slipped in, the kernel does not let the key
restrictions be removed.

### 5.2 What passed in T1 (abridged)

- Kernel and init: `7.3.6-hardened1-1-hardened-custom`, PID 1 = systemd, multi-user active,
  no failed units.
- Lockdown `integrity`, the LSM stack in the right order, `modules_disabled=1`,
  `sig_enforce=Y`, LKRG loaded.
- Kernel without `DEBUG_FS`, `KEXEC`, `KEXEC_FILE`, `MAGIC_SYSRQ`, `DEVMEM`, `KSM`,
  `HIBERNATION`, `SUSPEND`, `IO_URING`.
- Enabled: `MODULE_SIG_FORCE`, `HARDENED_USERCOPY`, `FORTIFY_SOURCE`,
  `STACKPROTECTOR_STRONG`, `STRICT_KERNEL_RWX`, `STRICT_MODULE_RWX`, `RANDOMIZE_BASE`,
  `RANDOMIZE_MEMORY`, `VMAP_STACK`, `PAGE_TABLE_CHECK(_ENFORCED)`, `KSTACK_ERASE`,
  `ZERO_CALL_USED_REGS`, `SCHED_CORE`, `INIT_ON_ALLOC/FREE_DEFAULT_ON`,
  `SHUFFLE_PAGE_ALLOCATOR`, `SLAB_FREELIST_HARDENED/RANDOM`,
  `SECURITY_LOCKDOWN_LSM`, `SECURITY_YAMA`, `SECURITY_LANDLOCK`, `SECURITY_SELINUX`,
  `BPF_UNPRIV_DEFAULT_OFF`, `SECURITY_DMESG_RESTRICT`.
- No `/dev/mem`, `/dev/kmem`, `/dev/port`, `/proc/sysrq-trigger`,
  `/proc/sys/kernel/kexec_load_disabled` (CONFIG_KEXEC off), `/proc/sys/net/ipv6`.
- `kptr_restrict=2`, `dmesg_restrict=1`, `perf_event_paranoid=3`,
  `unprivileged_bpf_disabled=1`, `bpf_jit_harden=2`, `unprivileged_userns_clone=0`,
  `ptrace_scope=2`, `panic_on_oops=1`, `panic=10`, `mmap_min_addr=65536`.
- THP = `madvise`, zswap = `N`, no vsyscall, BTF = 5.37 MB,
  addresses in `/proc/kallsyms` zeroed, `io_uring` only as weak `ni_syscall` stubs.
- `/proc/kcore` is not readable, `debugfs` does not mount, `lockdown` cannot be switched
  by writing to `/sys/kernel/security/lockdown`.
- All 79 values from `/etc/sysctl.d/90-hardarch.conf` matched the runtime.
- LKRG: `profile_validate=3`, `profile_enforce=2`, `block_modules=1`,
  `kint_validate=3`, `pcfi_enforce=1`, `pint_enforce=1`, `msr_validate=0`, all as in
  the policy; dmesg has `LKRG initialized successfully`.
- audit: `enabled=1`, backlog 8192 (the minimal image has no auditd/rules; on the full
  system `enabled=2`, 54 rules).
- zram: 983 MB swap in the minimal image, 2.9 GB in the full one; zswap off.
- Modules: **117 in the tree**, 65 loaded in the minimal image. The README says 124:
  a documentation mismatch.

### 5.3 Full system

| Metric | T4 permissive | T5 enforcing |
|---|---|---|
| PASS / FAIL / WARN | 26 / 1 / 5 | 17 / 3 / 12 |
| SELinux | Permissive, policy `hardarch` | **Enforcing** |
| AVCs per boot | ~201 | ~290 |
| Boot (kernel+initrd+userspace) | 3.739 + 2.566 + 5.090 = **11.395 s** | the boot did not finish |
| NetworkManager | active | **inactive** |
| LightDM / Xorg / XFCE | active / running / running | **activating / none / none** |
| dnscrypt-proxy | active | **inactive** |
| auditd | active, `enabled=2`, 54 rules | active |
| nftables | table `inet hardarch` loaded | loaded |
| Kill switch | **ON** (per `hardarch-status`); egress was not measured in this run | ON |
| Desktop session | `staff_u:staff_r:staff_t` (confirmed by AVCs) | did not start |
| libvirt | `virsh` does not connect: no `/run/libvirt/virtqemud-sock` | same |
| podman | error: static dir `/build/work/rootfs/...` does not match `/var/lib/...` | same |
| Tetragon | `activating`, 59 errors in the journal | `activating` |
| `/usr`, `/boot` | read-write, no separate mount | same |

**Main conclusion on SELinux:** the policy is built and loads, `staff_u`/`staff_t`
work, `setenforce 0/1` switches, `tester` cannot call `setenforce`. But in
enforcing the system loses the network, the login manager and the graphical session: the policy is not
ready for production yet. The current permissive is a forced compromise, not "almost
enforcing".

**Main conclusion on isolation:** libvirt and podman are not functional in the current image.
This means that the advertised Tails/Debian/Ubuntu/Alma in QEMU and the browser in a container
cannot work now, even if the kernel and SELinux allow it.

### 5.4 Build pipeline

| Step | Result |
|---|---|
| `make testimg` | success, 6 GB, kernel + LKRG + hardarch-config 0.3.0 |
| `make images` | success after installing `podman`/`fuse-overlayfs` into the build container |
| `make rootfs` (first run) | **FAIL**: `customize.sh: line 74: syntax error near unexpected token '('` |
| `make rootfs` (after the fix) | **FAIL**: `build-rootfs.sh: line 35: podman: command not found` |
| `make rootfs` (after installing podman) | success: 4.3 GB rootfs, 1.2 GB `rootfs.sfs`, 583 packages |
| `make sysimg` | success, 16 GB |

The two build blockers are not "trifles": on a clean build host `make rootfs` does not
pass without manual steps. The first is fixed by commit `a31096c`, the second is only a
workaround so far (`tools/containers.sh` does not install `podman` and `fuse-overlayfs`,
although `build-rootfs.sh` and `containers/build.sh` use them).

---

## 6. Test catalogue

Below is a set of checks worth running on every release. The column
"Result" is the actual status on 2026-11-28.

### A. Artifacts and build

| ID | Check | Method | Expected | Result |
|---|---|---|---|---|
| A1 | Kernel of the right version | `uname -r` | `*-hardened-custom` | PASS |
| A2 | BTF present | `/sys/kernel/btf/vmlinux` | > 1 MB | PASS (5.37 MB) |
| A3 | Number of modules | `find modules/kernel -name '*.ko*'` | close to the documented one | WARN: 117 vs 124 in the README |
| A4 | Module signing enabled | `/proc/config.gz`, `sig_enforce` | `MODULE_SIG_FORCE=y` | PASS |
| A5 | initramfs builds | `mkinitcpio -P` | no errors | PASS |
| A6 | `rootfs.sfs` builds | `make rootfs` | success | PASS after 2 fixes |
| A7 | ISO builds | `make iso` | success | **N/A: no target** |
| A8 | Installer exists | files/target | success | **N/A: TODO** |
| A9 | Container images | `podman load` | success | PASS (after podman/fuse) |
| A10 | `hardarch-config` matches HEAD | compare the files in the image with git | match | **FAIL: package older than HEAD** |

### B. Boot

| ID | Check | Expected | Result |
|---|---|---|---|
| B1 | Kernel starts | no panic/oops | PASS |
| B2 | initramfs mounts root | `root=LABEL` | PASS |
| B3 | systemd reaches multi-user | active | PASS |
| B4 | graphical.target | active | PASS (permissive) |
| B5 | No failed units | empty | PASS (permissive) |
| B6 | Boot time | < 15 s | PASS: 8.1 s minimal, 11.4 s full |
| B7 | Serial console | works | PASS |
| B8 | Reboot | no degradation | PASS (T4/T5) |

### C. Kernel and hardening

| ID | Check | Expected | Result |
|---|---|---|---|
| C1 | `lockdown=integrity` | integrity | PASS |
| C2 | LSM stack | `landlock,lockdown,yama,integrity,selinux,bpf` (the actual order differs) | PASS |
| C3 | `modules_disabled=1` | 1 | PASS |
| C4 | `module.sig_enforce=1` | Y | PASS |
| C5 | No `DEBUG_FS` | not set | PASS |
| C6 | No `DEVMEM`/`DEVKMEM` | not set | PASS |
| C7 | No `KEXEC`/`KEXEC_FILE` | not set | PASS |
| C8 | No `MAGIC_SYSRQ` | not set | PASS |
| C9 | No `IO_URING` | not set | PASS |
| C10 | No `KSM`, `HIBERNATION`, `SUSPEND` | not set | PASS |
| C11 | `INIT_ON_ALLOC/FREE` | y | PASS |
| C12 | `KSTACK_ERASE`, `ZERO_CALL_USED_REGS` | y | PASS |
| C13 | `PAGE_TABLE_CHECK(_ENFORCED)` | y | PASS |
| C14 | `SLAB_FREELIST_HARDENED/RANDOM` | y | PASS |
| C15 | `VMAP_STACK`, `STRICT_*_RWX` | y | PASS |
| C16 | `RANDOMIZE_BASE/MEMORY` | y | PASS |
| C17 | `SCHED_CORE` | y | PASS |
| C18 | `BPF_UNPRIV_DEFAULT_OFF`, `bpf_jit_harden=2` | y/2 | PASS |
| C19 | `SECURITY_DMESG_RESTRICT` | y | PASS |
| C20 | `RANDSTRUCT_FULL`/`CFI_CLANG` | clang variant only | N/A for GCC |

### D. Attack surface / negative tests

| ID | Check | Expected | Result |
|---|---|---|---|
| D1 | `/dev/mem` | absent | PASS |
| D2 | `/dev/kmem` | absent | PASS |
| D3 | `/dev/port` | absent | PASS |
| D4 | `/proc/sysrq-trigger` | absent | PASS |
| D5 | `kexec_load_disabled` | not available | PASS |
| D6 | `debugfs` | does not mount | PASS |
| D7 | `/proc/kcore` | not readable | PASS |
| D8 | IPv6 | off | PASS |
| D9 | vsyscall | absent | PASS |
| D10 | `kptr_restrict` | 2 | PASS |
| D11 | `dmesg_restrict` | 1 | PASS |
| D12 | `perf_event_paranoid` | 3 | PASS |
| D13 | `unprivileged_userns_clone` | 0 | PASS |
| D14 | `ptrace_scope` | 2 | PASS |
| D15 | `lockdown` cannot be weakened by a write | EPERM | PASS |
| D16 | `modprobe`/`insmod`/`rmmod` | EPERM | PASS |
| D17 | `lockdown=none module.sig_enforce=0` | does not weaken | PASS |

### E. Memory

| ID | Check | Expected | Result |
|---|---|---|---|
| E1 | `mmap_min_addr` | 65536 | PASS |
| E2 | THP | `madvise` | PASS |
| E3 | zswap | off | PASS |
| E4 | zram swap | active | PASS (983 MB / 2.9 GB) |
| E5 | `mmap_rnd_bits` | 32 | PASS |
| E6 | `max_map_count` | 1048576 | PASS |

### F. LKRG

| ID | Check | Expected | Result |
|---|---|---|---|
| F1 | Module loaded | `lkrg` in lsmod | PASS |
| F2 | `profile_validate/enforce` | 3/2 | PASS |
| F3 | `block_modules` | 1 | PASS |
| F4 | `kint_validate/enforce` | 3/2 | PASS |
| F5 | `pcfi/pint` | 2/1, 1/1 | PASS |
| F6 | `msr_validate` | 0 (KVM host) | PASS |
| F7 | Initialisation message | dmesg | PASS |

### G. Modules

| ID | Check | Expected | Result |
|---|---|---|---|
| G1 | `kernel.modules_disabled` | 1 | PASS |
| G2 | `modprobe` of an existing module | EPERM | PASS |
| G3 | `insmod` of a `.ko.zst` file | EPERM | PASS |
| G4 | `rmmod` of a loaded one | EPERM | PASS |
| G5 | SHA-512 signature | config | PASS |
| G6 | Module tree | minimal | PASS (117) |

### H. SELinux

| ID | Check | Expected | Result |
|---|---|---|---|
| H1 | Policy loaded | `hardarch` | PASS |
| H2 | Permissive boot | Permissive | PASS |
| H3 | Enforcing boot | Enforcing | PASS (the mode), but the system does not work |
| H4 | `staff_u` for `tester` | seusers | PASS |
| H5 | Session `staff_r:staff_t` | AVC/ps | PASS (confirmed by AVCs) |
| H6 | `setenforce 0/1` | works | PASS |
| H7 | `tester` cannot `setenforce` | denied | PASS |
| H8 | AVCs in permissive | present, meaningful | PASS: ~201 |
| H9 | AVCs in enforcing | none critical | **FAIL: ~290, network/graphics break** |
| H10 | `dnscrypt-proxy` in enforcing | active | **FAIL: inactive** |
| H11 | NetworkManager in enforcing | active | **FAIL: inactive** |
| H12 | LightDM/Xorg in enforcing | active | **FAIL: activating/none** |

### I. Audit / integrity

| ID | Check | Expected | Result |
|---|---|---|---|
| I1 | auditd active | active | PASS (full) |
| I2 | `enabled=2` (immutable) | 2 | PASS (full) |
| I3 | Number of rules | > 0 | PASS: 54 |
| I4 | AIDE last check | success | PASS |
| I5 | CVE timer | exists/enabled | **FAIL: not in the image (package older than HEAD)** |
| I6 | Honeyfiles | created | **FAIL: the script exists, nothing calls it** |
| I7 | Tetragon | active | **FAIL: namespace/`/var/log/tetragon`** |
| I8 | Alert feed | is written | PASS |

### J. Filesystem

| ID | Check | Expected | Result |
|---|---|---|---|
| J1 | `/usr` read-only | ro | **FAIL: rw (no separate mount)** |
| J2 | `/boot` read-only | ro | **FAIL: rw** |
| J3 | `/tmp` | `nosuid,nodev,noexec` | PASS |
| J4 | `/dev/shm` | `nosuid,nodev,noexec` | PASS |
| J5 | `/proc` | `hidepid=invisible` (in the image's fstab) | PASS |
| J6 | Write to `/usr` | denied | **FAIL: allowed** |

### K. Network

| ID | Check | Expected | Result |
|---|---|---|---|
| K1 | Table `inet hardarch` | present | PASS |
| K2 | Kill switch | ON | PASS |
| K3 | Direct egress | blocked | N/A: not measured in this run |
| K4 | `nftables.service` | active | WARN: inactive by design (oneshot without RemainAfterExit), the table is loaded |
| K5 | dnscrypt-proxy | active | PASS (permissive) |
| K6 | sing-box | active | WARN: inactive without a VPN config |
| K7 | IPv6 | absent | PASS |
| K8 | Listening sockets | minimal | PASS: 0 non-local |

### L. Desktop

| ID | Check | Expected | Result |
|---|---|---|---|
| L1 | LightDM | active | PASS (permissive) |
| L2 | Xorg | running | PASS |
| L3 | XFCE session | running | PASS |
| L4 | Autologin of the test user | works | PASS |
| L5 | Session in `staff_t` | yes | PASS |

### M. Virtualisation and containers

| ID | Check | Expected | Result |
|---|---|---|---|
| M1 | `virtqemud.socket` | active | PASS (unit) |
| M2 | `virsh` connects | yes | **FAIL: no `/run/libvirt/virtqemud-sock`** |
| M3 | Isolated libvirt network | present | **FAIL: no connection** |
| M4 | podman works | yes | **FAIL: static dir mismatch** |
| M5 | sing-box/dnscrypt images | loaded | PASS (load), but the storage is broken |

### N. Performance

| ID | Check | Expected | Result |
|---|---|---|---|
| N1 | Boot minimal | < 15 s | PASS: 8.1 s |
| N2 | Boot full | < 20 s | PASS: 11.4 s |
| N3 | RAM minimal | < 1 GB | PASS: ~314 MB |
| N4 | RAM full | < 4 GB | PASS: ~1.3 GB |
| N5 | `slab_debug=FZ` | not in production | **WARN: debug flag on the cmdline** |

### O. Build

| ID | Check | Expected | Result |
|---|---|---|---|
| O1 | `make testimg` | success | PASS |
| O2 | `make images` | success | PASS (after podman/fuse) |
| O3 | `make rootfs` | success | **FAIL -> PASS after 2 fixes** |
| O4 | `make sysimg` | success | PASS |
| O5 | `make iso` | success | **N/A: no target** |
| O6 | Repeatability | from a clean host | **FAIL: podman/fuse needed by hand** |

---

## 7. Defects found

| ID | Severity | Defect | Evidence | Recommendation |
|---|---|---|---|---|
| P0-1 | Blocker | `customize.sh` does not parse: unquoted `(...)` in two `log` calls | `bash -n`, `make rootfs` fails at line 74 | Fixed in `a31096c`; add `bash -n` to CI |
| P0-2 | Blocker | `build-rootfs.sh` needs `podman`/`fuse-overlayfs`, but `tools/containers.sh` does not install them | `podman: command not found`; `overlay is not supported over overlayfs` | Add the packages and `mount_program` to `containers.sh` |
| P0-3 | Blocker | No ISO and no installer | empty `iso/`, no target, README TODO | Implement an archiso profile and the installer |
| P1-1 | High | Tetragon does not start | `ReadWritePaths=/var/log/tetragon` with the directory missing; 59 errors in the journal | tmpfiles.d `d /var/log/tetragon 0750` or `StateDirectory=tetragon` |
| P1-2 | High | libvirt does not connect | no `/run/libvirt`, tmpfiles creates only `/var/lib/libvirt/qemu` | Add `d /run/libvirt 0755 root root -` or `RuntimeDirectory=libvirt` |
| P1-3 | High | Enforcing breaks the network and graphics | NetworkManager inactive, LightDM activating, no Xorg, 290 AVCs | Finish the policy, enable enforcing by default |
| P1-4 | High | `/usr` and `/boot` are not read-only | both `rw`, no separate mount | Implement the ro bind in the installer/early boot, not only in pacman hooks |
| P1-5 | High | Honeyfiles are not created | the script exists, nothing calls it | Call it from user creation/the installer |
| P1-6 | High | podman storage broken after the rootfs move | static dir `/build/work/rootfs/...` | Build with `--root /var/lib/containers/storage` or `podman system reset` on first boot |
| P2-1 | Medium | `hardarch-config` in the rootfs is older than HEAD | no cve-timer/honeyfiles/panic | `make rootfs` must depend on `make config-pkg` |
| P2-2 | Medium | README: 124 modules, actually 117 | counting `.ko` | Update the documentation |
| P2-3 | Medium | `slab_debug=FZ`, `kfence.sample_interval=100` on the production cmdline | cmdline | Remove or gate behind a debug mode |
| P2-4 | Low | `page_alloc.shuffle=1` duplicated | test runner + cmdline | Remove the duplicate |
| P2-5 | Low | `nftables.service` inactive | oneshot without `RemainAfterExit` | Add `RemainAfterExit=yes` for monitoring |
| P2-6 | Low | Many UNSAFE units | `systemd-analyze security` | Tighten the sandboxing |
| P3-1 | Info | RETBleed warning on the Intel test bench | dmesg | Check on the target AMD machine |
| P3-2 | Info | `kvm_amd` does not load on Intel | dmesg | Expected for the test bench |
| P3-3 | Info | the probe gave a false negative on the session context | the AVCs show `staff_t` | Fix the probe (read `/proc/pid/attr/current`) |

---

## 8. Comparison with other distributions

| Criterion | Arch default | Ubuntu LTS | Fedora | Kicksecure | Qubes | hardarch |
|---|---|---|---|---|---|---|
| Kernel attack surface | huge | large | large | medium | medium | **minimal** |
| Module signatures | no | partly | yes | yes | yes | **yes, forced** |
| Module loading locked | no | no | no | no | no | **yes, after boot** |
| No io_uring/kexec/sysrq/devmem | no | no | no | partly | partly | **yes** |
| MAC | AppArmor (optional) | AppArmor | SELinux enforcing | AppArmor | SELinux | SELinux **permissive** |
| LKRG | no | no | no | optional | no | **yes, enforce** |
| Verified boot | no | Secure Boot | Secure Boot | optional | yes | **no (Legacy BIOS)** |
| Application isolation | weak | weak | medium | medium | **strong (VMs)** | weak (container) |
| Out-of-the-box readiness | high | high | high | high | medium | **low (WIP)** |

Score per layer:

- **Kernel and attack surface: 9/10.** Stronger than Arch/Ubuntu/Fedora and arguably
  more aggressive than Kicksecure. 117 modules, whole subsystems absent, module lockdown,
  SHA-512 signatures, KSTACK_ERASE, PAGE_TABLE_CHECK, INIT_ON_FREE: the level of
  specialised hardened kernels.
- **MAC: 4/10 now, potential 8/10.** The policy and `staff_u` exist, but permissive, and
  enforcing breaks the network and login. For now it is a "blank", not a working barrier.
- **Integrity and monitoring: 4-6/10.** LKRG is strong, auditd/AIDE work, but Tetragon
  is broken, the alerts are local, and the AIDE baseline lives on the same USB stick.
- **Isolation: 3/10 now.** libvirt and podman do not work; the browser in a container shares
  the kernel with the host. Qubes is very far away here.
- **Boot integrity: 5/10.** LUKS2 with a detached header and argon2id is good, but
  an open `/boot` on USB, Legacy BIOS and no GRUB password mean that an evil maid
  can swap the kernel/initramfs. AIDE notices it after the fact, if the baseline was not swapped too.
- **Readiness: 4/10.** No ISO, installer or LUKS layout; the build needs manual
  fixes; part of the advertised features is missing from the image.

**Bottom line:** as a **research hardening prototype**: very decent, clearly above
ordinary distributions in kernel protection. As a **finished product for a daily laptop**:
not yet: several key layers (MAC, monitoring, isolation, verified boot) are not
in a working state, and the build pipeline does not reproduce from a clean host.

---

## 9. How to reproduce

```sh
# 1. Build
cd /opt/arch-linux
make containers          # needs podman + fuse-overlayfs in the container
make sources             # kernel sources
make kernel              # kernel (VARIANT=gcc|clang)
make lkrg
make config-pkg          # IMPORTANT: rebuild hardarch-config before the rootfs
make repo
make images
make rootfs
make sysimg MODE=permissive

# 2. Minimal kernel tests
make testimg
# install the probe into test-<variant>.img and boot:
#   qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 2048 \
#     -kernel vm/vmlinuz-gcc -initrd vm/initramfs-gcc.img \
#     -append "root=LABEL=testroot rw console=ttyS0 hwtest=baseline $(cat overlay/rootfs/usr/lib/hardarch/cmdline)" \
#     -drive file=vm/test-gcc.img,if=none,id=d0,format=raw -device nvme,drive=d0 -nographic

# 3. Full system
#    timer probe-sysimg (OnBootSec=45s) -> ttyS0 + /var/log/probe.log
#    for enforcing: sed -i 's/^SELINUX=.*/SELINUX=enforcing/' /etc/selinux/config
```

Acceptance criteria for the next runs:

1. T1-T3: `FAIL=0` (except documented test bench artifacts), `PASS >= 90`.
2. T4: all core services active, the desktop works, `virsh` and `podman` answer.
3. T5: enforcing without losing the network/graphics, only expected AVCs.
4. Build: `make rootfs` and `make images` from a clean host without manual steps.
5. `make iso` and an install test in QEMU exist.

---

## 10. Appendix: kernel-hardening-checker

Run on `kconfig/generated/final-gcc.config` + the production cmdline:

```
OK   : 272
FAIL : 54
```

Not all 54 FAILs are defects. Categories:

- **Deliberate trade-offs:** `lockdown=integrity` instead of confidentiality,
  `SECURITY_SELINUX_DEVELOP/BOOTPARAM=y`, `MODULES=y`, `VT/FB=y` (TTY/graphics needed),
  `USER_NS/BPF_SYSCALL/FTRACE/KPROBES=y` (podman, Tetragon, debugging).
- **Clang variant only:** `RANDSTRUCT_FULL`, `CFI_CLANG`, `LTO_CLANG`.
- **Hardware/platform:** `INTEL_IOMMU*`, `HW_RANDOM_TPM`, `X86_INTEL_TSX_MODE_OFF`:
  not applicable to the AMD laptop.
- **Checker noise:** `mitigations=auto` vs `auto,nosmt`, `nosmt`, `nomodule`: a deliberate
  choice (SMT kept, modules needed until the late lockdown).
- **Real candidates:** `CONFIG_WERROR`, `STATIC_USERMODEHELPER`,
  `RANDOM_KMALLOC_CACHES`, `UBSAN_TRAP`, `TRIM_UNUSED_KSYMS` (the last one is incompatible with
  LKRG).

These are worth going through one by one and either accepting with a comment or enabling.

---

## 11. What to do next (priority)

1. **P0:** fix `tools/containers.sh` (podman + fuse-overlayfs + storage.conf),
   so that `make rootfs`/`make images` run from a clean host.
2. **P0:** `make rootfs` must depend on `make config-pkg`, otherwise the image lags behind
   HEAD (already caught: no CVE timer and no honeyfiles).
3. **P1:** Tetragon: create `/var/log/tetragon` through tmpfiles; libvirt: create
   `/run/libvirt`.
4. **P1:** bring SELinux to enforcing: work through the 290 AVCs, fix
   NetworkManager/dnscrypt/LightDM.
5. **P1:** implement the ro bind of `/usr` and `/boot` early at boot, not only in
   pacman hooks.
6. **P1:** fix the podman storage after the rootfs move.
7. **P2:** ISO + installer + LUKS + a boot check in QEMU (Legacy and UEFI).
8. **P2:** verified boot / signed kernel and initramfs, or honestly record the residual
   evil maid risk in the threat model.
9. **P2:** remove `slab_debug=FZ`/`kfence` from the production cmdline or move them to debug.
10. **P3:** update the README (117 modules), add `bash -n` and `make test` to CI.
