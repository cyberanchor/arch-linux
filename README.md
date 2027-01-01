# archvm

An amnesic live system that runs only in RAM as a QEMU/KVM guest. Everything it does goes through Tor, and it carries a
fixed set of programs: LibreWolf, Electrum, Monero, Psi+, a Tox client in a container, GPA, a text editor, a terminal and
the OpenSSH client. archvm is a fork of [hardarch](https://github.com/cyberanchor/arch-linux/tree/main) (hardened Arch Linux)
and lives on the branch `archvm`.

**Status** Release candidate 2 (2026-12-23): bootable release and debug ISOs, built from a signed package repository and tested in stock QEMU and a virt-manager-like setup (boot BIOS/UEFI, SELinux enforcing, kvm-clock, no traffic outside Tor, all programs). The ISOs are on the [releases page](https://github.com/cyberanchor/arch-linux/releases). Open issues are in [docs/archvm/KNOWN-ISSUES.md](docs/archvm/KNOWN-ISSUES.md), the plan in [docs/archvm/PLAN.md](docs/archvm/PLAN.md).

## What it is meant to be

- **RAM only.** The image is loaded into memory at start. Nothing is written to a disk, and the VM has no disk.
- **Tor for everything.**
  - Every program uses its own SOCKS port.
  - Every DNS name, `.onion` included, is resolved inside Tor.
  - An nftables kill switch drops everything else and raises a desktop alert.
- **Hardening of hardarch.**
  - The hybrid kernel: SLAB_VIRTUAL, OpenPaX, IPE and dm-verity, LKRG.
  - SELinux enforcing; hardened_malloc for the whole system.
  - No root: no sudo, no su, no setuid programs.
  - Left out because they load a small VM: Tetragon, AIDE and the monitoring stack.
- **No time sync.** The user confirms or sets the clock, and only then does Tor start.
- **Desktop:** trimmed XFCE: Whisker menu, RU/EN, dark background, a Tor status item in the panel that opens Tor Controls (New circuits, Restart, Stop, Clock).
  LibreWolf has three menu entries (Hardened, Hardened with WebAssembly, Strict), each with a fresh RAM profile.
  qTox runs in a confined container (`container_t`, no network) that reaches Tor only through a unix socket.
- **Host:** stock, unpatched QEMU. A launcher (`tools/archvm-run`, phase P5) starts the VM with virtio devices only. It also
  gives a bidirectional clipboard and file channel (`archvm-clip`, phase P8).

## Layout

| Path | Content |
|---|---|
| `docs/archvm/` | Requirements, research, plan, known issues of archvm |
| `packages/archvm-*.txt` | Package lists of the guest image |
| `overlay-archvm/rootfs/` | Files copied over the image (drafts are marked in their header) |
| `vmimage/` | Image build: `build-vmimage.sh`, `customize.sh` |
| `archvm.mk` | `make vmimage`, included by the `Makefile` |
| everything else | Shared with hardarch (`main`): kernel, SELinux, world pipeline, signed repository |

## Building

On the build server, as root, from `/opt/arch-linux`:

```
tools/archvm-kernel.sh
make vmrepo
make vmiso FLAVOUR=release REPO=archvm-archvm
```

The repository name follows `<target>-<kernel>`. The archvm target defaults to the guest kernel and its matching
LKRG from `/srv/hardarch/pkgs/archvm/`. Check `repo/INVENTORY-archvm.txt` and `repo/archvm-archvm/MISSING.txt`
under `/srv/hardarch/` for unresolved packages before building the image.

The output goes to `/srv/hardarch/work/archvm/`. `FLAVOUR=debug` builds an image that is clearly marked: it has a root
console and debug tools.

Verify the repository on the builder before and after creating the images. The verifier checks the pinned signer,
both database signatures, every package signature and digest, and each supplied image manifest.

```sh
python3 tools/archvm-verify-repo.py /srv/hardarch/repo/archvm-archvm/x86_64 keys/hardarch-repo.asc \
  /srv/hardarch/work/archvm/packages-release.txt /srv/hardarch/work/archvm/packages-debug.txt
```

## Running

Verify the download first. The checksums are signed with the archvm repository key
(`62A0 1672 3CDB E150 278B  7E1B D3F2 68C5 4320 B4EB`):

```
gpg --import archvm-signing-key.asc
gpg --verify SHA256SUMS.asc SHA256SUMS
sha256sum -c --ignore-missing SHA256SUMS
```

Then start it on a Linux host with KVM and stock QEMU (no root needed):

```
tools/archvm-run --ram 4096 archvm-rc2-20261223-x86_64.iso
```

`--firmware uefi` boots through OVMF, `--clip-socket PATH` opens the clipboard channel for `archvm-clip`. 4 GB of guest
RAM is the minimum with the browser (KI-AV-053). The debug ISO adds a root console and debug tools; use it only for
testing.

Other QEMU front ends (virt-manager, libvirt) work if the guest gets virtio input: the guest kernel has no USB and no
PS/2 mouse driver, so the default USB tablet gives no pointer (KI-AV-057). In the domain XML use

```
<input type="tablet" bus="virtio"/>
<input type="keyboard" bus="virtio"/>
```

Use `<cpu mode="host-passthrough" migratable="off"/>`: with a named CPU model QEMU does not offer the guest
PV spinlocks (KI-AV-059), and without invtsc the clock is less stable. 2-4 vCPUs are enough.

## Branch maintenance

`main` is merged into `archvm` regularly, so that kernel, QEMU and SELinux fixes arrive here. archvm adds its own files and
does not delete shared ones. `.gitattributes` keeps this README on merges; each clone needs the merge driver once:

```
git config merge.ours.driver true
```

## Contributors

- [cyberanchor](https://github.com/cyberanchor): owner, design decisions, testing.
- Codex (OpenAI): independent audits, browser work (LibreWolf modes, onion error pages), and confirmation of findings,
  including the libevent evdns crash reported as [libevent#1983](https://github.com/libevent/libevent/issues/1983).
- Claude (Anthropic): development, builds and tests.

Commits co-written with them carry `Co-authored-by` trailers.

## License

MIT, see [LICENSE](LICENSE). Ideas taken from Tails (GPL-3) are reimplemented; no Tails code is copied.
