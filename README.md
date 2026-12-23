# archvm

An amnesic live system that runs only in RAM as a QEMU/KVM guest. Everything it does goes through Tor, and it carries a
fixed set of programs: LibreWolf, Electrum, Monero, Psi+, a Tox client in a container, GPA, a text editor, a terminal and
the OpenSSH client. archvm is a fork of [hardarch](https://github.com/cyberanchor/arch-linux/tree/main) (hardened Arch Linux)
and lives on the branch `archvm`.

**Status** The [P1 guest kernel boot test](reports/20261221T1905Z-archvm-kernel-boot.md) passed with a temporary
initramfs. The full RAM image still needs the P2 initrd. The plan is [docs/archvm/PLAN.md](docs/archvm/PLAN.md).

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
- **Desktop:** trimmed XFCE: Whisker menu, RU/EN, dark background, a Tor menu in the panel. LibreWolf, Psi+ and Tox each run
  in their own nested X server.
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

## Building (when P2 is done)

On the build server, as root, from `/opt/arch-linux`:

```
tools/archvm-kernel.sh
tools/repo-build.sh --target archvm --kernel archvm
make vmimage FLAVOUR=release REPO=archvm-archvm
```

The repository name follows `<target>-<kernel>`. The archvm target defaults to the guest kernel and its matching
LKRG from `/srv/hardarch/pkgs/archvm/`. Check `repo/INVENTORY-archvm.txt` and `repo/archvm-archvm/MISSING.txt`
under `/srv/hardarch/` for unresolved packages before building the image.

The output goes to `/srv/hardarch/work/archvm/`. `FLAVOUR=debug` builds an image that is clearly marked: it has a root
console and debug tools.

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
