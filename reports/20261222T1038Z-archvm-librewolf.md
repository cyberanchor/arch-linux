# LibreWolf package test on workserver

2026-12-22, 10:38–10:43 UTC · archvm `a6b61d9` · A12 and A13

**17/17 allocator and package checks passed. Five consecutive launches with the same profile
rendered the expected page. The project build of glycin decoded every screenshot under global preload.**

## Inputs

The build log recorded completion at 09:26 UTC after 6,944 seconds. The test used disposable Podman
containers with no external network, a private PID namespace, 6 GiB memory limit, 512 MiB shared memory
and a local Arch snapshot. The browser ran as an unprivileged user. Host vm.max_map_count was 1048576.

| Input | SHA-256 |
|---|---|
| LibreWolf 161.0.0_1-1.1 | `8641be46ec8cf9f680b7aaacdcb9d11334bc13e5723848b38303169a6770b496` |
| hardened-malloc 14-1.1 | `91ef4ed0a17796ab8a144cc2369b94e3133a6b057f8b6feeb1e05fa5978567b5` |
| glycin 2.2.6-2.1 | `bcbea6a4d23459901c9a6039d3bb20375e91151c1fd098073196a965f5b71d76` |
| hardarch-world:20261128-133935 image ID | `42e6e67063cdcd6ae37cc858530dbd43d3e8f0b5d99385f4595447dc01253500` |

## Allocator test at 10:38 UTC

Ran the [project test](../test/archvm-librewolf-malloc.sh) via its `--inside` entry point with the exact
archives mounted read-only. The test container used SYS_PTRACE for process map inspection, without
privileged mode. Five package checks passed. The package had no direct ffmpeg dependency, pacman had
no installed ffmpeg, vendor.js declared the preference false, the browser did not export malloc and the
launcher declared the preload. The test checks a default preference, not the effective preference of a user profile.

| Mode | Exit | Sampled PIDs mapping hardened_malloc | Parent and tab observed | PNG, JS marker and log |
|---|---:|---:|---|---|
| Global preload, direct binary | 0 | 6/6 | yes | pass |
| Launcher only | 0 | 7/7 | yes | pass |
| Both | 0 | 6/6 | yes | pass |

Every run logged `archvm-page done 200000`. Counts include sampled forkserver and RDD processes.
Process maps demonstrate library presence in those samples. They cannot establish the origin of every allocation.

## Independent rendering and image loading

The [repeat test](../test/archvm-librewolf-render.sh) uses both preloads and no extra container capabilities.
The browser creates 300,000 objects per launch, serializes and parses them, checks a sum of 44,999,850,000,
then changes the DOM and draws on a canvas. A new filename and alternating canvas colors distinguish
the five runs. All five exited 0 and logged their own run number and sum. No ffmpeg package,
`/usr/lib/libavcodec.so*` or `/usr/lib/libavformat.so*` was present in the test container.

| Run | Outcome |
|---|---|
| 10:39 UTC, independent decoding outside the container | All five 800 × 600 PNGs decoded with GdkPixbuf. All 90 RGB samples matched. |
| 10:41 UTC, snapshot image loader inside the container | All browser runs exited 0. GdkPixbuf failed on the first screenshot with “Loader process exited early” under global preload. |
| 10:43 UTC, explicitly installed project glycin | All five screenshots decoded in the container, 90/90 samples matched and all five hashes matched the independent run. |

This reproduces the need for the patched glycin package in the guest image (KI-AV-019).
The two expected screenshot hashes in this environment were recorded below.

- Odd runs, green and blue — `0cbbb5a02106ac2b0b409361a6fb077a729bc85c166ff80c65eb11e186fbef96`
- Even runs, green and yellow — `3eb873c6edd90740a012cab0141c7b4419e2043bc1fc668008a00f768c882fca`

## Reproduction on the build host

```sh
W=/srv/hardarch/world
LW=$W/out/librewolf/librewolf-161.0.0_1-1.1-x86_64.pkg.tar.zst
HM=/srv/hardarch/own/out/hardened-malloc/hardened-malloc-14-1.1-x86_64.pkg.tar.zst
GL=$W/out/glycin/glycin-2.2.6-2.1-x86_64.pkg.tar.zst
bash test/archvm-librewolf-render.sh "$LW" "$HM" "$GL"
```

These results cover offline headless operation in the world image. The archvm kernel, Enforcing guest
policy, desktop, Xephyr, Tor routing and per-site preferences still require guest-level tests.
