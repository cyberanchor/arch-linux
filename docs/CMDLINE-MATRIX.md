# Kernel parameter matrix: results and boot log analysis

Date: **2026-11-28**  
Image: `test-gcc.img` (minimal system, kernel `7.3.6-hardened1-1-hardened-custom`)  
Method: QEMU/KVM, `-snapshot`, serial console, probe on a timer, 16 cmdline variants

---

## 1. Why

Check which kernel parameters are really accepted, which of them work, which are
ignored, and how this changes the protection. Separately, find parameters that
look "available" but are actually removed from the kernel or overridden by
compile-time settings.

---

## 2. Method

- Base: the production cmdline from `overlay/rootfs/usr/lib/hardarch/cmdline` plus
  `root=LABEL=testroot rw console=ttyS0`.
- Every variant is a separate boot with `-snapshot` (the disk does not change),
  `-display none`, `-serial file:logs/cmd-<variant>.log`.
- The probe is started by a systemd timer (`OnBootSec=25s`), checks the runtime state,
  prints `PROBE|...` to `ttyS0`, then powers the VM off.
- For variants that must drop a parameter from the base (lockdown, ipv6), the line
  is built from scratch instead of appended to: otherwise a later parameter does not always
  override an earlier one.
- The boots ran 4 in parallel, so the times in the table are a guide (±0.5 s),
  not an exact benchmark.

---

## 3. Summary table

`lockdown` is the actual value of `/sys/kernel/security/lockdown`; `IPv6` is
the presence of `/proc/sys/net/ipv6`; `audit` is `auditctl -s`; `meltdown`/`spectre2` are
`/sys/devices/system/cpu/vulnerabilities/*`; `PASS/FAIL` is the probe counter.

| Variant | What changed | lockdown | IPv6 | audit | zswap / THP | meltdown | spectre_v2 | Boot | PASS/FAIL |
|---|---|---|---|---|---|---|---|---|---|
| control | - | integrity | no | enabled=1 | N / madvise | PTI | mitigated | 9.11 s | 91/1 |
| conf | `lockdown=confidentiality` | **confidentiality** | no | 1 | N / madvise | PTI | mitigated | 8.96 s | 90/2 |
| nolock | `lockdown` parameter removed | **integrity** | no | 1 | N / madvise | PTI | mitigated | 9.04 s | 91/1 |
| ipv6on | `ipv6.disable` removed | integrity | **yes** | 1 | N / madvise | PTI | mitigated | 8.91 s | 90/2 |
| mitig_off | `mitigations=off` | integrity | no | 1 | N / madvise | PTI | mitigated | 8.82 s | **92/0** |
| pti_off | `pti=off` | integrity | no | 1 | N / madvise | **Vulnerable** | mitigated | 9.06 s | 91/1 |
| spectre_off | `spectre_v2=off` | integrity | no | 1 | N / madvise | PTI | **Vulnerable; BHI Vulnerable** | 8.89 s | 91/1 |
| audit_off | `audit=0` | integrity | no | **disabled** | N / madvise | PTI | mitigated | 8.91 s | 89/3 |
| vsyscall_em | `vsyscall=emulate` | integrity | no | 1 | N / madvise | PTI | mitigated | 9.15 s | 91/1 |
| zswap_thp | `zswap.enabled=1 transparent_hugepage=always` | integrity | no | 1 | **Y / always** | PTI | mitigated | 9.42 s | 89/3 |
| sig_off | `module.sig_enforce=0` | integrity | no | 1 | N / madvise | PTI | mitigated | 9.11 s | 91/1 |
| slub_off | `slub_debug=- kfence.sample_interval=0` | integrity | no | 1 | N / madvise | PTI | mitigated | 9.00 s | 91/1 |
| loglevel7 | `loglevel=7 ignore_loglevel` | integrity | no | 1 | N / madvise | PTI | mitigated | 9.05 s | 91/1 |
| nokaslr | `nokaslr` | integrity | no | 1 | N / madvise | PTI | mitigated | 8.89 s | 91/1 |
| oops_warn | `oops=warn` | integrity | no | 1 | N / madvise | PTI | mitigated | 8.79 s | 91/1 |
| selinux_off | `selinux=0` | integrity | no | 1 | N / madvise | PTI | mitigated | 8.83 s | 91/1 |

