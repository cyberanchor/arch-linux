# hybrid kernel: full-system test (2026-12-07)

The experimental hybrid kernel ([kernel-hybrid/README.md](../kernel-hybrid/README.md)) is the release kernel plus SLAB_VIRTUAL,
OpenPaX and IPE. Here it runs in a full image of the release package set: Live (BIOS and UEFI), unattended installs (Legacy and
UEFI) and the desktop test in Enforcing, and every boot also checks the hybrid hardening. This is not a release: the packages,
repo, rootfs and ISOs stay under `/srv/hardarch/hybrid` and `/srv/hardarch/repo/hardarch-hybrid`.

## Image

| | |
|---|---|
| ISO | `/srv/hardarch/hybrid/iso/hardarch-hybrid-2026.12.07-x86_64.iso`, 2295463936 bytes, sha256 `a0d9773179334fae8a2af9dd6c4c97bed6d733fab3e39358facb6dd92456a960` |
| Test ISO | `hardarch-hybrid-test-2026.12.07-x86_64.iso` (`ISO_TEST=1`), sha256 `7f75be9585c102e770884dda073a4705f4ea92950865ac0c62b3ca7158e948ab` |
| Source | `main` ec4d123 (`tools/hybrid-iso.sh`). The files were renamed from `hardarch-hybrid-hybrid-*` (7fc55da) |
| Kernel | `linux-hardened-custom 7.3.6.hardened1-1` + the 46 patches of `kernel-hybrid/series` (17 SLAB_VIRTUAL, 29 OpenPaX) + `kconfig/50-hybrid.config`, release `7.3.6-hardened1-1-hardened-custom-hybrid`; `lkrg-linux-hardened-custom 1.0.1.r0ec24e8-4` built against it |
| Rootfs | the release package set, 639 packages, squashfs 2186141696 bytes |

## Results

| | Live BIOS | Live UEFI | install Legacy | install UEFI |
|---|---|---|---|---|
| boot | XFCE desktop of `live` by autologin, no input | same | rc 0: LUKS prompt, login, LKRG loaded, AIDE 0 changed files | same |
| SELinux | Enforcing | Enforcing | Enforcing | Enforcing |
| failed units | 0 | 0 | 0 | 0 |
| containers | 6 of 6, 0 restarts | same | same | same |
| desktop test | - | - | RESULT PASS, 24 checks | RESULT PASS, 24 checks |
| RAM used in Live | 1953 MB of 5928 | 1959 MB of 5922 | | |

The desktop test is the release test (`test/rc/desktop-enforcing.sh`): the XFCE processes, pipewire, `pactl info`, the six
containers, the dnscrypt-proxy log, directory labels, the AVC query as sysadm_t and the power-off. Logs:
`/srv/hardarch/hybrid/logs/live/`, `/srv/hardarch/hybrid/logs/tests/{legacy,uefi}/`.

### Hybrid hardening, checked in every boot

A script ran as root in sysadm_t (EXTRA_FILE of `livecheck2.py` in Live, of `desktop-enforcing.sh` after the desktop checks).
All four boots gave the same result:

- `kernel.pax.softmode` is 0, so OpenPaX is enforced for every binary. Xorg, xfwm4, xfce4-panel, Thunar, pipewire, tetragon,
  polkitd and conmon run with `PaX: PeMRs` (PAGEEXEC, MPROTECT and RANDMMAP on, EMUTRAMP off). No host program needed an
  exception; LibreWolf in its container did (below).
- W^X probe (Python with ctypes), with SELinux switched to permissive for the probe, so only OpenPaX can deny: an RWX `mmap` and
  an RW mapping changed to RX by `mprotect` both fail with EACCES. A copy of python3 with `user.pax.flags=m` runs with `PemRs`,
  and both calls succeed.
- `kernel.modules_disabled` is 1, `kernel.modprobe` is empty (7e0fdf7 works under SELinux), lockdown is integrity.
- LKRG is loaded (`profile_validate` 3, `profile_enforce` 2).
- Tetragon is active and loaded every policy, with seven load warnings from three library policies (KI-KH-005; the release
  kernel has the same prototypes).
- LSMs `lockdown,capability,landlock,yama,selinux,ipe,bpf`; IPE is in securityfs, with no policy loaded.
- Kernel log: no BUG, Oops, WARNING or general protection fault. The only match is the RETBleed notice about the build host's
  CPU, which the release kernel prints there too (`reports/20261128T*-sysimg-permissive.txt`).
- Xorg: glamor with an OpenGL 3.3 context on simpledrm, as with the release kernel. llvmpipe's JIT is already denied by SELinux
  for xserver_t: one `execmem` AVC in the install boot, as in RC4.

