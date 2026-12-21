# archvm: owner's requirements (2026-12-21)

archvm is a fork of hardarch on the branch `archvm`: a custom amnesic live image that runs only in RAM, only as a QEMU/KVM
guest, for a few fixed tasks. Hardening must be better than Tails. This file restates the owner's request; the decisions
come in the roadmap.

## Base
- Start from hardarch (this repository) and from the architecture and work of Tails (design, network, amnesia, tests).
- New branch `archvm` with its own README, code base and patches; in effect a fork. Remove whatever of hardarch it does not
  need.
- In-memory live OS only: no installer, no persistence by default. Runs as a QEMU VM; display over VNC or the KVM/SPICE
  console; clipboard between the VM and the host as a separate, custom channel that is convenient to use.
- Simple, stripped live image for specific tasks only.

## Software
- Tox client in a podman container.
- Electrum wallet.
- LibreWolf browser, must work through Tor, including .onion sites.
- Psi+ (XMPP client).
- GPA (GnuPG GUI).
- Monero client from getmonero.org, working through Tor.
- Occasionally a text editor.
- The owner's daily use: browser, wallets, Jabber/Tox clients, sometimes a text editor.

## Network
- All software goes through Tor. DNS goes through Tor. All name resolution of the whole system (every domain) goes through
  Tor; .onion resolves.
- nftables rules; a kill switch in nftables, plus monitoring of traffic leaks.
- A Tor switch menu in the panel.
- NetworkManager with systemd.
- No time synchronisation: the time is set manually ("remove time, everything is set by hand").

## Privilege and hardening
- Restrict root, ideally remove root entirely ("убираем рута вообще"); strict SELinux policies.
- hardened_malloc for the whole system from the start.
- Kernel: remove every module and subsystem that is not needed, including audio and video; the image only runs in QEMU.
- Remove from XFCE everything that could weaken security.
- Monitoring stacks (Grafana/Loki/Prometheus/...) can go, but Linux security alerts must stay and be convenient, especially
  for exploitation attempts and vulnerabilities.

## Desktop
- XFCE. Keyboard layout switch RU/EN, Whisker menu, Nautilus as file manager, solid dark desktop background.
- Customised right-click menu of XFCE.
- Remove audio and video from kernel and system.
- Usability and convenience matter: VNC or KVM display, a clipboard that works but stays separate.

## Process the owner asked for
1. Sonnet agents write the specification and an action plan and study Tails.
2. Everything is merged into one roadmap.
3. Claude reviews it for errors and problems; the final plan is written as an md file.
4. Implementation starts.

Project rules that apply: downloads go through Tor; every defect found becomes its own fix commit or a docs/KNOWN-ISSUES.md
entry; no passwords or private configs in the image or in git; everything in the repository is in English; Tails code is
GPL-3 and this repository is MIT, so take ideas, not code (anything copied keeps its GPL-3 notice in a separate directory).
