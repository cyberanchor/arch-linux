# archvm: the owner's Tox setup on Tails (study of 2026-12-21)

The owner runs qTox on Tails in a rootless podman container. They supplied the scripts: an archive with `Containerfile`,
`seccomp-qtox.json`, `0-bootstrap.sh` .. `3-run-qtox.sh`, `backup_tox_v2.3.sh`, and a separate older `tox_backup.sh`
(v2.1). This file describes how that setup works, what was checked against the qTox source, and what archvm keeps or
changes. The scripts themselves are not copied into the repository.

qTox facts were checked against TokTok/qTox `master` on 2026-12-21; the latest release is v1.18.6 (2026-11-01).

## 1. How the setup works

| Step | Script | What it does |
|---|---|---|
| 0 | `0-bootstrap.sh` | After each Tails boot: installs podman, uidmap, passt and fuse-overlayfs from a saved `.deb` cache, runs step 1, loads the saved image `qtox-alpine.tar.zst` (or builds it), checks that profiles exist. `--save` stores the image and the `.deb` cache on persistent media |
| 1 | `1-setup-host.sh` | Host preparation: packages, `/etc/subuid` range for `amnesia`, `storage.conf` with fuse-overlayfs (the Tails root is overlayfs), removal of stale container state |
| 2 | `2-build.sh` | Downloads the Alpine 3.22 minirootfs, checks it against the `.sha256` from the same server, builds `localhost/qtox-alpine` rootless |
| 3 | `3-run-qtox.sh <PROFILE>` | Runs one container per profile; details below |
| - | `backup_tox_v2.3.sh` | `--backup`: `~/.config/tox` to 7z (LZMA2, -mx=9), sha256 file, base64 without line wraps, in `~/Downloads`, atomically via `*.part`. `--restore`: newest `*.7z`/`*.b64` by mtime, checksum if present, `7z t`, extraction into a temp dir that the EXIT trap removes, the old directory kept as `.bak_<stamp>`. Refuses to run while qTox runs |

The image (`Containerfile`): `FROM scratch` + Alpine minirootfs, switched to `edge` because `qtox` exists only in
`edge/testing`; packages `qtox`, `qt6-qtwayland`, `font-dejavu`; no Mesa (Qt raster backend), no icon theme; user `tox`,
UID 1000 (equal to `amnesia`); entrypoint `/usr/bin/qtox`.

The container (`3-run-qtox.sh`):
- `--network host`; qTox reaches Tor's SOCKS port 127.0.0.1:9050 on the host;
- `--userns keep-id`, `--user 1000:1000`;
- read-only root, tmpfs for `/tmp`, `/run/user/1000`, `/home/tox`; only `~/.config/tox` is mounted read-write;
- `--cap-drop ALL`, `no-new-privileges`, the custom seccomp profile, `label=disable`, `--pids-limit 256`,
  `--memory 1g`;
- display: the Wayland socket, or the X11 socket plus `.Xauthority`; audio commented out;
- qTox arguments: `--ipv6 off --udp off -P SOCKS5:127.0.0.1:9050 --profile <PROFILE>`.

The base64 step exists so that a profile backup can travel as text, through a clipboard, which is why the owner wants a
bidirectional clipboard in archvm.

## 2. Checked against the qTox source

1. **The command-line flags exist and they win.** `-I/--ipv6`, `-U/--udp`, `-L/--lan`, `-P/--proxy` are defined in
   `src/appmanager.cpp` (lines 451-466). `Settings::applyCommandLineOptions` runs after `loadPersonal`
   (`src/persistence/settings.cpp:410-412`), so the flags override what the profile has stored. With
   `-P SOCKS5:...` qTox also forces TCP and turns LAN discovery off (`settings.cpp:563-565`). The comment in the
   `Containerfile` ("the CLI flags were removed in 1.18.x") is wrong: only the old spelling `--IPv6`/`--UDP` is gone.