SLAB_VIRTUAL has no runtime switch; the config `kconfig/generated/final-hybrid.config` shows it. With it there was no BUG at the
first allocations (init_on_free, slab canaries), Tetragon's BPF programs and maps loaded, and NVMe, USB storage, USB network and
virtio worked in QEMU.

### SELinux

- Live: no AVC.
- Install boot: 95 AVC lines on Legacy and 113 on UEFI (RC4: 107 and 114). The 54 unique denials of the Legacy boot (source,
  target, class, permission) are all among the 56 of the RC4 install boot (KI-RC3-003). None is new.
- After the login: 12 lines, 5 unique on both installs, as in RC4.

### LibreWolf

LibreWolf (image `hardarch-librewolf`, started by `hardarch-browser`) needs memory that is first writable and then executable
for its JavaScript JIT (Baseline; Ion and wasm are off in its overrides). The test is a headless screenshot of a page with a JS
loop of 30 million steps, on the installed systems. The browser runs from the image with `podman` as root, with SELinux
permissive and the Firefox sandboxes switched off (see below):

| | no flag | `user.pax.flags=m` on `librewolf` and `librewolf-bin` |
|---|---|---|
| release kernel (RC4 install), LibreWolf 161.0-1 | page rendered, screenshot 8853 bytes | same |
| hybrid kernel, flag set at run time | exit 11 after 10 s, no screenshot | page rendered, 8853 bytes |
| hybrid kernel, image built with the flag (7408a69, 2a5d021), LibreWolf 161.0.1-1 | - | page rendered, 8853 bytes |

On the last install `getfattr` shows `m` on both binaries in the installed image store. So the flag survives `podman save`,
`podman load` into the image store, mksquashfs and the container's overlay. `containers/librewolf/build.sh` now fails when the
saved layers lose it. The images in `/srv/hardarch/work/images` date from 28 and 30 November, and the next `make images` adds
the flag.

Not tested: the browser started through `hardarch-browser` itself. With the release kernel in Enforcing, `sudo browser-run`
stops at `crun: mkdir /sys/fs/bpf/crun: Permission denied` (KI-RC4-001). Started with the options of browser-run (profile
volume and `--profile`), LibreWolf exits with "Could not find profile folder." on both kernels (KI-RC2-001). Without these
options and with the sandboxes on, the sandbox's `chroot` fails (EPERM) and the content processes crash with SIGSEGV on both
kernels; this is why the test above switches the sandboxes off.

## Defects found

1. `tools/hybrid-iso.sh` named the ISOs `hardarch-hybrid-hybrid-*`, not the documented `hardarch-hybrid-*`. Fixed in 7fc55da.
2. `installer/run-install-test.sh` fell back to the newest image of `/srv/hardarch/iso` when `ISO` was set but empty. The first
   test chain installed the image of 2026-11-29 for 45 minutes. Fixed in a1de4ff.
3. Tetragon load warnings of three library policies: KI-KH-005.
4. LibreWolf died at start under the hybrid kernel (OpenPaX MPROTECT and its JIT). Fixed in 7408a69: the image carries
   `user.pax.flags=m` on the two browser binaries.
5. The image builds failed in the current hardarch-builder (podman 6.2.1): the overlay over the build context could not use the
   container's own `/var/tmp`, and `RUN` steps had no name resolution. Fixed in 2a5d021.
6. In Enforcing, `podman run` by root in sysadm_t fails at crun's `mkdir /sys/fs/bpf/crun`, with the release kernel too, and
   `hardarch-browser` cannot start its container: KI-RC4-001.
7. KI-RC2-001 (LibreWolf cannot load its profile) narrowed down: it comes from the profile volume or path, not from the browser.

Test additions: e86ac44 and 99ce09f (EXTRA_FILE and EXTRA_USER_FILE of the desktop test). Logs of the LibreWolf tests:
`/srv/hardarch/hybrid/logs/{lw,lw2,lw3,lw4,lw5}/`.

## Not tested

- KVM guests (libvirt, virt-manager): QEMU with KVM should need no writable and executable memory, but TCG would need `m` on
  `qemu-system-x86_64` (kernel-hybrid/patches/openpax/README.md). This is the laptop's main use, so it is the next test.
- Real hardware (the AMD laptop): SLAB_VIRTUAL with amdgpu DMA, suspend and hibernate, OpenPaX with radeonsi.
- Suricata (starts only with tun0), sing-box (needs `client.json`), the search of xfce4-terminal, `grep -P`, `aide --check`.
  According to the OpenPaX notes, PCRE2's JIT falls back to the interpreter.
- `pax_softmode=1`, flags in the other container images, and the cost of SLAB_VIRTUAL.
