# Clang build: review and check

Date: **2026-11-28**  
Artifacts: `vmlinuz-clang`, `initramfs-clang.img`, `test-clang.img` (11:12)  
Code at build time: `6078581`; HEAD at review time: `11986be` (13:42)  
Method: QEMU/KVM + probe, comparison with the GCC build

---

## 1. Summary

The Clang variant **works** and gives stronger mitigations than GCC:
`kCFI`, `RANDSTRUCT_FULL`, ThinLTO, BTF. The kernel boots, LKRG works, CFI
does not fire on the stock modules. But:

- the clang artifacts were built **before** the current HEAD (13:42) and lack the latest
  cmdline/sysctl/wallpaper fixes;
- `MODVERSIONS` + `RANDSTRUCT` make the module ABI incompatible with GCC: all
  out-of-tree modules must be rebuilt;
- the clang build has no `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` (it is a GCC plugin), so
  `extra_latent_entropy` on the cmdline most likely has no effect;
- `unprivileged_userns_clone=1` is a deliberate rootfs change for GTK/glycin;
  with SELinux **permissive** this removes the kernel barrier with no MAC compensation.

---

## 2. Build

| Parameter | Value |
|---|---|
| Compiler | clang 23.1.5, ld.lld 23.1.5 |
| Optimisation | `CONFIG_LTO_CLANG_THIN=y` |
| CFI | `CONFIG_CFI=y`, `CONFIG_CFI_PERMISSIVE` not set, `CONFIG_FINEIBT=y` |
| RANDSTRUCT | `CONFIG_RANDSTRUCT_FULL=y` |
| BTF | `CONFIG_DEBUG_INFO_BTF=y` |
| MODVERSIONS | `CONFIG_MODVERSIONS=y` (the GCC build has none) |
| Warnings | `0 warning:` in `kernel-build-clang.log` |
| RANDSTRUCT seed | `scripts/basic/randstruct.seed`, 65 bytes, sha256 `f342c16a…`; not stored in git |
| Kernel package | 21 880 125 B (GCC: 22 078 484 B) |
| `vmlinuz` | 13 595 136 B (GCC: 14 070 272 B) |
| initramfs | 21 182 009 B (GCC: 22 061 563 B) |

LKRG had to be fixed for kCFI (commit `817f0fa`): LKRG's release Makefile dropped
`-fpatchable-function-entry`, and with CALL_PADDING/FineIBT this flag defines the layout
of the kCFI preamble. Without it there was a panic:

```
CFI failure at do_one_initcall (target: init_module [lkrg])
```

After the fix LKRG builds with the flag and loads.

---

## 3. Runtime check

Probe on `test-clang.img`:

| Check | Result |
|---|---|
| Kernel | `7.3.6-hardened1-1-hardened-custom`, clang 23.1.5 |
| Boot | 2.078 s kernel + 2.209 s initrd + 3.151 s userspace = **7.439 s** |
| Lockdown | `[integrity]` |
| LSM | `lockdown,capability,landlock,yama,selinux,bpf` |
| `modules_disabled` | 1 |
| `module.sig_enforce` | Y |
| CFI | `SMP alternatives: CFI: Using rehashed retpoline kCFI` |
| RANDSTRUCT | taint `135168` = OOT + RANDSTRUCT |
| BTF | 5 379 061 B (GCC: 5 366 326 B) |
| Modules | 65 loaded / 117 in the tree |
| LKRG | loaded, pCFI enforce=1; vermagic: `… SMP preempt mod_unload modversions RANDSTRUCT_ca12ee9b…` |
| CFI failure | none |
| Probe | **90 PASS / 2 FAIL / 0 WARN** |

The two FAILs:

1. `unprivileged_userns_clone expected=[0] actual=[1]`: the probe expectation is outdated;
   in the new rootfs the value is deliberately 1 (see below).
2. `RETBleed: WARNING`: an artifact of the Intel test host (same as with GCC).

All other checks (lockdown, LSM, modules, sysctl, LKRG, audit, BTF,
`/dev/mem`, kexec, sysrq, debugfs, io_uring etc.) PASS.

---

## 4. GCC vs Clang

| | GCC | Clang |
|---|---|---|
| Compiler | GCC 16.2.1 | clang 23.1.5 |
| CFI | none | **kCFI + FineIBT** |
| RANDSTRUCT | none | **FULL** |
| LTO | none | **ThinLTO** |
| MODVERSIONS | no | **yes** |
| BTF | 5 366 326 B | 5 379 061 B |
| Taint | 4096 (OOT) | 135168 (OOT + RANDSTRUCT) |
| Probe | 91/1/0 | 90/2/0 (2 expected) |
| Boot | 7.976 s | 7.439 s |
| Package | 22.08 MB | 21.88 MB |

