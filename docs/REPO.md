# The hardarch repository and building images from it only

Goal: the system and the ISO are built from the packages of one signed repository `[hardarch]`, without `core`/`extra`.
Packages come from three places (priority from top to bottom for the same name):

1. **own**: our pkgbuilds (x86_64 packages rebuilt with the hardening flags: `tools/own-build.sh`, `/srv/hardarch/own/out/<name>/`, pkgrel `+.1`, see "Own packages" in `docs/WORLD-BUILD.md`; older builds with standard flags stay in the pkgbuilds directories and lose on version) (`/srv/hardarch/pkgbuilds/*/`, `/srv/hardarch/src/selinux/*/`): `*-selinux`, `hardarch-config` etc. The kernel and LKRG (`linux-hardened-custom`, `-headers`, `lkrg-linux-hardened-custom`) do not come from there but from `/srv/hardarch/pkgs/<variant>/` (`--kernel gcc|clang`, default gcc: both variants share the package name, and the pkgbuilds directory holds whichever was built last). The Clang variant is experimental, see `docs/CLANG-LKRG.md`.
2. **world**: the Arch rebuild with the hardening flags (`/srv/hardarch/world/out/<pkgbase>/`, status `ok` or `fallback`), newest version of each name.
3. **any-snapshot**: `arch=any` packages from the frozen snapshot. Since 2026-11-29 all of them are rebuilt in world (65 pkgbases, see WORLD-BUILD.md), so INVENTORY should have no `any-snapshot` rows; the source stays as a fallback.

An `x86_64` package found in none of the three places is **MISSING**. The real repository does not build a working image
with them. Only with `--test-fill` are they added as unmodified snapshot binaries (**test images only**).

## Commands

    tools/repo-build.sh --inventory-only   # INVENTORY.txt only (what the images need and where it comes from)
    tools/repo-build.sh                    # /srv/hardarch/repo/hardarch/x86_64 (signed, gaps not filled)
    tools/repo-build.sh --test-fill        # /srv/hardarch/repo/hardarch-testfill/x86_64 + MISSING.txt (loud warning)
    tools/repo-build.sh --kernel clang     # kernel+LKRG from /srv/hardarch/pkgs/clang instead of gcc (default --kernel gcc)

Outputs next to the repository: `INVENTORY.txt` (`/srv/hardarch/repo/`), `MISSING.txt`, `hardarch-repo.asc`, `MODE` (`release` or `testfill`).
Packages in the repository directory are hard links to the world/pkgbuilds/snap files; signatures sit next to them (`*.pkg.tar.zst.sig`).
A rerun is idempotent: only new packages are signed, the database is recreated.

How `INVENTORY.txt` is built: the targets are the lists `packages/*.txt` (SELinux variant, as in `build-rootfs.sh`) and `installer/iso-packages.txt`
(live system); then `pacman -Sp` in the `hardarch-builder` container against a temporary repository database and the snapshot databases gives the full
dependency closure. Every name in the closure is classified as own / world / world-fallback / any-snapshot / MISSING
(for MISSING the reason is given: the world build status or "not in bases.txt").

## Signing key

The directory `/opt/arch-linux/private/repo-key/` (in `.gitignore` as `/private/`, mode 0700) holds a GnuPG home directory with an
ed25519 key without a passphrase. It is created on the first run. Public part: `keys/hardarch-repo.asc`. All packages are signed (separate
`.sig`) and so are the databases (`repo-add --sign`). The private key only ever goes into a temporary copy inside a throwaway container.
For real releases replace it with a key the owner keeps offline (see `docs/UPDATES.md`).

## Images

    podman exec hardarch-builder /build/rootfs/build-rootfs.sh --repo hardarch-testfill   # work/rootfs-hardarch-testfill.sfs
    podman exec hardarch-builder /build/installer/build-iso.sh  --repo hardarch-testfill   # iso/hardarch-testfill-<date>-x86_64.iso
    ISO=/srv/hardarch/iso/hardarch-testfill-*.iso installer/run-install-report.sh legacy testfill

`--repo NAME` (NAME = `hardarch` or `hardarch-testfill`): `pacstrap` and `mkarchiso` use the config `conf/pacman-pacstrap.conf.in`
(`[hardarch]` only, `SigLevel = Required DatabaseRequired`, keyring `work/NAME-gnupg` with only our key). The target system
gets `conf/pacman-target.conf` and its own keyring with the single hardarch key. A testfill image gets
`/usr/share/hardarch/TESTFILL`. Images without `--repo` are built as before.

## Shadow stack check

    python3 tools/shstk-closure.py /srv/hardarch/work/rootfs-hardarch-testfill --inventory /srv/hardarch/repo/INVENTORY.txt

Lists, per package, ELF objects without the SHSTK property, and the executables whose `DT_NEEDED` closure (including the loader)
contains such an object: for those glibc silently turns the shadow stack off. More: `docs/SHADOW-STACK.md`.
