# World rebuild

Rebuild all x86_64 pkgbases of the system image (424 of 486) from Arch's own PKGBUILDs with the hardened flags.
All state lives in `/srv/hardarch/world` (override with `W=`); scripts run from the `world` worktree.

## Design
- **Frozen snapshot** `snap/{core,extra}/os/x86_64` (dbs from one `pacman -Sy`, date in `SNAPSHOT`). Package files needed by
  builds (depends+makedepends of all PKGBUILDs, transitive, plus base-devel) are pre-downloaded by one pacman process
  (`tools/world-snap-download.sh`, `tools/world-deps.sh`) and act as a local mirror. Builds depend only on Arch binaries
  of this one snapshot, so build order is irrelevant.
- **Image** `localhost/hardarch-world:<snapshot>` (`world/Containerfile`): base-devel, git, sudo, user `builder` (uid 1000);
  `world/pacman.conf` has `file:///snap/...` first (snap mounted ro), the two https mirrors as fallback.
- **Flags** `world/makepkg-hardarch.conf` -> `/etc/makepkg.conf.d/zz-hardarch.conf` (-march=x86-64-v3, FORTIFY=3, CET,
  frame pointers, auto-var-init=zero, zero-call-used-regs, strict-flex-arrays=3, LTO). `world/makepkg-fallback.conf`
  is identical without the last three flags (still v3); it is mounted over the drop-in for the retry.
- **PKGBUILDs** `tools/world-fetch.sh`: `git clone --depth 1 --branch <version tag>` from gitlab.archlinux.org into `pkg/<pkgbase>`
  (epoch `:` -> `-`, pkgctl name mapping). gitlab rate-limits (HTTP 429): 3-4 parallel jobs, backoff; rerun to fill gaps
  (`fetch/failures.txt`).
- **One build** `world/build-one.sh` in a fresh `podman run --rm` container: copy PKGBUILD dir, import `keys/pgp`, recv missing
  validpgpkeys, run `/opt/arch-linux/world/patches/<pkgbase>.sh` if present, `pkgrel` += `.1`,
  `makepkg -s --noconfirm --nocheck`, then the SHSTK check (every ELF must have `x86 feature: IBT, SHSTK`; globs in
  `patches/<pkgbase>.shstk-allow` are tolerated) -> `shstk/<pkgbase>.unmarked`. Packages go to `out/<pkgbase>/`, sources to shared `srcdest/`.
- **Scheduler** `tools/world-run.sh`: heavy lane (1 worker, 11g RAM / 16g swap) for big pkgbases, biggest first;
  2 light lanes (3g / 6g). A light build killed by OOM is requeued to heavy. A failed main build is retried once in a new
  container with the fallback flags. Deferred to the end of the heavy queue and only built if a patch exists:
  zstd gnutls b3sum glycin librsvg nss xorg-server mesa gstreamer lapack (else status `waiting-patch`).
  No renice anywhere.

## Run / resume
    tmux new -d -s world 'WT=/opt/arch-linux-wt/world /opt/arch-linux-wt/world/tools/world-run.sh'
    tmux attach -t world          # or: tail -f /srv/hardarch/world/run.log
Re-running skips pkgbases with status ok/fallback for the same version; fail/waiting-patch/interrupted ones are retried.
`world-run.sh <pkgbase>...` builds just those. Stop: Ctrl-C in tmux (kills the `world-*` containers).

## Reading status
    /opt/arch-linux-wt/world/tools/world-status.sh
- `status/<pkgbase>`: `ok|fallback|fail|building|waiting-patch|requeued-heavy|nofetch <seconds> <unmarked-count> <version> [...]`
- `logs/<pkgbase>.log` (main + fallback attempt), `reasons/<pkgbase>.txt` (tail of the failed main attempt), `shstk/<pkgbase>.unmarked`.
