# OpenPaX series for hardarch (linux-hardened 7.3.6.hardened1, GCC 16.2.1), 2026-12-07

Legend: **[V]** verified on the build host (code read, compile, apply test); **[I]** inferred, not tested; nothing was booted or installed.

## 1. Base and series

- Base: the patched tree used for the release build (`pkgbuilds/linux-hardened-custom/src/linux-7.3.6`, copied, never modified in place), committed as `base7.3.6`.
- Source of the patches: edera-dev/linux, branch `edera/mainline` (tip 0da2d868b3, 7.3.0 base), 34 OpenPaX commits.
- Result: **29 patches** (0001-0029), applied with `git am` on the base without fuzz, authorship (Ariadne Conill, Daniel Micay, Alex Zenla as in the originals) and Signed-off-by kept. [V: fresh worktree on the base, `git am` of all 29, resulting tree identical to the build tree]
- Refreshed (were fuzz 2): `fs/xattr.c`+`include/linux/xattr.h` (new 0002), kernel-parameters doc (0007), `kernel/sysctl.c` (0009). The refreshed hunks only moved (offsets 55/39/50 lines); content unchanged.
- Diffstat: 15 files, +533/-3 (fault.c +246, Kconfig.openpax +95, binfmt_elf.c +88).

### Dropped (verified by reading our tree, not by title)
| Original | Subject | Reason [V] |
|---|---|---|
| 0023 | arm64 stack entropy from mmap entropy | `arch/arm64/include/asm/elf.h` already has `STACK_RND_MASK` from `mmap_rnd_bits`; arm64 is also not built |
| 0024 | x86 stack entropy from mmap entropy | `arch/x86/include/asm/elf.h` lines 316-331 already use `mmap_rnd_bits` / `mmap_rnd_compat_bits` |
| 0025 | brk randomization + unaligned min_brk | `arch_randomize_brk()` in `arch/x86/kernel/process.c` and `mm/util.c` already `mm->brk + get_random_long() % SZ_1G + PAGE_SIZE`; the `min_brk` hunk is already in `mm/mmap.c` |
| 0026 | randomize argument block | `mm/vma_exec.c` already has the identical `*top_mem_p ^= get_random_u32() & ~PAGE_MASK` and the `<linux/random.h>` include (so it is not "probably redundant", it is the same code) |
| 0027 | max mmap rnd entropy default | `arch/Kconfig` already `default ARCH_MMAP_RND_BITS_MAX` / `_COMPAT_BITS_MAX`; release config has `CONFIG_ARCH_MMAP_RND_BITS=32` |

Not dropped but note: 0010-0012/0015 make ASLR per binary (RANDMMAP flag); `r` on a binary switches ASLR off for it.

## 2. Behaviour (from the code) [V]

Flags live in `mm->pax_flags`, set in `load_elf_binary()` right after `begin_new_exec()` (so on the new mm, before any segment is mapped), copied by fork (`memcpy` in `dup_mm`), shared by threads. Only **ELF** executions set them. Scripts get the flags of the interpreter ELF (`bprm->file`); running `ld.so prog` uses the flags of `ld.so`, not of `prog`.

Default (no xattr, `pax_softmode=0`, which is the in-kernel default): **enforced for every ELF binary**: PAGEEXEC (forces non-exec stack even if PT_GNU_STACK says RWE and clears READ_IMPLIES_EXEC), MPROTECT, and RANDMMAP when `randomize_va_space != 0`. EMUTRAMP off.

MPROTECT = the mainline MDWE check (`map_deny_write_exec()` in `mm/vma.h`, used by mmap, mprotect, mremap paths) forced on for the mm: no PROT_WRITE|PROT_EXEC mapping, no RW->RX and no X->RW transition. brk area never gets exec (`do_brk_flags`, patch 0027; it strips instead of failing). The ELF loader runs with MPROTECT already on, so a binary with a RWX PT_LOAD fails to start.

xattr `user.pax.flags` of the executed file (max 5 bytes, letters `p e m r s` disable, `P E M R S` enable, e.g. `m`):
- missing, or longer than 5 bytes: defaults apply (fail-safe in enforcing mode, fail-open in soft mode).
- unknown letter: **exec fails with -EINVAL after the point of no return, so the process is killed** [V by code]. A typo breaks the binary; the apply script must validate.
- Anyone who may write the file can set the xattr (`user.*` rule: owner needs write permission). Root-owned `/usr` binaries: only root. So flags on user-writable files are not a trust boundary; /home and /tmp are noexec anyway.