Compare the boot times with care: the GCC image is older (rootfs 0.3.0),
the Clang image newer (0.5.0), so the initrd/userspace difference is not only the
compiler. The kernel time is practically the same (2.09 vs 2.08 s).

`kernel-hardening-checker` on the production cmdline: **271 OK / 55 FAIL for both**.
The differences in the FAILs are mostly limits of the checker:

- GCC: FAIL on `RANDSTRUCT_FULL`, `CFI_CLANG` (GCC has neither).
- Clang: FAIL on `CONFIG_GCC_PLUGIN_LATENT_ENTROPY` (a GCC plugin) and
  `CFI_CLANG`/`CFI_PERMISSIVE`: the checker does not know yet that in 7.x the symbol
  is called `CONFIG_CFI` and `CFI_CLANG` is transitional. CFI is in fact enabled.

---

## 5. Problems and risks

### 5.1 The Clang artifacts are older than HEAD

Build at 11:12, HEAD is `11986be` at 13:42. Since then:

- `4995c36`: the built-in `CONFIG_CMDLINE` removed, the cmdline file is the only source;
- `70a45b2`: sysctls removed for `sysrq`/`core_uses_pid`, which the kernel does not have;
- `70953f2`: Arc-Dark wallpaper for the real monitor names;
- `2ebf9c4`: toolchain selftest.

These changes are not in the checked clang image. A release needs the
kernel/LKRG/image rebuilt from the current HEAD.

### 5.2 Module incompatibility

`MODVERSIONS=y` + `RANDSTRUCT_FULL` + kCFI mean:

- GCC modules will not load (vermagic/ABI/CFI);
- LKRG must be built with the same LLVM and the same seed (the pipeline does this);
- any third-party module (VirtualBox, NVIDIA, DKMS) needs a CFI-compatible
  build and a rebuild for every kernel/RANDSTRUCT seed.

This is a deliberate price; it has to be documented and checked in CI.

### 5.3 Loss of latent entropy

The clang build has no `CONFIG_GCC_PLUGIN_LATENT_ENTROPY`; `extra_latent_entropy`
stays on the cmdline, but the plugin's effect is gone. Options: drop the parameter for clang
or find/make a clang equivalent.

### 5.4 `page_alloc.shuffle=1` is missing from the production cmdline

`overlay/rootfs/usr/lib/hardarch/cmdline` does not have this parameter; it is added by
`test/run-test.sh` (`pti=on page_alloc.shuffle=1`). So the test checks something other than
what production really boots. Either add the parameter to the cmdline
or remove it from the test.

### 5.5 `cfi=kcfi` is not set explicitly

`CONFIG_CFI_AUTO_DEFAULT=y`, and CFI is in fact enabled (dmesg). The checker still
expects `cfi=kcfi` on the cmdline. An explicit parameter would make the state obvious and remove
the checker FAIL; check that it does not conflict with `auto`.

### 5.6 `unprivileged_userns_clone=1` + SELinux permissive

Commit `11ec685` enabled userns because GTK/glycin runs every
icon loader through bubblewrap; with 0 the XFCE panel crashed. The idea: "the kernel
allows, SELinux decides"; the policy allows userns only to
`*_bubblewrap_t`, podman/crun and systemd.

But in the checked sysimg SELinux is **Permissive**, and the Tetragon policy
`hardarch-userns` is `monitor_only`. So the kernel barrier is gone and the MAC barrier
is effectively absent. This is a deliberate trade-off for the GUI, but it must be closed by an
enforcing policy before the release; otherwise any process can create user namespaces.

On the plus side, the GUI really is fixed: in the 10:38 report `xfce4-panel` runs,
the screenshot shows the panel, the Applications menu, the clock and the tray (see
`reports/20261128T103840Z-sysimg-screen-85.ppm`).

---

## 6. Conclusion

The Clang variant is worth making the default **after** a rebuild from the current HEAD and
fixed rules for modules. It gives real kCFI/RANDSTRUCT/ThinLTO, not
just flags in the config: CFI is active, RANDSTRUCT shows in the taint and in LKRG's vermagic,
the BTF differs from GCC. The price is a more complex build and module incompatibility,
but for a hardened build this is justified.

Before the release:

1. Rebuild kernel+LKRG+testimg from HEAD `11986be`.
2. Add `page_alloc.shuffle=1` (and, optionally, `cfi=kcfi`) to the production cmdline.
3. Decide what happens to `extra_latent_entropy` for clang.
4. Update the probe: expect `unprivileged_userns_clone` = 1 (with the SELinux caveat).
5. Bring SELinux to enforcing and check the `hardarch-userns` policy in
   deny mode, not monitor_only.
6. Document: third-party modules only with a CFI/RANDSTRUCT-compatible
   build.
