# archvm update survey (20261222T1727Z)

Task: check all packages and the kernel for updates (archvm RC1 prep). Facts, no builds yet.

## Sources

- Arch databases: `https://archive.archlinux.org/repos/2026/12/22/{core,extra}/os/x86_64/*.db`, fetched through Tor on the build server (core 131220 B, extra 9167363 B). Old snapshot: `/srv/hardarch/world/SNAPSHOT` = 20261128-133935.
- Baseline for the comparison is `$W/bases.txt` (632 pkgbases), not the old snapshot dbs: bases.txt already carries 4 newer versions than the old dbs (expat 2.11.0, openssl-3 3.5.10, qemu 11.1.4, xz 5.8.5).
- Result: **103 of 632 pkgbases changed**, 97 to rebuild (6 excluded: librewolf is handled separately; ffmpeg, sdl2-compat, sdl3, shaderc, x265 have no world status, i.e. are not part of the archvm world since the ffmpeg chain was removed, KI-AV-018). None of the 632 bases is gone from the repos.
- 12 of the changed bases carry a patch script in `world/patches/` (gstreamer, libgcrypt, libgpg-error, librsvg, llvm, mesa, nss, protobuf, qemu, xorg-server, linux-tools, librewolf); each must be checked against the new PKGBUILD.
- Existing world status: 615 ok/fallback, 1 fail (libsamplerate 0.2.2-3, rc=4, unchanged, pre-existing), 16 bases without status (the ffmpeg chain).

## Toolchain / ABI relevant

| base | change | note |
|---|---|---|
| glibc | 2.44+r78+gfcfb867c58ab-1 -> 2.44+r95+ga19add984c22-1 | libc 2.44 patch level r78->r95 (same soname, same 2.44.x) |
| libcap-ng | 0.9.6-1 -> 1.0-1 | 0.9.6->1.0 (major version) |
| libffi | 3.8.1-1 -> 3.8.3-1 | 3.8.1->3.8.3 (shared lib, python/glib) |
| libgcrypt | 1.12.4-1 -> 1.12.5-1 | 1.12.4->1.12.5 |
| libgpg-error | 1.61-1 -> 1.62-1 | 1.61->1.62 |
| libunistring | 1.4.2-1 -> 1.5-1 | 1.4.2->1.5 (soname change possible) |
| libxslt | 1.1.45-3 -> 1.1.45-5 | pkgrel rebuild |
| linux-api-headers | 7.3-1 -> 7.4-1 | 7.3->7.4 headers (build-time) |
| llvm | 23.1.5-1 -> 23.1.7-4 | 23.1.5->23.1.7 (llvm-libs consumers: mesa, spirv) |
| mesa | 1:26.3.1-3 -> 1:26.3.2-2 | 26.3.1-3->26.3.2-2 |
| openssl | 4.1.0-1 -> 4.1.1-1 | 4.1.0->4.1.1 |
| pcre2 | 10.49-1 -> 10.50-1 | 10.49->10.50 |
| protobuf | 36.1-1 -> 37.1-1 | 36.1->37.1 (soname change likely: dependents) |
| protobuf-c | 1.5.2-15 -> 1.5.2-18 | pkgrel rebuild |
| qemu | 11.1.4-1 -> 11.2.0-1 | 11.1.4->11.2.0 (minor series) |
| spirv-tools | 1:1.4.363.0-1 -> 1:1.4.370.0-1 | 1.4.363->1.4.370 |
| sqlite | 3.54.1-1 -> 3.55.0-1 | 3.54.1->3.55.0 |
| systemd | 262.2-1 -> 262.3-1 | 262.2->262.3 |
| xorg-server | 21.1.26-1 -> 26.1.0-4 | 21.1.26->26.1.0 (new version scheme, large jump) |
| vulkan-icd-loader | 1.4.363.0-1 -> 1.4.370.0-1 | 1.4.363->1.4.370 |
| glslang | 1:1.4.363.0-1 -> 1:1.4.370.0-1 | 1.4.363->1.4.370 |
| mbedtls3 | 3.6.7-1 -> 3.6.8-1 | 3.6.7->3.6.8 |
| python-cryptography | 50.0.2-2 -> 51.0.1-1 | 50->51 (Rust, links openssl) |
| qt6-base | 6.12.1-1 -> 6.12.1-2 | pkgrel only (6.12.1-2) |

