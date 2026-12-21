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
| KI-AV-007 | 2026-12-21 | kernel | Planned virtio NIC, input and native display drivers unavailable | inherited hybrid configuration | open: owner decision (PLAN.md A10 correction) | align device list and kernel before P1 |
| KI-AV-008 | 2026-12-21 | overlay | Guest root and /etc inherit checkout modes | archive copy preserves modes | fixed 9790ec5 | install files with explicit modes |
| KI-AV-009 | 2026-12-21 | build | Missing app list still yields an image in the model | process substitution hides reader failure | fixed 18c753c | check all selected inputs before pacstrap |
| KI-AV-010 | 2026-12-21 | build | Release accepts a testfill hybrid repo | shared directory and unchecked MODE | fixed 49edbfc (archvm side; tools/repo-build.sh still shares the directory) | distinguish test artifacts and check repo mode |
| KI-AV-011 | 2026-12-21 | build | Multiple installed kernels can select the wrong one | first directory chosen | fixed 935b902 | require one matching kernel and LKRG tree |
| KI-AV-012 | 2026-12-21 | debug | P0 banner promises a root console | console belongs to P2/P3 | fixed 8d7f9ca | describe only implemented features |
| KI-AV-013 | 2026-12-21 | SELinux | Final resolver context unverified | only the chroot label pass is present | fixed a20632b (labels still to be checked in a real image) | check the guest file against policy after unmount |
| KI-AV-014 | 2026-12-21 | network | IPv6 draft differs from A2 | policy differs across chains | fixed 6c36fe6 (draft; IPv6 path untested) | reconcile and verify in P4 |
| KI-AV-015 | 2026-12-21 | network | Static profile and DHCP assumptions disagree | addressing decision incomplete | decided: DHCP (PLAN.md A11) | choose one profile for P4 |
| KI-AV-016 | 2026-12-21 | Tor | Dedicated dirmngr endpoint unspecified | C1 and torrc disagree | fixed cae68c6 (draft) | decide and test in P4/P7 |

See the [P0 defect report](P0-FINDINGS.md) for reproduction and acceptance criteria, and the
[engineering review](P0-ANALYSIS.md) for the full set of reports and evidence limits.