Softmode (`OPENPAX_SOFTMODE=y`): `pax_softmode=1` on the command line or `kernel.pax.softmode=1` (sysctl, mode 0600, root, changeable at run time) -> PAGEEXEC and MPROTECT are not set by default; they apply only to binaries flagged `P`/`M`. Affects only new execs. EMUTRAMP is independent of softmode.

## 3. Decision: Kconfig, defaults, knobs

Release proposal (config lines added to `final-gcc.config`):
```
CONFIG_OPENPAX=y
CONFIG_OPENPAX_SOFTMODE=y        # pilot build; set to n for the enforcing release (removes cmdline + sysctl switch)
CONFIG_OPENPAX_XATTR_PAX_FLAGS=y # without it every program is always enforced, no exceptions possible
CONFIG_OPENPAX_MPROTECT=y
# CONFIG_OPENPAX_EMUTRAMP is not set   (OPENPAX_EMUTRAMP_DEFAULT then disappears)
```
Reasons: no ELF in `/usr/{bin,sbin,lib,libexec}` has an executable PT_GNU_STACK or RWX LOAD [V: scan of the RC4 rootfs], so trampoline emulation is not needed; leaving it out removes about 250 lines of #PF code and a "load two registers and jump from non-exec memory" gadget. With EMUTRAMP off, PAGEEXEC still forces non-exec stacks for every binary. Enabling EMUTRAMP later is a config change plus `E` flags (only for the binaries that need it, never `_DEFAULT`).

Knobs: Kconfig `OPENPAX`, `_SOFTMODE`, `_XATTR_PAX_FLAGS`, `_MPROTECT`, `_EMUTRAMP`, `_EMUTRAMP_DEFAULT`; cmdline `pax_softmode=0|1`; sysctl `kernel.pax.softmode`; per binary `user.pax.flags`; visible in `/proc/PID/status` as `PaX: PeMRs` style line (upper case = on). Existing: `kernel.randomize_va_space` (RANDMMAP follows it), prctl MDWE.

Security notes for the sysctl: with SOFTMODE=y root can switch enforcement off at run time. Add `kernel.pax.softmode` to Tetragon `64-lib-tamper-writes` and to the sysctl lock plan; the enforcing release should have SOFTMODE=n. [I]

## 4. Compile results [V]
- Config: `kconfig/generated/final-gcc.config` copied to the scratch tree, the five OpenPaX lines appended, `make olddefconfig` run in `hardarch-builder`; `diff` against the release config shows only those lines; all five survived (`CONFIG_OPENPAX=y`, `_SOFTMODE=y`, `_XATTR_PAX_FLAGS=y`, `_MPROTECT=y`, EMUTRAMP not set). [V]
- Touched objects, `make -j5` in the container: `fs/binfmt_elf.o fs/xattr.o fs/proc/array.o init/main.o kernel/sysctl.o mm/vma.o mm/mprotect.o mm/mmap.o mm/mremap.o arch/x86/mm/fault.o`: EXIT=0, no warnings. [V]
- Full `make -j5 vmlinux` (nohup, log `/srv/hardarch/kernel-hybrid/openpax/full.log`): **EXIT=0**, vmlinux 391885416 bytes, symbols `pax_getxattr` and `pax_softmode` present. Only warning: `modpost: Found 6825 writable function pointers` (not from our code). [V]
- Not compiled: the variant with `OPENPAX_EMUTRAMP=y` (the fault.c emulator is therefore not exercised by this build), modules, bzImage, any other arch. Not booted. [I for runtime]
- Note: mm_types.h changed, so the whole kernel was rebuilt; the resulting vmlinux is a scratch build, not a release artifact.

## 5. Exceptions in our image (RC4 rootfs scan) 
Scan of `/srv/hardarch/rc4/work/rootfs-hardarch/usr` [V = file facts, I = behaviour not run]:

