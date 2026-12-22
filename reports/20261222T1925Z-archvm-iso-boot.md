# archvm P2: ISO boot test (2026-12-22)

Images from commit `ed17974` (`vmimage/`, `overlay-archvm/`), signed repository `archvm-archvm` (MODE release, kernel
`7.3.6-hardened1-1-hardened-custom-archvm`), built on the build server in the `hardarch-builder` container. Test: `test/archvm-iso-boot.sh`
on the server with stock Ubuntu QEMU 8.2.2, KVM, q35, `-cdrom`, `-nodefaults`, virtio devices only, **no network**, 4096 MB, 2 vCPUs.

| ISO | size | sha256 |
|---|---|---|
| `archvm-rc1-20261222-x86_64.iso` (release) | 921 042 944 | `82c4ebe92a67302e156ab62568caccd320955e5e21d9525dfc38b4146b8a069b` |
| `archvm-rc1-debug-20261222-x86_64.iso` (debug) | 923 140 096 | `933a5b818ef5ab78cdaa0038c17b0f4d6d15306fc67b3dd4a77a20da8038e457` |

Both in `/srv/hardarch/archvm/iso/` (squashfs zstd level 15: 820 MB debug, 74 packages directly requested, 488 installed).

## Results

| Run | Checks | Result |
|---|---|---|
| debug, BIOS (syslinux) | 20 | all pass |
| debug, UEFI (OVMF, GRUB) | 20 | all pass |
| release test ISO, BIOS (same image, serial parameters in the menu text) | 11 | all pass |
| release as shipped, BIOS, `--noserial` (screen, eject, ACPI) | 5 | all pass |
| negative control: debug ISO with an initrd without the hook (empty cpio) | - | kernel panic, `reaches-root-console FAIL`, exit 1 |

Debug (serial root console): `getenforce` = `Enforcing` (`/sys/fs/selinux/enforce` = 1, `enforcing=1` on the command line), PID 1 in
`init_t`, root console `sysadm_r:sysadm_t`; `systemctl is-system-running` = `running`, `graphical.target` and `lightdm.service` active, no failed
unit. Release: the serial log has no login prompt and no root shell; the screendump shows the LightDM greeter (an unusable
account `user`, P3/P6).

## What the initrd does (kernel log of the release test, `ignore_loglevel`)

```
[   11.529635] Run /init as init process
[   14.682319] loop0: detected capacity change from 0 to 1674600          <- the RAM copy of the squashfs (820 MB)
[   14.855946] audit: type=1403 ... lsm=selinux res=1                      <- load_policy in the initramfs
[   14.881299] audit: type=1404 ... enforcing=0 old_enforcing=1            <- permissive while the root is labelled and mounted
[   14.898984] overlayfs: "xino" feature enabled using 2 upper inode bits.
[   14.903284] audit: type=1404 ... enforcing=1 old_enforcing=0            <- enforcing again before switch_root
[   15.085806] systemd[1]: Failed to transition into init label ...        <- harmless, PID 1 is already init_t (KI-LIVE-001 of main)
[   15.085817] systemd[1]: Successfully loaded SELinux policy in 86.245ms.
```

## Medium, RAM and root (debug guest)

- `/run/archvm/ram` is a tmpfs of exactly image size + 1 MiB (`archvm-ram tmpfs`, 821M, 100 % used) holding `archvm.sfs`; `losetup -a` shows
  `/dev/loop0 (/run/archvm/ram/archvm.sfs)`; `/run/archvm/lower` is that squashfs; `/` is `overlay` with `upperdir=/run/archvm/cow/upper`
  on a tmpfs (`archvm-cow`, 2.0 GB limit = 50 % of RAM, 8.5 MB used after boot).
- No block device mounted (`/proc/mounts` has no `/dev/sr*`, `sd*`, `vd*`), no swap, `lsblk` shows only `sr0`.
- QMP `eject` **without force** succeeds after boot (KI-AV-031 was the reason it did not at first); the guest keeps running; `system_powerdown`
  (ACPI button) shuts it down in 2 to 3 s; `systemctl poweroff` 2 to 3 s.
- Memory, 4 GB guest, idle at the greeter: `MemAvailable` 2.4 GB, `used` 1.55 GB (of which `Shmem` 836 MB is the image), Xorg 123 MB RSS,
  greeter 59 MB. (A 4K VP9 video needs about 3 GB of browser memory, KI-AV-025: 4 GB is not enough for that.)

## Timings

| | debug, BIOS | debug, UEFI | release test, BIOS |
|---|---|---|---|
| QEMU start to root console / graphical target | 25 s | 25 s | 31 s |
| `systemd-analyze` (kernel incl. initrd + RAM copy / userspace) | 6.9 s / 8.6 s | | |
| graphical.target after userspace start | 8.0 s | | |