In every variant these stayed:

- `modules_disabled=1`;
- `module.sig_enforce=Y`;
- the LSM stack `lockdown,capability,landlock,yama,selinux,bpf` (except `selinux=0`);
- no `/dev/mem`, `/dev/kmem`, `/dev/port`, `debugfs`, `kexec`, `sysrq`;
- `kptr_restrict=2`, `dmesg_restrict=1`, `ptrace_scope=2`, `panic_on_oops=1`.

---

## 4. What really works

### 4.1 `lockdown` cannot be weakened

- `lockdown=none` / removing the parameter: runtime is still `[integrity]`.
- Reason: `CONFIG_LOCK_DOWN_KERNEL_FORCE_INTEGRITY=y`.
- `lockdown=confidentiality` gives `[confidentiality]`, i.e. **the level can be
  raised but not lowered**.

This is stronger than the README says (it just names `lockdown=integrity`).
Against a physical attacker who can edit the cmdline this is an important property.

### 4.2 Module signatures cannot be switched off

`module.sig_enforce=0` gives runtime `sig_enforce=Y`. Reason:
`CONFIG_MODULE_SIG_FORCE=y`. The parameter does not override the compile-time force.

### 4.3 `ipv6.disable=1` is the only barrier

`CONFIG_IPV6=y`; if `ipv6.disable=1` is removed, `/proc/sys/net/ipv6` appears and
IPv6 works. So IPv6 is disabled **only by the cmdline**, not by the build. With an
unprotected `/boot` this is undone by editing the cmdline.

### 4.4 `vsyscall` is removed from the kernel

`vsyscall=emulate` lands in `Unknown kernel command line parameters`.
Reason: `CONFIG_LEGACY_VSYSCALL_NONE=y`; the `vsyscall=` parameter is not
registered. Good news: vsyscall cannot be brought back.

### 4.5 `pti=off` and `spectre_v2=off` work

- `pti=off` gives `meltdown: Vulnerable`.
- `spectre_v2=off` gives `spectre_v2: Vulnerable`, `BHI: Vulnerable`.

Expected, but important for the threat model: **whoever controls the cmdline can
switch off the CPU mitigations**. Without verified boot this is a real vector.

### 4.6 `mitigations=off` does not switch everything off

`mitigations=off` did not remove PTI and the Spectre mitigations, because the base explicitly
has `pti=on` and `spectre_v2=on` (they take precedence). The
`RETBleed: WARNING` disappeared, though, and the probe gave 92/0, the only variant without
a FAIL.

### 4.7 `audit=0`, `selinux=0`, `zswap`, THP

- `audit=0`: auditing is off, `auditctl -s` does not answer.
- `selinux=0`: the LSM stack without `selinux`, the rest works.
- `zswap.enabled=1` gives `Y`, `transparent_hugepage=always` gives `always`.
  Both override the base, i.e. "the last one wins".

### 4.8 `slub_debug=-`, KFENCE

`slub_debug=-` is accepted (not in the unknown list), but the effect was not measured: the probe does not
read the `/sys/kernel/slab/*` attributes. KFENCE initialises anyway
(`kfence: initialized ... 255 objects`), even with `kfence.sample_interval=0`;
whether 0 disables sampling needs a separate check.

### 4.9 `loglevel=7`

The log grew from ~32 KB to ~82 KB, lines `audit: enabled`, `SLUB`,
`kfence`, `SELinux` appeared, but the boot time did not change (~9 s). Useful for
analysis, not needed in production.

---

## 5. Anomalies and open questions

### 5.1 `nokaslr` is "unknown", which does not necessarily mean KASLR is off

The main kernel prints:

```
Unknown kernel command line parameters "nokaslr hwtest=matrix"
```

`vmlinux` has no `nokaslr` string, but it has `Kernel Offset` and
`kernel_randomize_memory`. `nokaslr` is handled by the **decompressor**
(`arch/x86/boot/compressed`), which is not part of `vmlinux`, so the main kernel
may honestly not know the parameter.