- [V] No ELF with RWX PT_LOAD and none with an executable PT_GNU_STACK in bin, sbin, libexec, lib.
- [V] Go binaries (`podman`, `podman-remote`, `podmansh`, `tetragon`, `tetra`, `checksec`, `captree`, plus the Go containers sing-box, dnscrypt-proxy, loki, prometheus, grafana, alloy, node-exporter): the Go runtime does not create W+X mappings [I]. No flag.
- [V] Direct libLLVM users with a JIT/execution engine: `lli`, `llvm-jitlink`, `llvm-rtdyld`, `clang-repl`, `llubi`. Root-only dev tools (0700 per THREAT-MODEL): leave unflagged (fail closed). `bpftrace` links libLLVM but only emits BPF bytecode [I]: no flag.
- [V] Mesa (`libgallium-26.3.1`, `swrast_dri`, `kms_swrast_dri`, `radeonsi_dri`; llvmpipe needs libLLVM-23): loaded by `Xephyr` (libGL), `Xorg` (glamoregl -> libgbm), `qemu` `ui-opengl.so` (libgbm), `qv4l2`, `tiffgt`. llvmpipe JIT is W^X-toggling, breaks under MPROTECT. It is already denied by SELinux (`xserver_t`, `staff_t`; KI-RC3-003 softpipe fallback), so MPROTECT changes nothing. No flag; if SELinux later allows execmem for `xserver_t`, `Xorg` and `Xephyr` need `m`.
- [V] PCRE2 JIT direct users: `grep`, `pcre2grep`, `pcre2test`, `less`, `aide`, `sefcontext_compile`, `xfce4-terminal` (vte); indirect via GLib `g_regex` in all GTK tools. sljit/PCRE2 callers handle JIT allocation failure by falling back to the interpreter (aide is already documented to do so under SELinux) [I]. No flag; test list below. Suricata (container) uses PCRE2 JIT too [I].
- [V] libffi: only `gi-compile-repository` links it; Python `ctypes` loads it. libffi 3.4+ closures use a file/memfd double mapping (RW view and RX view are different VMAs), which MDWE allows [I]. No flag; test `python -c` ctypes callback.
- [V] `liborc`: only `orcc`, `orc-bugreport` (dev tools). No flag.
- Python 3.14 JIT is experimental and off in the Arch build [I]; perl, lua: no JIT.

Flags proposed (`m` = MPROTECT off for this binary):

| Binary | Flag | Why | Certainty |
|---|---|---|---|
| LibreWolf main + content-process binary inside image `hardarch-librewolf` (path to be read from the image, typically `/usr/lib/librewolf/librewolf`, `plugin-container`) | `m` | SpiderMonkey/Baseline/Ion JIT toggles RW->RX | I (certain in principle). Alternative without flag: `javascript.options.baselinejit/ion/wasm=false` in the profile prefs, at a large speed cost |
| `/usr/bin/qemu-system-x86_64` | none while guests use KVM; `m` if any VM runs with TCG (also `-accel tcg`) | TCG code buffer is writable+executable | I; test a KVM guest and a TCG guest |
| everything else on the host | none | see above | I |

Consequence: the list is very short; the test pass at boot (below) must confirm that nothing else is hit. Important side effect for containers: pax flags come from the **executed file**, so container processes are only protected if their image binaries are enforced (default) or flagged `M` in softmode. `container_t` has unconditional execmem/execstack in SELinux, so enforcement mode is where MPROTECT adds most value.


## 6. Rollout, flag management, AIDE
### Recommendation
**Target: enforcing (softmode off) with the two-line exception list above.** **First rollout: do not go straight to enforcement.**
1. RC5 (kernel with OPENPAX=y, SOFTMODE=y): add `pax_softmode=1` to the cmdline (`/usr/lib/hardarch/cmdline`). Behaviour equals today except `M` flags. Flag with `M` only where SELinux leaves the door open and JIT is not expected: `libvirtd`, `virtqemud`, and (KVM-only) `qemu-system-x86_64` (`virtd_t` has unconditional execmem), plus the main binaries of the infra containers that are Go (sing-box, dnscrypt-proxy, loki, prometheus, grafana, alloy, node-exporter) baked into the image layers at image build time. LibreWolf stays unflagged in softmode (no `m` needed).
2. In the QEMU rig: run the full check with `pax_softmode=0` (enforcing) on a throw-away image, fix the exception list from real failures, then ship RC6 with SOFTMODE=n, no cmdline, no sysctl. Reason: MDWE/MPROTECT denials are **silent** (EPERM, no audit, no printk) [V by code: `map_deny_write_exec()` has no logging], so learning mode does not exist; failures show only as crashes or fallbacks. Optional follow-up patch: a ratelimited `pr_notice` in `map_deny_write_exec()` printing comm and flags (not written; not part of the upstream series).
3. Treat a user-visible failure in Xorg/XFCE/terminal as release blocker for enforcement; the fallback is softmode kernel + `M` flags.

