# archvm P0 engineering review

2026-12-21 · branch `archvm` · baseline `1b0a17c0fe0e9848792ab4906cdf5b00db08f7b8`

**The skeleton is suitable for offline packaging experiments. It cannot yet produce a bootable release.**
Resolve the device and repository choices before treating a serial boot as a desktop milestone. Four
packaging defects were reproduced under controlled inputs. The available local evidence shows no unexplained
change to tracked build inputs. It cannot establish intent or attest to a build server.

| Read next | Coverage |
|---|---|
| [Defect report](P0-FINDINGS.md) and [issue register](KNOWN-ISSUES.md) | KI-AV-007 through 016, priority, reproduction and acceptance criteria |
| [Builder and parameter history](P0-BUILDER.md) | Git comparison, hybrid settings, Make arguments and limits of the evidence |
| [Guest modules and release tools](P0-RELEASE.md) and [119 settings](P0-MODULES.tsv) | Boot stages, optional utilities, ping and diagnostic builds |
| [LibreWolf and qTox](P0-APPLICATIONS.md) | Impact assumptions, isolation checks with synthetic data and incident response |
| [Offline model](../../test/archvm-model.sh) | Repeatable package selection, overlay, kernel and SquashFS tests |

## System model

The review follows [PLAN.md](PLAN.md) in precedence order, with owner answers above the corrections and draft.
It covers the 24 paths changed against local main, with attention to the executable files, six manifests, three
configuration drafts and the shared scripts they depend on. Separate reviews checked kernel and build parameters,
network policy consistency and SELinux labeling.

| Stage | Input → output | What P0 establishes |
|---|---|---|
| Preparation | `make sync-archvm` → shared work area | Copies the shared tree and separate guest scripts and overlay. The build server must provide the builder container and packages. |
| Repository | world, own packages and matching kernel pair → pacman repo | Prepared separately. The package resolver has system and live targets only. |
| Image | package lists → pacstrap → overlay → customize → optional setfiles | Distinct roots for release and debug. The two flavours share temporary configuration, cache and repository keyring paths. Use sequential builds for this model. Concurrent builds were not tested. |
| Export | module directory and root → kernel, zstd SquashFS, package list | `vmimage/build-vmimage.sh:81–92` emits three files and a P2 notice. Successful exit does not establish bootability. |
| Boot and session | kernel and initrd → RAM root → services → desktop | No archvm initrd, launcher or running guest here. The hardarch installer hook is a reference for P2. |

## Offline experiment

Run as a regular user with GNU utilities, Bash and zstd-capable squashfs-tools.

```sh
bash -n vmimage/build-vmimage.sh
bash -n vmimage/customize.sh
make -n vmimage REPO=hardarch-hybrid
bash test/archvm-model.sh
bash test/archvm-model.sh --check
```

The last command intentionally returns **1** at the review baseline. The default produces observations and
returns 0 when the experiment completes. A missing required tool or failed control check is an error in either mode.
The test runs the real builder in a fresh shell with private temporary paths. GPG, package installation, mount
operations, chroot and the installed package query are fixtures. The config substitution, package filtering,
file copy, kernel selection, compression and extraction are real. Extraction skips xattrs for an unprivileged
user. No signature, installed dependency closure, SELinux xattr or boot result can be inferred from that fixture.

| Flavour | SELinux | Direct package requests | OpenSSH target | Recorded chroot calls |
|---|---|---:|---|---|
| release | on | 74 | openssh-selinux | bash, setfiles |
| release | off | 49 | openssh | bash |
| debug | on | 77 | openssh-selinux | bash, setfiles |
| debug | off | 52 | openssh | bash |

Debug adds exactly strace, lsof and tcpdump. Each control round-tripped torrc byte for byte. The negative
cases produced 65 requests with no app list, a release artifact from testfill, a wrong kernel with two candidates
and three inherited mode differences. These are four causes, tracked in KI-AV-008 through 011.

In a separate temporary copy, redirecting `/etc` writes and recording account commands for all four combinations
confirmed the en_US and ru_RU locale edits, the mode marker and the debug-only banner. Both modes requested
locked user and root accounts. Only release requested the nologin root shell. No real accounts were touched.

