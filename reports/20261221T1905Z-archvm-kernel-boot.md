# archvm guest kernel: P1 boot test (2026-12-21)

Kernel `7.3.6-hardened1-1-hardened-custom-archvm` (tools/archvm-kernel.sh, kconfig/60-archvm-guest.config), package
`/srv/hardarch/pkgs/archvm/linux-hardened-custom-7.3.6.hardened1-1-x86_64.pkg.tar.zst` with LKRG
`lkrg-linux-hardened-custom-1.0.1.r0ec24e8-4`. Build time about 8 minutes (no modules). Test: `test/archvm-kernel-boot.sh`
on the build server with Ubuntu's stock QEMU 8.2.2 (KVM, q35, -nodefaults, virtio devices only, user networking).

| Check | archvm kernel | hybrid kernel (control) |
|---|---|---|
| no modules loaded | PASS | PASS |
| virtio-net | PASS | FAIL |
| DHCP over virtio-net | PASS | FAIL |
| virtio-gpu | PASS | FAIL |
| virtio-rng | PASS | FAIL |
| virtio-input (keyboard + tablet) | PASS | FAIL (0 devices) |
| virtio-serial port org.archvm.clip.0 | PASS | PASS |
| squashfs, overlay built in | PASS | FAIL (modules) |
| no USB bus | PASS | FAIL |
| LSM list with selinux and ipe | PASS | PASS |
| OpenPaX enforcing (softmode 0) | PASS | PASS |
| clean kernel log | PASS | PASS |

LSM order in the guest: `lockdown,capability,landlock,yama,selinux,ipe,bpf`; the kernel reports lockdown from its
configuration. The control run on the hybrid kernel shows the gap of KI-AV-007 and that the test detects it.
The first archvm run reported virtio-gpu FAIL: the test looked for the DRM driver in the uevent of the PCI function
(driver `virtio-pci`); the kernel log showed `Initialized virtio_gpu 0.1.0` and a `Virtual-1` output. The check was fixed.

## Rebuild after 0eef612 / 60b0f62 / 20da18f (19:20 UTC)

Codex found that `SQUASHFS_ZSTD` and `SQUASHFS_XATTR` were off (0eef612): the archvm image is a zstd squashfs carrying
SELinux labels as xattrs. The same localmodconfig reset had changed other squashfs, overlay and dm sub-options
(60b0f62, 20da18f). The boot test now mounts a zstd squashfs in the guest and checks `CONFIG_SQUASHFS_XATTR` in the
headers package (c5388d0). On the 18:54 kernel both checks failed (`Invalid argument`); on the rebuilt kernel all 16
checks pass. `kconfig/generated/final-archvm.config` is the regenerated file from the build (no hand edits).
Remaining sub-option differences from final-hybrid.config: squashfs LZ4/LZO off (the image is zstd),
`OVERLAY_FS_UNPRIVILEGED` off (deliberate), dm-crypt/integrity/init/debug off, `DM_UEVENT` off (KI-AV-017).
