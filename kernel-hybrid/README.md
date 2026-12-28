# hybrid kernel (experimental)

The release kernel stays `linux-hardened` (pkgbuilds/linux-hardened-custom). The hybrid kernel is a second variant built from
the same PKGBUILD with more hardening from existing out-of-tree work, so that it can be tested next to the release kernel and
promoted piece by piece once it passes.

## How it is built

- `make hybrid` on the build host runs `tools/hybrid-build.sh`: a copy of the release PKGBUILD in /srv/hardarch/hybrid, the
  patches listed in `series` added after the linux-hardened patch, the config from `kconfig/apply.sh hybrid` (release
  fragments + `kconfig/50-hybrid.config`), then LKRG against that tree. Kernel release string: `...-hardened-custom-hybrid`.
- The packages keep the release names and land in /srv/hardarch/pkgs/hybrid, a pacman repo `hybrid` of their own. They never
  enter the release repos. `make testimg VARIANT=hybrid` lists that repo first; `make test VARIANT=hybrid` boots it.
- Full-system test: `tools/hybrid-iso.sh` builds a signed repo of its own (`tools/repo-build.sh --kernel hybrid` ->
  /srv/hardarch/repo/hardarch-hybrid), a rootfs and the ISOs in /srv/hardarch/hybrid; the release test scripts
  (installer/run-install-test.sh, test/rc/desktop-enforcing.sh) run on those ISOs unchanged.

## What it adds (research of 2026-12-07)

| item | source | state |
|---|---|---|
| attack surface cuts: UBSAN_BOOL/ENUM, sched_ext, NET_SCH_BPF, BPF_STREAM_PARSER, SGX | kernel-hardening-checker 0.6.17.1 | config |
| SLAB_VIRTUAL: slab memory in its own virtual range, so a freed slab page is never reused by another cache (cross-cache use-after-free exploitation) | Jann Horn's branch slub-virtual-v7.2 (github.com/thejh/linux), ported to 7.3.6 | patches/slab-virtual |
| OpenPaX: per-binary MPROTECT (no writable+executable memory), RANDMMAP, `user.pax.flags` | edera-dev/linux, branch edera/mainline | patches/openpax |
| IPE and dm-verity built in, no policy yet | mainline | config; a verified Live image is the next step |

KFENCE is off in this variant: SLAB_VIRTUAL depends on !KFENCE.

## Status (2026-12-07)

The full-system test passed ([report](../reports/20261207T1430Z-hybrid-kernel.md)). Live through BIOS and UEFI, the Legacy and
UEFI installs and the desktop test in Enforcing behave as with the release kernel, with no new kind of AVC denial and a clean
kernel log. OpenPaX is enforced for every binary (`kernel.pax.softmode` 0). Because `OPENPAX_SOFTMODE=y`, `pax_softmode=1`
still switches it to opt-in. Every program of the image ran without an exception except LibreWolf, whose image now carries
`user.pax.flags=m` (7408a69). The kernel's W^X denial and the `m` exception were both checked in every boot.

Next:

- KVM guests under libvirt, the laptop's main use (QEMU with KVM should not need writable and executable memory, TCG would).
- The laptop itself: SLAB_VIRTUAL with amdgpu DMA, suspend and hibernate.
- A Tetragon watch on writes to `kernel.pax.softmode`: while `OPENPAX_SOFTMODE=y`, root can switch the enforcement off at run
  time.
- IPE with a dm-verity Live image.

## Not in it, and why

- RANDSTRUCT with GCC: in 7.3.6 `DEBUG_INFO_BTF` depends on `!GCC_PLUGIN_RANDSTRUCT`, and Tetragon needs BTF. The Clang variant
  has RANDSTRUCT_FULL.
- STATIC_USERMODEHELPER with an empty path: the critical-temperature poweroff would silently not run. A fixed helper is later.
- grsecurity-style TPE, Brute LSM, chroot and /proc restrictions: dead upstream efforts, and SELinux, Tetragon and hidepid cover them.

## Ideas, not started

### Function order shuffled at build time (2026-12-28)

KASLR moves the kernel text as one block, so one leaked address gives away all the others. FG-KASLR (function-granular KASLR,
[LWN](https://lwn.net/Articles/812438/), last series found: [v10](https://lkml.indiana.edu/2202.1/02798.html) for 5.17) shuffles
the functions at every boot, but porting it to 7.3 means changes to the early boot code and relocations. The cheaper idea is to
shuffle them once per build, in the linker:

- Clang variant only: it links with lld, which has
  [`--shuffle-sections=<section-glob>=<seed>`](https://reviews.llvm.org/D98679). No change to the boot code, and the kernel's
  address-sorted tables are expected to need none, as they are sorted after linking.
- A new random seed for every build, never in git or in a build log (the same goes for the RANDSTRUCT seed).
- `vmlinuz`, `System.map` and anything else that shows the layout readable by root only; the PKGBUILD installs `vmlinuz` and
  `System.map` with mode 644 today. `/proc/kallsyms` needs mode 0400 too: with `kptr_restrict=2` the addresses are zero, but the
  order of the lines still shows the order of the functions.

Limits: the order stays the same until the next build, and everybody who has the same image can read it, so this helps only a
kernel built for one machine, not a published ISO. It makes code reuse after a single address leak harder; it does not stop an
attacker who can read kernel memory, nor data-only attacks.

To check first: how the option works with the kernel's linker script and ThinLTO; that the SRSO/Retbleed thunks, whose protection
depends on their addresses, stay in place; LKRG, whose hook ThinLTO has broken before ([CLANG-LKRG](../docs/CLANG-LKRG.md)); ftrace,
Tetragon, all modules, KVM; the performance cost.