## Packages and repository coverage

Comparing the 74 direct requests with the union of `tools/repo-assemble.py` system and live targets yields
**11 additional names**. These are `7zip`, `electrum`, `gnupg`, `librewolf`, `monero`, `monero-gui`,
`openbsd-netcat`, `pinentry`, `tor`, `xfce4-genmon-plugin` and `xfce4-whiskermenu-plugin`.
The assembler also stages packages beyond the direct targets. Some names can arrive as dependencies.
KI-AV-006 therefore requires a separate resolution run for each supported guest against the actual repository.
Compare the installed manifest with the request list before making claims about omitted utilities.

## Network policy and service order

The three overlay files are drafts. The check below compares declared settings with the design. It provides
no observation of packets, no proof of anonymity and no conclusion about runtime leak absence.

| Function | Evidence in `overlay-archvm/rootfs/etc` | Remaining acceptance condition |
|---|---|---|
| Tor endpoints | `tor/torrc:16–22` declares distinct TCP ports 9050, 9150, 9152, 9153, 9154 and 9155 plus a Unix socket for Tox | Verify packaged client configuration, socket ownership and service readiness. Reconcile dirmngr. |
| DNS and virtual names | `nftables.d/archvm.nft:10–11` and `tor/torrc:25–29` agree on UDP DNS port 5353, virtual prefix 10.192.0.0/10 and TCP TransPort 9040 | Confirm resolver ownership, expected name resolution and a normal connection in the guest. |
| SSH | `ssh/ssh_config.d/50-archvm-tor.conf:4–8` agrees on 9155 | Local OpenSSH accepted the four options via `ssh -G -F none` and individual `-o` values for a name, onion-shaped name and IPv4 literal. Check Arch's include path and packaged nc separately. |
| IP policy | The inet input, output and forward filters declare drop defaults. Ordinary external ICMP Echo has no Tor transport. | Reconcile IPv6 and addressing policy in KI-AV-014/015. Check that installed policy treats TCP, UDP, DNS and IPv6 according to the approved requirements. |
| Startup | PLAN A7 requires time confirmation before Tor | P4 must load filtering before NetworkManager, then confirm the clock before Tor, and signal client readiness only after bootstrap. Record service order, policy status, counters and intended notifications in a guest test. |

The local nft 1.0.9 parser read the piped draft through EOF. Full check failed during netlink cache initialization
with insufficient privileges. Tor execution was unavailable. No rule was applied and no live traffic was sent.
P0 copies the files without wiring up the services. A complete policy test requires a working guest, a defined
addressing mode, normal workload observations during startup and shutdown, and independent confirmation
that loss of Tor leaves network access in the intended state.

## SELinux chain

- The 26 entries in `packages/archvm-selinux.txt` match the shared list except for `sudo-selinux`.
  Verify that the real repository contains both project policies. The shared bootstrap script at
  `selinux/build_hardarch.sh:268–271` names the Arch reference policy.
- `pkgbuilds/selinux-refpolicy-hardarch/config` selects enforcing and the hardarch store. Its install script
  creates the config link only if no configuration exists. Local modules are installed at priority 300 into
  the same store. All 12 .te and 6 .fc files in `selinux/modules` belong to the shared setup. Guest-specific
  domains, login mapping and port labels are P3/P4 work.
- The guest omits extraction of the ALPM relabel hook and runs setfiles explicitly. The shared builder restores
  the hook at `rootfs/build-rootfs.sh:77–78`. Decide whether the immutable guest should carry it. The guest
  builder treats setfiles failure as fatal and requests SquashFS xattrs. See KI-AV-013 for the remaining file check.
- P2 must check the final selected store, the real image labels and the tmpfs overlay. The shared hook
  `installer/live/initcpio/hooks/hardarch_live:140–189` illustrates policy loading. Verify Enforcing,
  `root_t` on the live root, `init_t` for PID 1 and the intended application contexts after login.
  Packaging policy files alone cannot establish runtime enforcement.

## Next decision

First align the hybrid kernel with the guest devices. Then resolve archvm packages and fix the four reproduced
builder defects. Require a real image, an initrd and a boot report before promoting P2. Run desktop, application
and isolation checks with disposable profiles before using any personal data.