2. **The `qtox.ini` preset in `3-run-qtox.sh` has no effect.**
   - qTox reads `enableIPv6` and `forceTCP` from the `[Advanced]` group (`settings.cpp:292-296`); the preset writes them
     under `[General]`.
   - The proxy is a per-profile setting: group `[Proxy]` in `<PROFILE>.ini` (`settings.cpp:689-694`), not in `qtox.ini`.
   - `proxyType=2` is HTTP; SOCKS5 is 1 (`src/core/icoresettings.h`: `ptNone = 0, ptSOCKS5 = 1, ptHTTP = 2`).

   The setup is still safe because of finding 1, and on Tails because of the Tails firewall. But qTox started without
   the flags would use whatever the profile stored.
3. **The seccomp profile is an allow-by-default deny list** (`"defaultAction": "SCMP_ACT_ALLOW"`). It replaces podman's
   default profile, which is an allow list: every syscall not named, including those added by future kernels, is then
   allowed. The extra denials (io_uring, userfaultfd, `clone(CLONE_NEWUSER)`, `clone3` returning ENOSYS) are good, but
   they belong on top of the default allow list, not instead of it.
4. **`--network host`** gives the container the host's whole network namespace: every service on 127.0.0.1, not only
   Tor's SOCKS port. On Tails the firewall limits the damage; archvm should not depend on that.
5. **The minirootfs check is integrity, not authenticity.** The `.sha256` comes from the same server over the same
   connection. Alpine also publishes a detached GPG signature (`.asc`) for each release file. `edge` is rolling, so two
   builds give different images.
6. **Backup script (v2.3):**
   - restore picks the newest `*.7z` or `*.b64` in `~/Downloads` whatever its name, so any archive downloaded later in the
     browser would be taken; the pattern should be `tox_*.7z` / `tox_*.7z.b64`;
   - a `.7z` decoded from `.b64` stays in `~/Downloads`;
   - the 7z archive is not encrypted; `<profile>.tox` and the history database are encrypted only if the profile has a
     password, while `qtox.ini`, `<profile>.ini` and avatars are plain text;
   - `~/tox_backup.sh` (v2.1) is older than `backup_tox_v2.3.sh` in the archive and lacks all v2.3 fixes.
7. Audio is off in the container; the archvm kernel has no sound either (KI-FC-015 on `main`), so Tox calls are not
   available.

## 3. What archvm keeps and changes

Kept: Alpine + qTox (TokTok) image, one container per profile, read-only root, tmpfs, `--cap-drop ALL`,
`no-new-privileges`, the extra seccomp denials, the qTox flags `--ipv6 off --udp off -P SOCKS5:...`, the 7z+base64
backup format so old backups restore.

Changed:

| Topic | Tails setup | archvm |
|---|---|---|
| Who runs podman | rootless, needs setuid `newuidmap` and user namespaces | rootful system unit `archvm-tox@<profile>.service`, started from the menu through a polkit rule limited to that unit; no setuid helpers, unprivileged user namespaces stay off |
| Network | `--network host` | `--network none`; Tor exposes a unix SocksPort, bind-mounted into the container; `socat` in the image listens on 127.0.0.1:9050 inside the container's own loopback. qTox cannot reach anything but Tor even if it ignores the proxy |
| SELinux | `label=disable` | `container_t` with its own MCS pair; the profile directory is labelled for it |
| Seccomp | allow-by-default deny list | podman's default allow list plus the extra denials |
| Display | host Wayland/X11 socket | the socket of its own Xephyr (PLAN.md C3) |
| Image | built on each Tails, or loaded from persistent media | built on the build server from a GPG-verified minirootfs with pinned package versions, shipped read-only inside the image |
| Profiles | restored from `~/Downloads` | `archvm-tox-backup` (a port of v2.3 with the fixes of 2.6) imports and exports through the clipboard/file channel; the profile directory lives in RAM |
| Preset | dead `qtox.ini` | none; the flags are the only source of the network settings |