### Managing flags in the build (proposal, nothing changed in the repo)
- `overlay/rootfs/usr/lib/hardarch/pax-flags.list`: lines `FLAGS /absolute/path` (comments allowed). Two sections: host binaries and `image:<name> path` for container images.
- `overlay/rootfs/usr/lib/hardarch/pax-apply`: bash, root only; validates flags against `^[pemrsPEMRS]{1,5}$` (an unknown letter makes exec fail, see section 2), refuses symlinks (resolve with `realpath`), `setfattr -n user.pax.flags -v FLAGS file`, idempotent, warns on missing files, `--check` compares with `getfattr` and exits non-zero on drift. Add `attr` to `packages/base.txt` (the rootfs already has `setfattr`/`getfattr`).
- Image build: call `pax-apply` in `rootfs/build-rootfs.sh` before `mksquashfs ... -xattrs` (already used for the rootfs, `containers.sfs`, live layer, and `unsquashfs -xattrs` in the installer, so `user.*` survives [V from the scripts; round trip not tested]). `/usr` is read-only at runtime, so flags cannot be set later without the sys-rw hook.
- Container images: set the flag in the image build (`setfattr` in a build stage, or on the extracted rootfs before `podman import`), then check that the layer keeps `SCHILY.xattr` records and that overlayfs on the target kernel passes `user.pax.flags` (OVERLAY_FS=m; not tested) [I].
- pacman hook `overlay/rootfs/usr/share/libalpm/hooks/91-hardarch-pax.hook` (PostTransaction, Type=Path, Target = the listed paths) running `pax-apply`; it sorts after `00-hardarch-sys-rw.hook` (PreTransaction, /usr rw) and before `zz-hardarch-sys-ro.hook`. A package upgrade replaces the file and drops the xattr, so the hook is mandatory; between unpack and hook a new binary runs unflagged (enforced), which is fail-safe. In softmode it would be fail-open for `M` flags (short window).
- AIDE (`/etc/aide.conf`): `Bin = ...+xattrs+...` already covers `/usr` and `/boot` [V], so a changed `user.pax.flags` shows up as a changed attribute; the DB must be regenerated after `pax-apply` (`hardarch-aide-update`). Not covered: `/opt` and the container store under `/var/lib/containers` (flags in images are only checked at image build time; add a `pax-apply --check` step to `images-load` or the fullcheck). The list file lives in `/usr` and is hashed.
- SELinux: the administrator domain must be allowed `setattr`/`relabel`-free `setxattr` on `bin_t` (check with `sesearch`, not done); `restorecon` does not touch `user.*`.
- Tetragon: policy on `security_inode_setxattr` for `user.pax.flags` outside `pax-apply`; add `kernel.pax.softmode` to `64-lib-tamper-writes` while SOFTMODE=y [I, hook availability not checked].

### What must be tested at boot
1. `grep PaX /proc/self/status` (and PID 1, Xorg, a container process): enforcing -> `PaX: PeMRs` (upper case P, M, R; E stays e). `pax_softmode=1` -> `pemRs` for unflagged, `PeMRs` for `M`-flagged. `cat /proc/sys/kernel/pax/softmode`.
2. C test: `mmap(RWX)` -> EPERM; `mmap(RW)` then `mprotect(RX)` -> EPERM; `mprotect(RX)` of an RX file mapping then `PROT_WRITE` -> EPERM; `brk` grow works and `/proc/PID/maps` shows no `x` on `[heap]`; same binary with `user.pax.flags=m` succeeds; with `pax_softmode=1` unflagged succeeds; bad flag letter -> exec killed (expect, then fix).
3. Boot to XFCE; Xorg+Xephyr with glamor (softpipe fallback unchanged), xfce4-terminal (vte regex), `grep -P`, `less` search, `aide --check`, python ctypes callback, `gi-compile-repository`.
4. `virsh` guest with KVM; guest with TCG (decides the qemu flag); swtpm.
5. All containers start (`images-load`); LibreWolf with and without `m` (expect failure of JIT without it; with `m` page load and a JS benchmark); Suricata PCRE2 JIT warning.
6. Tetragon, LKRG (`mm_struct` grows by one `unsigned long`; LKRG compiled from the same tree, runtime behaviour untested), podman build with xattr layer round trip, installer `unsquashfs -xattrs` keeps the flag, AIDE reports a flag change.
7. `pax_softmode=1` then `echo 0 > /proc/sys/kernel/pax/softmode` -> new execs enforced.

### Defects found (not fixed)
- MDWE/MPROTECT denials leave no trace (no audit, no printk): breakages are hard to find; see optional logging patch above.
- Upstream behaviour worth knowing: an unknown letter in `user.pax.flags` kills the process at exec (after the point of no return) instead of ignoring the attribute.


## Files
`0001-...0029-*.patch`: apply in order on the patched linux-7.3.6 tree with `git am` (no fuzz). Build scratch: `/srv/hardarch/kernel-hybrid/openpax/` (tree = branch `port`, `full.log`, `objs1.log`, `final-gcc.config`). The old `pax/` scratch tree was moved to `openpax/tree` (the `pax/` dir keeps the 34 original patches and the Edera clone).
