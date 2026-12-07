# hardarch release candidate rc4 (2026-12-07)

RC3 plus the fixes its tests found, and the owner's changes of 2026-12-07 to Live and to the installer, with the defects
found while testing them. Built on the build host from the RC3 repository; in the system image only hardarch-config changes.

## Image

| | |
|---|---|
| ISO | `/srv/hardarch/rc4/iso/hardarch-rc4-2026.12.07-x86_64.iso` |
| Size | 2297692160 bytes (2.14 GiB) |
| sha256 | `40870db4ba2aea2e5141f08c1559dc4e2961db3620573649ffc76aa7dd18531d` |
| Test ISO | `hardarch-rc4-test-2026.12.07-x86_64.iso` (`ISO_TEST=1`: serial console on every entry and the "TEST unattended install" entry used by `installer/run-install-test.sh`), sha256 `29d45ef3c84ee86f4cdac7641c3a7ddd084e26cdce1449fcd7dc30ef6a38e56b` |
| Source | `main` dfbffd1 |
| Kernel | unchanged: `linux-hardened-custom 7.3.6.hardened1-1` (GCC) + `lkrg-linux-hardened-custom 1.0.1.r0ec24e8-3` |
| Rootfs | 639 packages, 5.3 GiB, squashfs 2186543104 bytes (2.04 GiB) |

## Changes against RC3

System image: one package (the pacman databases of the RC3 and RC4 images differ only in this line).

| package | RC3 | RC4 | reason |
|---|---|---|---|
| hardarch-config | 0.6.0-6 | 0.6.0-7 | bac03b3: overlay and tun are loaded at sysinit; in some boots no container had started. 5a38af1: tmpfiles rules give the dnscrypt-proxy and sing-box directories their labels; dnscrypt-proxy could not write its logs |

Live layer and boot menus:

- ba31736 (owner's decision): no password prompt at boot. The user `live` has the password `live` and is in the group
  `autologin`. The BIOS (syslinux) Live entries carry `vga=0x318`. Without it there is no framebuffer for simpledrm, because
  the kernel has no KMS driver for QEMU graphics, and Live of RC2 in the owner's QEMU (BIOS) stopped at the console
  (KI-LIVE-006). The test ISO no longer adds an Xorg config of its own, so the live test runs the release X configuration.
- dfbffd1: LightDM logs `live` in through the greeter after 2 s (`autologin-user-timeout=2`). With 0, LightDM started the
  session on a fresh X server before it activated VT 7, and the session died within a second ("Connection closed during
  DRI3 initialization failure"), at boot and after a restart of LightDM; the greeter came up instead.
- c4df249: the password of `live` is set with `chpasswd -c YESCRYPT` (no PAM).

Consequence of the first change: whoever sits at a running live session has root through sudo with the public password.
sshd is not enabled. docs/LIVE.md describes it.

Installer:

- 22e30ec (owner's decision): any non-empty LUKS passphrase. One that fails the old policy (12+ characters of three
  classes, or 3+ words and 16+ characters) gets a yes/no warning, and Enter accepts it.
- d8fb564 (owner's decision, and a defect of RC1-RC3): any non-empty user password, set with `chpasswd -c YESCRYPT`. Until
  now the dialog took any password of 4+ characters, but plain `chpasswd` goes through PAM, and pam_passwdqc refused
  passwords such as `1234` or `password`. The install died with "setting the user password failed" after the disks had been
  wiped. The owner hit it with RC2 on 2026-12-07. Checked with the installer's own command: on the RC2 image `hardarch`,
  `zebra12`, `4815` and `live1` pass and `1234` and `password` fail; on the RC4 image plain `chpasswd` fails `1`, `a`,
  `password` and `1234`, and `chpasswd -c YESCRYPT` sets all four.

Tests (no effect on the image): 0392559 (the desktop test checks the boot containers, the dnscrypt-proxy log and the
directory labels: RC3 passed every test while its containers did not start), dc0a700 and 14d7620 (the passwords of the
install and TUI tests can be set).

## Build

| run | UTC | what |
|---|---|---|
| `rc4/chain.sh` | 07:13-07:20 | `make sync`, hardarch-config 0.6.0-7 (in a throwaway hardarch-live-builder container, KI-RC3-002), repo-build (1262 packages, 1 newly signed, `MISSING 0`), rootfs, ISOs |
| `rc4/chain-iso.sh` | 07:26-07:27 | ISOs again with ba31736 and 22e30ec |
| `rc4/final.sh` | 08:09-08:10 | ISOs again with d8fb564, c4df249 and dfbffd1: the RC4 ISOs above; then the tests below |

All ISOs use the rootfs of `chain.sh`. The live layer and the installer are built with the ISO.

## Tests

### Live of the release ISO in QEMU (Enforcing)

The owner's case: QEMU/KVM q35, `-cpu host`, 4 vCPUs, 6 GB, `-cdrom`, `-vga std`, no network card. Default entry
"hardarch Live". The only edit is `console=ttyS0,115200 console=tty0` appended in the boot menu, for a serial login
(live/live) and the checks; `/dev/console` stays the screen. Script: `/srv/hardarch/livecheck2.py`, logs and screenshots:
`/srv/hardarch/rc4/logs/live-final/`.

| | BIOS (SeaBIOS + syslinux) | UEFI (OVMF + GRUB) |
|---|---|---|
| framebuffer | simpledrm on VESA 1024x768 (`vga=0x318`) | simpledrm on the GOP framebuffer |
| desktop without any input | yes: greeter for 2 s, then the XFCE desktop of `live` (screenshot) | yes |
| session | xfce4-session, xfwm4, xfce4-panel, xfdesktop, xfconfd, Thunar; `staff_u:staff_r:staff_t` | same |
| SELinux | Enforcing | Enforcing |
| failed units | 0 | 0 |
| containers | 6 of 6 active, 0 restarts | same |
| serial login live/live, `sudo -r sysadm_r -t sysadm_t` | yes | yes |
| RAM used | 1.9 GB of 5.9 | same |

KI-LIVE-008 (no panel in Enforcing Live) and KI-LIVE-009 (alloy, grafana and node-exporter not running in Live) were not
seen. Tetragon raised its usual login alerts (KI-RC3-004); every policy event of that boot was an alert
(`KPROBE_ACTION_POST`), none a kill.

The same check with the RC2 ISO over UEFI (the owner's QEMU command): password prompt on the console, greeter, login, full
XFCE desktop in Enforcing, six containers. Logs: `/srv/hardarch/rc4/logs/rc2-uefi/`.

### Interactive installer

`installer/run-tui-test.sh ru` with `TUI_LUKS=1234 TUI_WEAK=1 TUI_UPW=1234`: the warning "Слабый пароль для шифрования
диска: Bad passphrase (too short) ... Использовать этот пароль?" appears, Enter accepts it, the user password 1234 is
taken without a question, the summary is reached. rc 0.

### Installs and the installed desktop

Test ISO, unattended install into blank disks (NVMe + USB stick), then `test/rc/desktop-enforcing.sh` on the installed
system. Logs: `/srv/hardarch/rc4/logs/tests/`.

| | Legacy | UEFI |
|---|---|---|
| LUKS passphrase / user password | `correct horse battery staple 2026` / `Hq7-Rw2x!m` | `1234` / `1234` |
| install | rc 0; LUKS unlocked at boot, login | rc 0; LUKS unlocked with `1234`, login and sudo with `1234` |
| first boot | 0 failed units, lockdown integrity, LKRG loaded, AIDE 0 changed files | same |
| AVC since boot (install boot) | 107 lines | 114 lines |
| desktop in Enforcing | RESULT PASS, 24 checks, 0 FAIL: XFCE processes, pipewire/wireplumber/pipewire-pulse, `pactl info`, six containers active with 0 restarts, dnscrypt-proxy wrote its log, directory labels, AVC query as sysadm_t, power-off | RESULT PASS, same checks |
| AVC since the login | 12 lines, 5 unique | 12 lines, 5 unique |

With these numbers the defects of RC3 are gone in the installed system: every container runs in both boots, and
dnscrypt-proxy writes its log. The install-boot AVC list is short enough to show rare entries (added to KI-RC3-003).

### Defects found while testing RC4

1. The immediate autologin died (see dfbffd1 above). Found by the first live check of RC4; `autologin-user-timeout=2`
   tested in the same VM before the change.
2. The first live checks never left the boot menu: the check script connected to the serial socket and did not read it,
   and syslinux/GRUB, which mirror the menu to the serial port, blocked after a few keys. A defect of the check script
   (not in the repository); it reads the socket now. Typing by hand is not affected.

### Not run for RC4

detect, smoke, fullcheck; Live on real hardware; the Live entries "copy to RAM" and "without shadow stack"; the CVE check
of the kernel and the container images.

## Known issues

Changed with RC4 in [docs/KNOWN-ISSUES.md](../docs/KNOWN-ISSUES.md): KI-LIVE-006 fixed; KI-LIVE-008 and KI-LIVE-009 not
seen any more; KI-RC3-003 with the RC4 AVC lists; KI-RC3-004 also in Live. Still open: KI-RC3-001 and KI-RC3-002 (build
host work-arounds used again), KI-RC3-005, KI-CVE-001, KI-CVE-002 (krb5 stays 1.22.2 until 1.22.3 reaches Arch core).

## Commits

0392559, ba31736, 22e30ec, dc0a700, d8fb564, c4df249, 14d7620, dfbffd1, and the commit with this report. The RC4 image
was built from dfbffd1.
