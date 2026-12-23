# archvm RC2: Log Out dead end (KI-AV-063), fix and rebuild (2026-12-23)

**Finding confirmed and fixed. RC2 ISOs rebuilt and re-signed; nothing published.** Evidence: [20261223T1530Z-archvm-rc2-logout/](20261223T1530Z-archvm-rc2-logout/) (`before-fix/`, `after-fix/`: `results.txt`, `guest.txt`, screenshots; no pcaps or serial logs).

## Finding (Codex change `d3ca19c`: panel actions with `+logout`; Whisker and right-click menus also offer Log Out)
Nobody had tested Log Out. On the RC2 debug ISO (`test/archvm-session.sh`, run before the fix, `before-fix/`):
- `xfce4-session-logout --logout` as the desktop user: rc 0. LightDM log: `Session pid=371: Exited with return value 0` at +13.6 s, `Seat seat0: Stopping display server`, then `Active display server stopped, starting greeter`; `Session pid=910: Started with service 'lightdm', username '(null)'`. **No autologin.**
- Screenshot `before-fix/after-logout-30.png`: `lightdm-gtk-greeter` with a username and a password field (only a power icon in the panel). The desktop user has no password and `greeter-hide-users`/no manual login are set, so nothing could log in. 12 polls over 120 s: greeter stayed, no `xfce4-panel`. In an amnesic VM the only way out was the power icon (not tested) or killing the VM.
- Cause: `autologin-user-timeout=0` makes LightDM autologin only when the seat starts, not after a session ended.

## Fix (`0b10760`)
`overlay-archvm/rootfs/etc/lightdm/lightdm.conf.d/50-archvm.conf`: `autologin-user-timeout=1`. The greeter starts and logs `user` in again by itself after about 1 s (first via an experiment inside the running debug VM, then in the rebuilt image). `vmimage/assert-image.sh` has a new check (99 `assert ok`, 0 `assert FAIL` over the three builds). Option (a) of the task worked, so no `session-cleanup-script`, no SELinux change and no change to the panel actions.

## Test (`test/archvm-session.sh`, new; commits `34405b7`, `e45a31f`)
Debug ISO, SELinux enforcing, root console on ttyS0, QMP screendump:
- `logout` (default): new `xfce4-panel` pid after the logout, no greeter process, new session usable (`id -Z` = `user_u:user_r:user_t:s0`), no new AVC denial (diff against the pre-logout list; dontaudit-class records of the debug image and the KI-AV-062 xfdesktop/gmain records are filtered as in p3-p4-p6). Before the fix the same assertion fails (`before-fix/results.txt`).
- `--only restart`: `xfce4-session-logout --reboot --fast` ends with `reboot: Restarting system`; `archvm-run` uses `-no-reboot`, so QEMU exits (the first version of the test judged by boot messages and failed; fixed in `e45a31f`).
- `--only shutdown`: `--halt --fast`, QEMU exits after 8 s.

## Rebuild
Moved first: the unsigned/signed RC2 files of the first build to `/srv/hardarch/archvm/iso-old-rc2a/` (`iso/`, `iso-releasetest/`); `iso-rc1/` untouched. `ARCHVM_VERSION=rc2 make vmiso FLAVOUR=release|debug|release TESTCONSOLE=1 REPO=archvm-archvm` in `/opt/arch-linux-wt/archvm-rc2` (now detached at `e45a31f`, synced by bundle through usa); `vmrepo` not rebuilt (no package changed).

| File | sha256 |
|---|---|
| `iso/archvm-rc2-20261223-x86_64.iso` (release) | `14dbcbd2aa640cc979a83da8cd2b88b6239e00d8993d9d5f91b62ebeb8eb7096` |
| `iso/archvm-rc2-debug-20261223-x86_64.iso` | `d06c2f41ddbd0bd68d9043de84a57de99fabb3fe9946527d876716161fc27c3f` |
| `iso-releasetest/archvm-rc2-RELEASETEST-NEVERSHIP-20261223-x86_64.iso` | `b1f8d52daddbd28626647a09d44135688684829e609d38bd1471810f5bddfeb5` |

`SHA256SUMS` (release + debug), `SHA256SUMS.asc` re-signed on workserver with `62A0 1672 3CDB E150 278B  7E1B D3F2 68C5 4320 B4EB`; verified in an empty keyring (good signature, fingerprint as above), `sha256sum -c` OK; `archvm-signing-key.asc` byte-identical to the RC1 key. The ISO hashes were unchanged before and after the suites (`iso-hashes-*.txt`). The earlier RC2 hashes in [20261223T1447Z-archvm-rc2.md](20261223T1447Z-archvm-rc2.md) are superseded.

## Results on the rebuilt ISOs
| Suite | ISO | Result |
|---|---|---|
| `archvm-iso-boot.sh` BIOS / UEFI | debug | 20 / 20, 20 / 20 |
| `archvm-iso-boot.sh --flavour release --noserial` | release; release-test | 5 / 5; 5 / 5 |
| `archvm-p3-p4-p6.sh` | debug | 51 / 51 (leak check final: 3 194 frames, 847 TCP to 3 relays, **0 violations**) |
| `archvm-release-checks.sh` | release-test | 36 / 36 (3 393 frames, 971 TCP to 3 relays, **0 violations**) |
| `archvm-tormenu.sh` | debug | 11 / 11 |
| `archvm-release-avc.sh` | release | 6 / 6, 0 denials (the greeter pass at boot adds none) |
| `archvm-kvmguest.sh` A / B | debug | 7 / 7, 9 / 9 |
| `archvm-session.sh` logout / restart / shutdown | debug | 7 / 7, 4 / 4, 4 / 4 |

## Not done / not tested
- Log Out through the panel button or the menus with real mouse clicks: the test calls `xfce4-session-logout --logout`, the program every entry runs (panel actions plugin and Whisker `command-logout`); the click path itself was not driven.
- P7 (apps) not rerun: only a LightDM setting changed, no package, policy or application file. Clipboard suite (`archvm-clip.sh`) not rerun either.
- The greeter's own power icon was not tried before the fix.
- A greeter frame of about 1 s is visible before each autologin (also at boot); not measured on a real display.
- No GitHub release, tag or upload.
