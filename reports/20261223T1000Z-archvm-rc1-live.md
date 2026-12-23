# ArchVM RC1 live session, 23 December 2026, 10:00 UTC

The unmodified release ISO booted under BIOS and UEFI. The UEFI capture **failed the strict network check** on two local IPv6 frames. A separate OVMF run reproduced both frames without an ISO. No other violations appeared in this session.

## Scope and setup

- Image `archvm-rc1-20261223-x86_64.iso`, SHA-256 `3179265423f0526a53d20ec4c98b31dfae39a2e5c02bdfa39051362a7fe50287`, matched the signed SHA256SUMS. GPG verified the signature with the key fingerprint in the project README. Key ownership was not independently certified.
- Host tools from the archvm branch at `424fdc3`. QEMU/KVM, q35, two vCPUs, 4096 MiB RAM. No guest root console. No change to the ISO or guest boot arguments.
- BIOS run by GPT-6 Luna. UEFI interaction and the firmware control run by Codex.

## BIOS

Run `test/archvm-iso-boot.sh --flavour release --noserial --firmware bios --ram 4096 --out "$fresh_dir/bios" "$iso"` with an unused output path. All [five checks](20261223T1000Z-archvm-rc1-live/bios/results.txt) passed. The [time dialog](20261223T1000Z-archvm-rc1-live/bios/screen.png) appeared, the CD ejected without force, the VM stayed up and ACPI poweroff took one second.

## UEFI and user session

Launch with `tools/archvm-run --display none --firmware uefi --ram 4096 --qmp "$d/q" --pcap "$d/guest.pcap" "$iso"` in a private temporary directory. Inspect the display with QMP screendump. Use the virtual keyboard and mouse for guest input.

1. At the [clock prompt](20261223T1000Z-archvm-rc1-live/uefi/clock.png), the panel showed Tor off. Eject the CD with QMP without force. The removable device had no inserted medium afterwards. The [VM remained running](20261223T1000Z-archvm-rc1-live/uefi/checks.txt).
2. Confirm the UTC clock. Tor progressed from 5% to on. Open [Applications](20261223T1000Z-archvm-rc1-live/uefi/menu.png) and choose LibreWolf (Hardened). Initial typing during browser startup triggered a search for a single letter. After focus with F6 and re-entry of the full URL, the Tor Project IP check returned `IsTor=true`. A request from curl to the same endpoint also returned true. Exit addresses omitted.
3. The panel terminal button opened a [preferred application chooser](20261223T1000Z-archvm-rc1-live/uefi/terminal.png). Launching xfce4-terminal from the menu worked. The [user session](20261223T1000Z-archvm-rc1-live/uefi/guest.png) showed uid 1000, user_t, release, SELinux Enforcing, a tmpfs at /run/archvm/ram, overlay root, active Tor and zero failed systemd units. The README says “no su”. The file /usr/bin/su existed with mode 0755 and no setuid bit. This check did not attempt privilege escalation.
4. QMP system_powerdown resulted in guest-shutdown and exit status 0.

## Investigating the UEFI network result

Run `tools/archvm-leakcheck "$d/guest.pcap" --relays "$relays"` with the same-day relay list from the P13 P7 rerun. The [raw verdict](20261223T1000Z-archvm-rc1-live/uefi/leak.txt) counted 69,723 frames, 15,445 outgoing TCP frames to three listed relay addresses and two violations. Both [IPv6 frames](20261223T1000Z-archvm-rc1-live/uefi/ipv6.txt) preceded DHCP by about 14 seconds. They were an ICMPv6 multicast listener report and neighbor solicitation to link-local multicast. There were no direct DNS or other off-list connections reported.

For a firmware-only control, use a fresh copy of OVMF variables, the same QEMU NIC and no disk or CD. The timeout ends the control after nine seconds.

```sh
d=$(mktemp -d)
cp /usr/share/OVMF/OVMF_VARS_4M.fd "$d/vars.fd"
timeout 9 qemu-system-x86_64 -enable-kvm -machine q35 -cpu host -smp 2 -m 1024 \
  -nodefaults -no-reboot -display none -boot d \
  -drive if=pflash,format=raw,readonly=on,file=/usr/share/OVMF/OVMF_CODE_4M.fd \
  -drive if=pflash,format=raw,file="$d/vars.fd" -device virtio-vga \
  -device virtio-keyboard-pci -device virtio-tablet-pci -device virtio-rng-pci \
  -netdev user,id=n0,ipv6=off,restrict=on -device virtio-net-pci,netdev=n0 \
  -object filter-dump,id=f0,netdev=n0,file="$d/control.pcap"
tcpdump -nne -r "$d/control.pcap" ip6
```

The [control](20261223T1000Z-archvm-rc1-live/uefi/control.txt) produced the same two Ethernet frames, byte for byte, excluding pcap record headers. This points to OVMF. The capture shows local multicast on the virtual link and gives no evidence of application data leaving through IPv6. The strict checker still flags both frames. Raw captures stay outside Git.
