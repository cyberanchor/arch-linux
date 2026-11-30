# Live ISO test run, 2026-11-29

ISO: `hardarch-live-test-2026.11.29-x86_64.iso` (test build: ISO_TEST=1, serial console and an extra unattended-install entry).

| Test | Result | Evidence |
|---|---|---|
| Live, BIOS (syslinux menu, default entry) | password prompt, greeter, XFCE desktop; Permissive (KI-LIVE-001); failed units 0 (state degraded: sing-box has no config by design); LKRG loaded, lockdown integrity, modules_disabled 1, nft tables hardarch + hardarch_mon, 12 Tetragon policies, 8 images present without loading, 6 containers up, Prometheus and Loki listening | live-bios-checks.txt, live-bios-desktop.png |
| Live, UEFI (GRUB menu, default entry) | same | live-uefi-checks.txt, live-uefi-desktop.png |
| Live, copy to RAM (BIOS) | ISO ejected (`eject -f cd`), session and containers keep running | live-copytoram-checks.txt, live-copytoram-after-eject.png |
| Install, legacy (menu entry "TEST unattended install") then boot of the installed system | LUKS prompt, login, Enforcing, staff_u, LKRG, lockdown, failed units 0 | live-install-legacy.out |
| Install, UEFI | same, plus: no live user, no live units, imagestore mounted | live-install-uefi.out |
| TUI in Russian to the summary screen | reached (zram0 offered as a disk in the first run: fixed) | tui-ru/*.png |
| Live with an enforcing kernel | FAILS (KI-LIVE-001) | docs/KNOWN-ISSUES.md |