Earlier runs on an idle host: 3.7 s + 3.3 s, graphical target after 3.1 s of userspace (the host was busy with the LibreWolf build and the
kernel build during the final runs). About 5 s of the wall time are syslinux's menu timer. Critical chain: `ldconfig.service` +2.4 s,
`systemd-tmpfiles-setup` +1.0 s (KI-AV-036). Poweroff 2 to 3 s.

## Risks checked

| Item | Result |
|---|---|
| KI-AV-019 (glycin RLIMIT_AS under hardened_malloc) | not re-run here: the loaders are in the image (`/usr/lib/glycin-loaders`); the fix is in the package (test/archvm-glycin-preload.sh) |
| KI-AV-020 (bwrap) | `bwrap` fails for every non-root user: `kernel.unprivileged_userns_clone = 0`. New row KI-AV-033; needs a decision |
| hardened_malloc via `/etc/ld.so.preload` (A13) | PID 1 and every process with a mapping list have `libhardened_malloc` mapped (a loop over `/proc/[0-9]*/maps` finds no process without it, including Xorg, lightdm, journald); `vm.max_map_count = 1048576` from `60-archvm-malloc.conf`. The initramfs processes (busybox, load_policy in a chroot of the lower layer) run before that and are not covered |
| LKRG | `lkrg` module loaded (`lkrg.service`, 0.8 s), `lkrg.block_modules = 1` |
| module signing / lock | `module.sig_enforce=1`, `lockdown=integrity` on the command line; `archvm-modules-lock.service` sets `kernel.modules_disabled = 1` and empties `kernel.modprobe`; `insmod` of any file fails with `Operation not permitted` |
| LightDM | active, Xorg `:0` on vt7, greeter on screen (screendump) |
| `ipv6.disable=1`, SELinux `enforcing=1`, IPE/OpenPaX | on the command line / kernel (P1 test); IPE policy is P10 |

## AVC denials

Release image, normal policy, serial log without rate limit (`archvm.noratelimit`), whole boot to the greeter: **6 records, 4 kinds**
(files under [20261222T1925Z-archvm-iso-boot/](20261222T1925Z-archvm-iso-boot/): `results.txt`, `avc.txt`, `guest.txt`, `extra.txt` of the runs):

| Source domain | Permission | Target | Note |
|---|---|---|---|
| `systemd_generator_t` | read | `selinux_config_t` lnk_file `/etc/selinux/config` | systemd-fstab-generator |
| `xserver_t` | execmem | `xserver_t` process | Xorg; the greeter works |
| `user_systemd_t` | getattr | `virtio_device_t` chr_file `/dev/vport4p1` | the clipboard port of P8 |
| `user_systemd_t` | read, setattr (x3) | `user_t` unix_stream_socket | greeter session |

Debug image: adds `policykit_t` getattr selinuxfs / search `selinux_config_t`, `local_login_t` read `lastlog_t`, `chkpwd_t` read write `/dev/ttyS0`.
With `semodule -DB` (debug only) 44 further distinct records of the dontaudit class appear: `net_admin`/`sys_admin`/`bpf` capability probes of
systemd's sandboxing in `sysadm_systemd_t`, `systemd_user_runtime_dir_t`, `system_dbusd_t` and others, and `siginh`/`rlimitinh`/`noatsecure` on
domain transitions (`getty_t` to `local_login_t`, `sysadm_t` to `kmod_t`/`fsadm_t`). They are hidden in a normal boot by the policy's dontaudit rules.
All of it is recorded as KI-AV-034; fixed in P2 without policy changes: user gpg-agent sockets and the at-spi bus masked (user_systemd_t could
not create the gnupg runtime directory or execute `at-spi-bus-launcher`), podman user generator masked (`quadlet` execute_no_trans),
`systemd_tmpfiles_manage_all` on (tmpfiles got "Permission denied" on `/var/lib/lastlog` and others).

## Defects found on the way (each has its own commit or KI)

- Guest kernel could not read the ISO: KI-AV-030 (d381b6f). Tray lock: KI-AV-031 (305c681, bec7e04).
- `customize.sh` log line with `;` ran `the` as a command (aa2e972); AVC listing lost to a rate limit and a disabled `systemd-journald-audit.socket`
  (6ad883e); two bugs of the test script itself (octal escape in a sed text, serial socket not drained so the guest blocked in printk: accfdc9 and 6acf695).
- squashfs drops POSIX ACLs: KI-AV-032. Boot noise: KI-AV-035. Boot time: KI-AV-036.
- The `make vmimage` of P0 depended on `make sync`, which deletes in `/srv/hardarch` (test/, selinux/, overlay/, ...) and replaces them by the
  checked-out branch: `sync-archvm` now copies only packages, conf, vmimage and overlay-archvm.

## Not done / for P3 to P7

Users and no-root model (the greeter shows an account `user` with a locked password; `su` from the root console stays `sysadm_t`), Tor and
nft kill switch (no network service is enabled: no NetworkManager, no tor, no nftables), manual time dialog, desktop, applications (the image
contains them, none was started), IPE policy and dm-verity. The release image has a getty on tty1 with no usable account.
