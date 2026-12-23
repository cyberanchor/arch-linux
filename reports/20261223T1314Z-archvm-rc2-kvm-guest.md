# archvm RC2 kernel: KVM guest support and PS/2 mouse (KI-AV-057, KI-AV-058), 2026-12-23

**Result: PASS.** Evidence: [20261223T1314Z-archvm-rc2-kvm-guest/](20261223T1314Z-archvm-rc2-kvm-guest/) (per run: `results.txt`, `guest.txt`, screenshot; no pcaps or serial logs).

## What was built
- Branch `archvm`, worktree `/opt/arch-linux-wt/archvm` on the build server (workserver, Xeon E-2236, QEMU 8.2.2), synced from this checkout with `git bundle` (data only via usa).
- Config commits: `1f040ad` (KVM paravirt + `MOUSE_PS2`), `a84de60` (this run: explicit off for vendor PS/2 protocol drivers and `BHYVE_GUEST`, regenerated `final-archvm.config`), `4a62db6` (release check), `3a01397` (new test script).
- `SRCDIR=/srv/hardarch/archvm-kernel-src-7.3.10 LKRG_COMMIT=14b2dcc4d189e4d0ec6320621b2469afc836fccc tools/archvm-kernel.sh`. The first full run built LKRG at the PKGBUILD pin `0ec24e8`, not at the `14b2dcc` of RC1; it was rebuilt with the RC1 commit (`pkgs/archvm` has `lkrg-...r14b2dcc-1`). Without `LKRG_COMMIT` the script silently changes the LKRG version.
- Packages (sha256): kernel `a56c7ef1...fc67`, headers `cb5bd698...ac6e`, LKRG `a4b47ccf...0ba0` (full list `pkg-hashes.txt`). `make vmrepo` RC 0, MISSING list 0 entries.
- ISOs of RC2 (sha256, in `/srv/hardarch/archvm/iso/`):
  - release `archvm-rc1-20261223-x86_64.iso` `00ca4a57589353906b2e280a830c402a469b49e2d4dc46c16fea54df6d28609a`
  - debug `archvm-rc1-debug-20261223-x86_64.iso` `b15397da3a6bc61be242524e88d60244884b6178d413ac44978b5291c8d95c78`
  - release-test (root console, never shipped) `archvm-rc1-RELEASETEST-NEVERSHIP-20261223-x86_64.iso` `3bebc1c8644f66fbeb6e51e220602a44a1becf1a139b4317657734617ae634cc`
- The ISO file names carry `rc1` and the same date as RC1 (KI-AV-060). The published RC1 files were moved first to `/srv/hardarch/archvm/iso-rc1/`: sha256 after the move `3179265423f0...fe50287` (release) and `a29d90c8...f5f699` (debug), identical to before (`rc1-hashes-*.txt`); the signed `SHA256SUMS`, `SHA256SUMS.asc` and the key were copied there (byte-identical, `cmp`) and removed from `iso/` because they describe RC1 only. The RC1 ISOs were only read afterwards (hashes after the tests unchanged).

## Config diff (committed `final-archvm.config` of RC1 vs regenerated)
`apply.sh archvm` verified every requested value (rc 0, no mismatch, 0 modules). Changed symbols after the extra lines:
- Guest support: `HYPERVISOR_GUEST=y`, `PARAVIRT=y`, `PARAVIRT_SPINLOCKS=y`, `PARAVIRT_CLOCK=y`, `KVM_GUEST=y`; pulled in by olddefconfig: `PARAVIRT_TIME_ACCOUNTING=y`, `X86_HV_CALLBACK_VECTOR=y`, `HAVE_PV_STEAL_CLOCK_GEN=y`, `ARCH_CPUIDLE_HALTPOLL=y`, `CPU_IDLE_GOV_HALTPOLL=y`, `HALTPOLL_CPUIDLE` not set. Explicitly off (the other guests): `XEN`, `HYPERV`, `PVH`, `JAILHOUSE_GUEST`, `ACRN_GUEST`, `INTEL_TDX_GUEST`, `BHYVE_GUEST`, `DRM_VMWGFX`.
- Input: `MOUSE_PS2=y`; the first run also turned on nine vendor protocol drivers (ALPS, BYD, Cypress, Focaltech, Lifebook, Logitech PS2++, Synaptics, Synaptics-SMBus, TrackPoint) and `BHYVE_GUEST=y`, which nobody asked for. Those are now explicit `is not set` lines in `kconfig/60-archvm-guest.config` (13 `MOUSE_PS2_*` lines); only the plain driver stays.
- No VIRTIO_BALLOON or other unexpected symbol appeared; no security-relevant option was switched off by the change. Attack surface added: the KVM paravirt code and the generic psmouse/i8042 mouse path.

