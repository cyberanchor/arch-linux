# archvm: known issues

Same format as hardarch's `docs/KNOWN-ISSUES.md`. Prefix `KI-AV-`. Issues of the shared parts (kernel, SELinux policy,
build pipeline) stay in `docs/KNOWN-ISSUES.md` of `main`.

| ID | Date | Area | Issue | Cause | Status | Workaround |
|---|---|---|---|---|---|---|
| KI-AV-001 | 2026-12-21 | host | A guest-to-host escape lands in the host account that runs QEMU | the owner runs stock QEMU without libvirt/sVirt (PLAN.md A5) | by design | run QEMU under a separate host account; keep QEMU updated |
| KI-AV-002 | 2026-12-21 | tox / psi+ | No voice or video calls | the kernel has no sound (KI-FC-015 on `main`) | by design | none |
| KI-AV-003 | 2026-12-21 | browser | LibreWolf sends every site through one SOCKS class, so an exit relay can link the sites of a session; its fingerprint is not Tor Browser's | no per-site SOCKS credentials in LibreWolf (PLAN.md C8) | open | the A3 patch; until then one site per session for sensitive work |
| KI-AV-004 | 2026-12-21 | terminal | With the terminal in the release (A8) the user can run any program of the image | owner decision | open | IPE allows only binaries of the signed image (P10); `noexec` on /home and /tmp |
| KI-AV-005 | 2026-12-21 | tox / podman | Rootful `podman run` fails in Enforcing with `mkdir /sys/fs/bpf/crun: Permission denied` and no AVC | inherited: KI-RC4-001 on `main` | open | must be fixed before the Tox container (P7) |
| KI-AV-006 | 2026-12-21 | build | `make vmimage REPO=hardarch-hybrid` would miss packages that only archvm uses (tor, electrum, monero, monero-gui, xfce4-whiskermenu-plugin, xfce4-genmon-plugin, openbsd-netcat, 7zip, ...) | `tools/repo-assemble.py` (lines 212-217) builds the signed repo from hardarch's lists only | open | P2: a `kind` for the archvm lists in repo-assemble.py (and the world queue for their pkgbases); until then test builds without `--repo` |