At the same time the verbose log has **no `Kernel Offset` line**, although the string
is in the binary. So the actual KASLR state has to be checked separately:
compare the address of `_stext`/`startup_64` across two boots with `kptr_restrict=0`.
For now this is an **open question**, not a confirmed defect.

### 5.2 `oops=warn` did not clear `panic_on_oops`

`oops=panic` in the base, then `oops=warn`: runtime `panic_on_oops=1`.
Either the value `warn` is not supported, or `oops=panic` takes precedence.
Needs a check against `kernel-parameters.txt` of this version; for
production this is not critical (panic on oops is the wanted behaviour).

### 5.3 `vsyscall=emulate`: unknown, as expected

See 4.4: vsyscall support is removed, the parameter is not registered.

### 5.4 `debugfs`/`kexec`/`sysrq`

Their parameters were not tested separately because the corresponding `CONFIG_*`
are off; `Unknown` is expected for them. The current base has none of these parameters.

---

## 6. What this means for the protection

1. **Compile-time force works:** lockdown and module signatures cannot be weakened from the
   cmdline. This is better than most hardened distributions.
2. **The cmdline stays an attack point:** `ipv6.disable`, `pti`, `spectre_v2`,
   `audit`, `selinux` are undone by editing the cmdline. Without verified boot / a signed
   cmdline (or a UKI) a physical attacker can switch off part of the protection.
3. **`/boot` is open**: this is the main residual risk, not the kernel config. See
   `ISOLATION-ROADMAP.md`, the section on verified boot.
4. **`vsyscall` and `io_uring` are removed**: a real reduction of the surface,
   not cosmetics.
5. **`nokaslr` needs a check**: if KASLR really is off, this
   lowers the entropy for exploits; if it is on, the parameter is simply not needed.

---

## 7. Recommendations

| Priority | What | Why |
|---|---|---|
| P1 | Check KASLR by comparing addresses across two boots | Close open question 5.1 |
| P1 | Add checks of `/sys/kernel/slab/*` for `slub_debug` and of `/sys/module/kfence/parameters/sample_interval` | Find out whether `slub_debug=-`/`kfence...=0` work |
| P2 | State in the README that lockdown is forced at compile time | The protection is stronger than documented |
| P2 | Add a boot matrix to CI (at least control/nolock/ipv6on/selinux_off) | Catch cmdline regressions |
| P2 | Decide whether `oops=warn` is needed; if not, drop it from the tests | Fewer false expectations |
| P3 | Drop `loglevel=7` from production (use it for analysis only) | Noise and log size |

---

## 8. How to reproduce

```sh
# on the build host, from /root/hwtest
./run-cmdline.sh control keep ""
./run-cmdline.sh conf conf ""
./run-cmdline.sh nolock nolock ""
./run-cmdline.sh ipv6on noipv6 ""
./run-cmdline.sh mitig_off keep "mitigations=off"
./run-cmdline.sh pti_off keep "pti=off"
./run-cmdline.sh spectre_off keep "spectre_v2=off"
./run-cmdline.sh audit_off keep "audit=0"
./run-cmdline.sh vsyscall_em keep "vsyscall=emulate"
./run-cmdline.sh zswap_thp keep "zswap.enabled=1 transparent_hugepage=always"
./run-cmdline.sh sig_off keep "module.sig_enforce=0"
./run-cmdline.sh slub_off keep "slub_debug=- kfence.sample_interval=0"
./run-cmdline.sh loglevel7 keep "loglevel=7 ignore_loglevel"
./run-cmdline.sh nokaslr keep "nokaslr"
./run-cmdline.sh oops_warn keep "oops=warn"
./run-cmdline.sh selinux_off keep "selinux=0"
```

Logs: `/srv/hardarch/logs/cmd-<variant>.log`.  
Analysis: `/root/hwtest/parse_cmdline.py`, `/root/hwtest/analyze_boot.py`.

---

## 9. Related documents

- [`TESTPLAN.md`](TESTPLAN.md): the overall test plan and defects.
- [`ISOLATION-ROADMAP.md`](ISOLATION-ROADMAP.md): QEMU/Qubes recommendations.
- [`THREAT-MODEL.md`](THREAT-MODEL.md): threat model and residual risks.