Unchanged and therefore no full rebuild reason: gcc 16.2.1+r23+gd564253eb6c8-1, binutils 2.47-4, python 3.14.10-1, icu 78.3-1, gtk4 4.24.2-1, gtk3, glib2 (not in the list), rust is not a base. glibc moves only within 2.44 (git snapshot r78 -> r95, same soname); llvm 23.1.5 -> 23.1.7 is a patch release.

## All changed bases

| base | old (bases.txt) | new (2026-12-22) | flags |
|---|---|---|---|
| audit | 4.2.1-1 | 4.2.2-1 | security |
| crun | 1.31-1 | 1.32-3 | security |
| cups | 2:2.4.20-2 | 2:2.4.21-1 | security |
| curl | 8.23.0-2 | 8.24.0-1 | security |
| dnsmasq | 2.93-1 | 2.93-2 | security |
| gawk | 5.4.1-1 | 5.4.2-1 | security |
| glibc | 2.44+r78+gfcfb867c58ab-1 | 2.44+r95+ga19add984c22-1 | toolchain/ABI, security |
| gstreamer | 1.28.9-3 | 1.28.10-2 | patch script |
| gtk-vnc | 1.6.0-1 | 1.6.1-1 |  |
| krb5 | 1.22.2-2 | 1.22.5-1 | security |
| libcap-ng | 0.9.6-1 | 1.0-1 | toolchain/ABI |
| libdisplay-info | 0.3.0-1 | 0.4.0-1 |  |
| libffi | 3.8.1-1 | 3.8.3-1 | toolchain/ABI, security |
| libgcrypt | 1.12.4-1 | 1.12.5-1 | toolchain/ABI, security, patch script |
| libglvnd | 1.7.0-3 | 1.7.1-1 |  |
| libgpg-error | 1.61-1 | 1.62-1 | toolchain/ABI, security, patch script |
| libgtop | 2.41.4-1 | 2.41.5-1 |  |
| libinput | 1.32.0-2 | 1.33.1-1 | security |
| libnghttp2 | 1.71.0-1 | 1.72.0-1 | security |
| libnghttp3 | 1.19.0-1 | 1.20.0-1 | security |
| libngtcp2 | 1.26.0-2 | 1.27.0-1 | security |
| libnvme | 1.16.2-3 | 1.17-1 |  |
| libpcap | 1.11.0-1 | 1.11.1-1 | security |
| libpciaccess | 0.19-1 | 0.19.1-1 |  |
| librsvg | 2:2.63.4-1 | 2:2.63.5-1 | patch script |
| libslirp | 4.9.7-1 | 4.9.8-1 | security |
| libsoup3 | 3.8.1-1 | 3.8.2-1 | security |
| libunistring | 1.4.2-1 | 1.5-1 | toolchain/ABI, security |
| libvirt-python | 1:12.9.0-1 | 1:12.10.0-1 |  |
| libwacom | 2.20.0-1 | 2.20.1-1 |  |
| libxfce4ui | 4.20.2-1 | 4.20.3-1 |  |
| libxfce4windowing | 4.20.7-1 | 4.20.7-2 |  |
| libxkbcommon | 1.13.2-1 | 1.13.3-1 | security |
| libxslt | 1.1.45-3 | 1.1.45-5 | toolchain/ABI, security |
| linux-api-headers | 7.3-1 | 7.4-1 | toolchain/ABI |
| llvm | 23.1.5-1 | 23.1.7-4 | toolchain/ABI, patch script |
| mesa | 1:26.3.1-3 | 1:26.3.2-2 | toolchain/ABI, security, patch script |
| mpg123 | 1.33.7-1 | 1.34.1-1 | security |
| nano | 9.3-1 | 9.4-1 | security |
| ndctl | 85-1 | 86-1 |  |
| nss | 3.134-1 | 3.135-1 | security, patch script |
| openssl | 4.1.0-1 | 4.1.1-1 | toolchain/ABI, security |
| pango | 1:1.58.2-1 | 1:1.59.0-1 |  |
| passt | 2026_10_02.cba3570-1 | 2026_12_04.a39d958-1 | security |
| pcre2 | 10.49-1 | 10.50-1 | toolchain/ABI, security |
| pcsclite | 2.5.4-1 | 2.5.5-1 | security |
| polkit | 128-1 | 128-2 | security |
| procps-ng | 4.0.7-1 | 4.0.8-1 | security |
| protobuf | 36.1-1 | 37.1-1 | toolchain/ABI, security, patch script |
| protobuf-c | 1.5.2-15 | 1.5.2-18 | toolchain/ABI |
| pygobject | 3.58.1-1 | 3.58.2-1 |  |
| qemu | 11.1.4-1 | 11.2.0-1 | toolchain/ABI, security, patch script |
| snowball | 3.2.0-1 | 3.2.1-1 |  |
| spice-gtk | 0.43-2 | 0.43-3 |  |
| spirv-tools | 1:1.4.363.0-1 | 1:1.4.370.0-1 | toolchain/ABI |
| sqlite | 3.54.1-1 | 3.55.0-1 | toolchain/ABI, security |
| systemd | 262.2-1 | 262.3-1 | toolchain/ABI, security |
| tdb | 1.4.15-2 | 1.4.16-1 |  |
| thunar | 4.20.10-1 | 4.20.11-1 |  |
| udisks2 | 2.12.0-1 | 2.12.1-1 | security |
| upower | 1.91.5-1 | 1.91.6-1 | security |
| vte3 | 0.84.2-1 | 0.84.3-1 |  |
| which | 2.25-1 | 2.26-1 |  |
| xf86-input-libinput | 1.5.0-1 | 1.5.0-3 | security |
| xfce4-panel | 4.20.8-1 | 4.20.9-1 |  |
| xfce4-session | 4.20.4-1 | 4.20.5-1 |  |
| xfdesktop | 4.20.2-1 | 4.20.3-1 |  |
| xorg-server | 21.1.26-1 | 26.1.0-4 | toolchain/ABI, security, patch script |
| linux-tools | 7.3.6-1 | 7.4-1 | patch script |
| adwaita-icon-theme-legacy | 46.2-3 | 46.2-4 |  |
| archlinux-keyring | 20260909-1 | 20261204-1 | security |
| bash-completion | 2.18.0-1 | 2.19.0-1 |  |
| edk2 | 202608-1 | 202611-1 | security |
| hwdata | 0.412-1 | 0.414-1 |  |
| noto-fonts | 1:2026.11.01-1 | 1:2026.12.01-1 |  |
| python-certifi | 2026.10.23-1 | 2026.11.20-1 | security |
| python-idna | 3.20-1 | 3.22-1 |  |
| python-platformdirs | 4.14.9-1 | 4.15.1-1 |  |
| python-pyparsing | 3.3.3-1 | 3.3.4-1 |  |
| virt-manager | 5.1.0-4 | 5.1.0-5 |  |
| spandsp | 3.1.1-1 | 3.1.2-1 |  |
| vulkan-icd-loader | 1.4.363.0-1 | 1.4.370.0-1 | toolchain/ABI |
| wireplumber | 0.5.19-1 | 0.5.21-1 |  |
| xdg-desktop-portal | 1.22.1-2 | 1.22.2-1 |  |
| ffmpeg | 2:9.1-2 | 2:9.1-4 | not in world (no status, ffmpeg chain removed, KI-AV-018) |
| glslang | 1:1.4.363.0-1 | 1:1.4.370.0-1 | toolchain/ABI |
| libplacebo | 7.387.0-1 | 7.387.0-2 |  |
| librewolf | 161.0.0_1-1 | 162.0.1_1-3 | patch script, SKIP (handled separately) |
| librist | 0.2.20-1 | 0.2.21-1 |  |
| mbedtls3 | 3.6.7-1 | 3.6.8-1 | toolchain/ABI, security |
| pyqt6 | 6.12.1-2 | 6.12.2-1 |  |
| python-cryptography | 50.0.2-2 | 51.0.1-1 | toolchain/ABI, security |
| python-dnspython | 1:2.9.1-1 | 1:2.9.2-1 | security |
| python-jsonpatch | 1.48-1 | 1.49-1 |  |
| python-pyqt6-sip | 13.13.1-1 | 13.13.2-1 |  |
| python-qrcode | 8.2-2 | 8.3.1-1 |  |
| qt6-base | 6.12.1-1 | 6.12.1-2 | toolchain/ABI |
| sdl2-compat | 2.32.74-1 | 2.32.76-1 | not in world (no status, ffmpeg chain removed, KI-AV-018) |
| sdl3 | 3.4.20-1 | 3.4.22-1 | not in world (no status, ffmpeg chain removed, KI-AV-018) |
| shaderc | 2026.4-1 | 2026.5-1 | not in world (no status, ffmpeg chain removed, KI-AV-018) |
| tor | 0.4.9.17-1 | 0.4.9.18-1 | security |
| unbound | 1.26.2-2 | 1.26.3-1 | security |
| x265 | 4.3-1 | 4.4-1 | not in world (no status, ffmpeg chain removed, KI-AV-018) |