## Tests on the RC2 ISOs (build server, one guest at a time next to another agent's two 2-vCPU guests)
| Suite | ISO | Result |
|---|---|---|
| `archvm-kernel-boot.sh` (package) | kernel pkg | all PASS (`kernel-boot.txt`; `no-usb` still passes: USB stays off) |
| `archvm-iso-boot.sh` debug BIOS / UEFI | debug | 20 / 20, 20 / 20 |
| `archvm-iso-boot.sh --flavour release --noserial` | release; release-test | 5 / 5; 5 / 5 |
| `archvm-p3-p4-p6.sh` | debug | 50 / 50 |
| `archvm-release-checks.sh` (with new `clocksource-kvm-clock`) | release-test | 36 / 36, leak violations 0 |
| not rerun | | `archvm-p7-apps.sh`, `archvm-clip.sh` (only the kernel changed; P7 is long) |

New `test/archvm-kvmguest.sh` (root console, QMP):

| Run | clocksource | PS/2 mouse | pointer | desktop |
|---|---|---|---|---|
| A new (`archvm-run`: `-cpu host -smp 2`) | **kvm-clock** (avail. kvm-clock tsc hpet acpi_pm); `kvm-guest: setup PV IPIs` | n/a | n/a | PASS |
| B new (q35 hpet=off, EPYC-Rome-v4, 8 vCPUs, 6144 MB, virtio-vga, qemu-xhci + usb-tablet, PS/2) | **kvm-clock** | `ImExPS/2 Generic Explorer Mouse` on `isa0060/serio1`, event2 | **PASS**: 30 x QMP rel (+5,+3) gave 60 EV_REL events, sum x 150, sum y 90 | PASS |
| B old (RC1 debug ISO, negative control) | `tsc` (avail. tsc acpi_pm), no kvm-clock | none | FAIL: no node | PASS |
| A old | `tsc` | n/a | n/a | PASS |

CPU model: `EPYC-Rome-v4` ran as requested on the Intel host (QEMU filters unsupported features; the guest saw "AMD EPYC-Rome-v4 Processor (no XSAVES)").

Honest notes:
- The negative control did not show `acpi_pm`: on this host the RC1 guest used `tsc`. The owner's acpi_pm case is thus not reproduced; the missing `kvm-clock` and the missing mouse are.
- Pointer check (d): done with the guest's own evdev node, not with xdotool or a screenshot diff (QEMU's screendump does not contain the hardware cursor). The USB tablet is not driven by this kernel at all; it is only the relative PS/2 mouse that works in that setup.
- The first B-new run (`kvm-B-new/`) happened while the host was busy: boot took 48 s, `desktop-up` failed (black 220-byte screenshot with Xorg already running) and the guest logged `clocksource: Watchdog remote CPU 6 read timed out`. The script was changed to poll the screen for up to 120 s and the run repeated on an idle host (`kvm-B-new2/`, all 9 checks PASS, desktop up after 5 s). That slow, watchdog-hit run is what a busy host does to an 8-vCPU guest; no conclusion drawn from it.
- Finding (KI-AV-059): in B the guest logs `kvm-guest: PV spinlocks disabled, no host support`. A named CPU model does not get `kvm-pv-unhalt` from QEMU 8.2; with `-cpu host` the PV code is active (PV IPIs). Not fixable in the guest.
- Latency, idle host, 300 000 `clock_gettime` calls and `dd bs=1 count=300000` (two runs each, see `guest.txt`):

| Run | clock_gettime MONOTONIC | time.time | dd bs=1 wall |
|---|---|---|---|
| A new, kvm-clock | 138 / 128 ns | 166 / 134 ns | 0.267 / 0.249 s |
| A old, tsc | 136 / 124 ns | 135 / 131 ns | 0.251 / 0.247 s |
| B new2, kvm-clock | 128 / 127 ns | 134 / 133 ns | 0.377 / 0.370 s |
| B old2, tsc | 139 / 131 ns | 141 / 134 ns | 0.378 / 0.373 s |
| B new (busy host) | 204 / 194 ns | 197 / 205 ns | 0.655 / 0.598 s |

On an idle host with a stable TSC there is no measurable difference: kvm-clock is as fast as tsc through the vDSO. The gain is where the TSC is not trusted (no invtsc, watchdog) and the fallback would be acpi_pm/hpet, which trap on every read; that fallback was not reached here, so this report does not claim a speed-up, only that the paravirtual clock is now present.

## Commits and rows
- `a84de60` fix(archvm): no vendor PS/2 touchpad drivers and no Bhyve guest support; `4a62db6` release check; `3a01397` kvmguest script; this report (script change for the screen poll, evidence, KNOWN-ISSUES).
- KI-AV-057 and KI-AV-058: fixed in the kernel config, tested. New: KI-AV-059 (named CPU model: no PV spinlocks), KI-AV-060 (ISO name collides with RC1).

## Not done
- No browser/app suites (P7, clip) on the RC2 ISOs; no real virt-manager/SPICE run (not available on the build host).
- RC2 ISOs are not signed and not published.