## Security-relevant in the delta

tor 0.4.9.17 -> 0.4.9.18, openssl 4.1.0 -> 4.1.1, nss 3.134 -> 3.135, curl 8.23.0 -> 8.24.0, krb5 1.22.2 -> 1.22.5, libgcrypt/libgpg-error, nghttp2/nghttp3/ngtcp2, systemd 262.3, xorg-server 21.1.26 -> 26.1.0, mesa 26.3.2, python-cryptography 51.0.1, python-certifi 2026.11.20, libsoup3 3.8.2, libpcap 1.11.1, polkit 128-2, qemu 11.2.0, unbound 1.26.3, mbedtls3 3.6.8, libxslt, cups 2.4.21, audit 4.2.2, sqlite 3.55.0, dnsmasq 2.93-2, libslirp 4.9.8, passt, pcre2 10.50, archlinux-keyring 20261204. electrum (4.8.3-1), monero and monero-gui (0.18.5.4-2), 7zip, openssh, sudo, gnutls are unchanged.

## Kernel

- Current: `linux-hardened-custom 7.3.6.hardened1` (pkgver in `pkgbuilds/linux-hardened-custom/PKGBUILD`; `tools/archvm-kernel.sh` hard-codes `KV=7.3.6`, reuses the sources that `make sources` put in `/srv/hardarch/pkgbuilds/linux-hardened-custom`, adds the 3 hybrid patch series, `kconfig/apply.sh archvm`, builds LKRG against the tree).
- linux-hardened releases (github.com/anthraxx/linux-hardened, through Tor): newest **v7.3.10-hardened1** (2026-12-21); earlier 7.3.9 and 7.3.8 (2026-12-16). Other series: 6.18.69, 6.12.123, 6.6.166, 6.1.196. Arch's `linux-hardened` package in the db: 7.3.9.hardened1-2.
- kernel.org: stable 7.4, mainline 7.4, stable 7.3.10. linux-hardened has no 7.4 release yet (the Arch db has linux-api-headers 7.4 already). **Target: 7.3.10.hardened1 (same series).** 7.4 is an option once anthraxx publishes v7.4-hardened1; the hybrid patches (slab-virtual, openpax) are ported to 7.3.6 and would need porting again.
- LKRG: pinned commit 0ec24e8 ("FTBFS with kernel 7.4", tag v1.0.1 is older). Upstream main (lkrg-org/lkrg) is 16 commits ahead, head 14b2dcc (2026-12-21): seccomp inheritance guard, sysctl/notifier unload order, usermode-helper process enrolment (touches p_call_usermodehelper.c, where our PKGBUILD patch adds /sbin/reboot), time-namespace exec handling, work-queue fixes. Plan: try 14b2dcc, check that the `prepare()` patches still apply and that the module loads in the boot test; fall back to 0ec24e8 if not, and report.

## Update plan

- New snapshot: `20261222` (db date of the archive snapshot 2026/12/22), directory `$W/snap-20261222` next to the old one; image `localhost/hardarch-world:20261222`. The scripts get `SNAP`, `BASES` env overrides (default unchanged), so the old snapshot and the running LibreWolf build stay untouched until cut-over.
- Delta rebuild set: 97 bases (the table above without librewolf and the 5 not-in-world bases). **Full rebuild not needed:** gcc, binutils, python, icu, gtk and glib are unchanged; glibc and llvm are patch-level; openssl 4.1.1 and protobuf 37.1 are the ones with dependents, the Arch pkgrel-only rebuilds (protobuf-c, libxslt, xf86-input-libinput, libxfce4windowing, polkit, libplacebo) are already in the list. Recommendation: delta only.
- Kernel: 7.3.10.hardened1 + LKRG (14b2dcc if it works), same config, report new/changed Kconfig symbols, boot test as in reports/20261221T1905Z-archvm-kernel-boot.md. Old kernel packages are kept.
- Order: network and metadata now; only light builds (<= 4 GB, one at a time) while the LibreWolf 162 container runs; heavy builds (llvm, qemu, glibc, mesa, systemd, xorg-server, openssl, nss) after it is gone.
