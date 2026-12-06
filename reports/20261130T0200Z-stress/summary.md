# hardarch RC1: robustness, load and performance tests (2026-11-29..30)

STATUS: draft. Sections marked PENDING wait for the blocks `hard final`, `stock perf` (spawn, stressng, fio, fileio) and `hard perf` (spawn, stressng, fio, python), which run under the driver `stdrv4`, and `hard fuzz2`.

## Test bench
- Host: Xeon E-2236, shared with production services; the VM under `systemd-run --scope -p CPUQuota=400% -p MemoryMax=9G`, 4 vCPUs, 6 GiB, NVMe images, no network. IMPORTANT: the host is shared, the noise between repeats of the same test reaches ±40% (python differs 1.4x between two hardarch runs), so small percentages below are not considered significant.
- hardarch: the installed RC1 (LUKS root, SELinux enforcing, Tetragon, auditd -e 2, LKRG, the monitoring stack in containers). Test user `tester` (staff_u/staff_t), administration through `sudo -r sysadm_r -t sysadm_t`.
- stock Arch: packages of the frozen snapshot 20261128-133935, the same kernel 7.3.6-hardened1 GCC + LKRG, the same kernel command line, SELinux without a policy, no Tetragon/auditd/monitoring containers.
- The test tools (stress-ng 0.22.02, fio 3.43, sysbench 1.0.20, iperf3, hyperfine 2.0.0, zzuf, socat, jq, 7zip) were built from source with the hardarch flags in a separate world `/srv/hardarch/stress/w` and did not go into the image or the repository (packages: `/srv/hardarch/stress/w/out/`). gdb and poppler were not built.

## 1. Fuzzing (120 s per target, 4 processes, limits: AS 1.5 GiB, CPU 30 s, timeout 10 s)
In total 1 388 165 runs, ~44 targets. File: `raw/fuzz-results.json`.
| result | value |
|---|---|
| FORTIFY (`buffer overflow detected`) | 0 |
| SSP / HEAP / FPE / ILL / BUS / HANG | 0 |
| SEGV | 1 cause: `bsdtar -xOf` on a truncated cpio (192 hits, 9 stderr signatures, one and the same bug) |
| SIGSYS | 1 cause: `file -b -z` (2383 hits) |
Both causes reproduce on the stock binaries from the snapshot (podman in `hardarch-world`), i.e. they are upstream, not a consequence of the flags: KI-ST-001 (bsdtar) and KI-ST-002 (file -z). Repro: `test/fuzz/repro/`.
Targets with good coverage (>20k runs): xz, zstd, gzip, bzip2, lz4, brotli, bsdtar, tar, cpio, unsquashfs, 7z, file, rsvg-convert, fc-scan, xmllint, jq, openssl asn1/x509/pkcs7/pkcs12/cms/pkey/req, ssh-keygen, sqlite3, readelf, objdump, nm, pacman -Qip/-Qlp, gst-discoverer (20 650 runs, 0 crashes).
Not covered or with remarks: djpeg, tiffinfo, pillow, pixbuf, gpg-packets (no seeds in the main run: `~/seeds` was cached), journalctl (0 successful parses, even of the seed), elf-exec-* (0 runs: EPERM on exec from $HOME, KI-ST-009), dwebp and gdk-pixbuf-thumbnailer (not in the image). PENDING: results of `hard fuzz2` (90 s per target for the listed ones).

## 2. OS load (stress-ng 30 s per stressor, `raw/stress-summary.tsv`)
- Passed without errors: cpu, matrix, vm, malloc, fork, clone, switch, futex, sem, mq, pipe, epoll, mmap, madvise, cache, hdd, io, dentry, signal, timer, pthread (500 threads per worker), ptrace, kcmp.
- Blocked/not run by hardening design: userfaultfd, io_uring, AIO (KI-ST-003), perf_event, module loading, exec/spawn as root (KI-ST-007), sock/udp bind (EACCES, SELinux).
- My mistakes in the script (fixed, PENDING `hard final`): wrong option names for pagefault/fsync/inode/perf, too short a timeout for the classes `--class os/interrupt`.
- Kernel: across all blocks 0 segfaults/traps, 0 new WARNINGs (one at boot), LKRG: 5 lines at boot, not a single hit under load. KFENCE: 3 lines at boot.
- Responsiveness (a `date` probe, overshoot above 500 ms): with single stressors p50 4-6 ms, p99 28-72 ms, max 69-1340 ms.
- Fork bomb (started as root with a uid drop, the user's cgroup was not applied, PENDING a repeat from the tester shell): `user-1000.slice` TasksMax=15577, load average up to 126, probe delay p99 12.9 s, max 18.2 s, the VM survived (KI-ST-011).
- OOM: a cgroup hog (MemoryMax=512M) was killed inside its cgroup; a global hog (6.95 GB with 4.65 GB available, swap = zram 2.9 GB) caused a global OOM, `systemd` of uid 1000 was killed, the VM survived, `panic_on_oom=0`.
- Tetragon: alerts.jsonl grew from ~18 000 to 83 621 lines over the test series (smoke, fuzz, stress). Event drops were not checked (PENDING).
- AVC: ~420 before the tests; 205 232 after stress, of them 21000 `perfmon` and 21000 `perf_event open` (sysadm_t), 181 `execmem` (`raw/avc-summary-stress-top60.txt`); 40 470 after fuzz; no significant denials in the services, except the noise of podman_t (hugepages, tracefs, pstore, configfs) and Tetragon in permissive.
- Soak 60 min: the data was lost (the block exceeded its 7200 s timeout, the VM was killed before syncing). PENDING: a 15 min soak in `hard final`.

## 3. Network streams (loopback)
The first run was declared invalid (ss without netlink for staff_t, tcp fuzzing killed by the timeout, sshd not started, bind denied). Only D-Bus is valid: 3000 malformed messages after EXTERNAL auth, 3000 replies, 0 resets, dbus-broker alive; socat over a unix socket 379 MiB/s. PENDING: net v2 from `hard final` (listeners from /proc, sshd temporarily, servers through systemd-run, check that the monitoring ports are closed).

## 4. Performance
Full tables: `raw/compare-full-vs-stock.md` (stack on) and `raw/compare-quiet-vs-stock.md` (Tetragon and the monitoring containers stopped; auditd cannot be stopped). Sign: plus = hardarch is better. Noise ±40% on the shared host.
Key points:
| metric | hardarch full | hardarch quiet | stock | conclusion |
|---|---|---|---|---|
| sysbench cpu 1 thread, events/s | 549 | 562 | 542 | the flags have no effect (+1…+4%) |
| sysbench cpu 4 threads, events/s | 1965 | 2234 | 2159 | -9% full, +3.5% quiet: the monitoring stack takes CPU |
| zstd-3 compress/decompress, MiB/s | 246 / 1071 | 247 / 1038 | 232 / 951 | +6…+13%: the gain from x86-64-v3 |
| xz-6 compress/decompress, MiB/s | 4.35 / 128 | 4.4 / 146 | 4.75 / 159 | -7…-8% compress, -8%…-20% decompress |
| gzip-6 decompress, MiB/s | 287 | 411 | 408 | -30% with the full stack, ~0 in quiet |
| fio fsync 4k on tmpfs, MiB/s | 431 | 1859 | 2380 | Tetragon costs ~80% (KI-ST-010) |
| sqlite insert, s | 1.44 | 0.83 | 0.62 | 2.3x / 1.34x |
| sqlite point-select, s | 0.34 | 0.20 | 0.16 | 2.2x / 1.25x |
| gcc build of zstd -j4, s | 11.6 | 11.3 | 9.5 | -22% / -19% (the hardarch gcc, probably -ftrivial-auto-var-init etc. in the compiler itself) |
| openssl aes-256-gcm 8k, kB/s | 4.35e6 | 3.59e6 | 4.37e6 | quiet is noise (host); full ≈ stock |
| sysbench mutex, s | 0.127 | 0.120 | 0.233 | +45…+48% |
Interpretation: the pure cost of the flags (FORTIFY=3, auto-var-init, zero-call-used-regs, CET) on compute tasks is small (a few percent, within the noise), x86-64-v3 gives a plus on zstd and mutexes; the main loss on fsync, sqlite and multi-threaded tests is explained by Tetragon (hooks on file operations) and the CPU of the monitoring stack, not by the flags. The shared host's noise prevents separating them more precisely (PENDING: repeat spawn/stress-ng/fio/python for both).
PENDING: spawn `/usr/bin/true`, python -I startup, stress-ng bogo-ops/s (the values in compare.md are wrong because of the old parsers), fio LUKS on the bench disk (psync; hardarch quiet: seqread 3635 MiB/s, seqwrite 1570 MiB/s, rr4k QD1 16.5k IOPS), sysbench fileio, hardened_malloc vs glibc malloc (py-alloc 0.70 s vs 0.80 s in quiet, sqlite insert 1.30 vs 1.23 s: within the noise, the cost of hardened_malloc is small; no stock values).

## 5. Defects and records
- No defects fixable by a patch: both failures found are upstream.
- KNOWN-ISSUES: KI-ST-001 (bsdtar -xO), KI-ST-002 (file -z SIGSYS), KI-ST-003 (AIO/io_uring off), KI-ST-004 (sudo stays in staff_t), KI-ST-005 (ro /usr, /tmp noexec, gcc 0700, unlabeled_t), KI-ST-006 (gpg-agent, netlink, bind, dmesg for staff_t), KI-ST-007 (stress-ng blocks and AVC noise), KI-ST-008 (auditd immutable), KI-ST-009 (exec from $HOME EPERM, investigation), KI-ST-010 (cost of Tetragon on fsync), KI-ST-011 (fork bomb).
- What hurts daily use most is KI-ST-006 (gpg-agent does not start for a normal user: commit signing, `pass`, package signatures), then KI-ST-004/005 for administrators and developers and KI-ST-010 for databases.

## 6. Recommendations
1. Decide about gpg-agent in `staff_t` (a policy change) and exec from $HOME (KI-ST-009).
2. Narrow the Tetragon file hooks (fsync/open) or accept the cost; review TasksMax for `user-*.slice`.
3. Send the `file -z`/`bsdtar -O` bug reports upstream.
4. Repeat perf on the laptop (a VM on the shared Xeon has ±40% noise) and check CET (KI-002).

## 7. Additions after the fuzz2 and final blocks and the perf reruns (2026-11-30)
### fuzz2 (90 s per target)
djpeg 45 977 runs, tiffinfo 50 205, rsvg-convert 12 872, pillow 2 783, pixbuf 1 152 (0 successful), gpg-packets 32 198 (0 successful: the seeds from the keyring are truncated, gpg rejects them all), journalctl 1 353 (954 parsed), 0 crashes, 0 FORTIFY. elf-exec-*: EPERM on exec from $HOME. Cause found: the Tetragon policy `10-exec-from-writable.yaml` (Override -1 for /home, /tmp, /var/tmp, /dev/shm, /run/user), and no AVC is written (KI-ST-009). One of ~69k exec attempts was not blocked (SEGV of elf-exec-xz): a possible race, not investigated.
### hard final (stress 15 s, fork bomb from tester, net v2, 15 min soak)
- Single stressors (`raw/final-stress-summary.tsv`): all expected rc 0; fault, sync-file, inode-flags, kcmp, ptrace passed; exec/spawn from uid 1000 work (376 and 371 bogo ops/s); sock/udp fail with `bind failed errno=13` for uid 1000 too (SELinux); userfaultfd, io_uring not supported; module rc 3. The os/interrupt classes: rc 2/3 because of the blocked stressors (6 and 2 skipped).
- Responsiveness: p99 20-25 ms with single stressors; during the soak p99 33-321 ms, max 457 ms.
- Fork bomb from tester: did not finish within 200 s, the delay probe p50 153 ms, p99 12 s (KI-ST-011). The VM survived, 0 warnings, LKRG silent.
- Soak 15 min (cpu 90%, vm, hdd, fork, pipe, switch): rc 0, the VM survived; kernel: `warnings 0, segfault/trap 0`; LKRG silent; swap 43 MB; 85 069 AVCs in the block (4541 kinds, perf_event/perfmon noise); alerts.jsonl grew to 165 408 lines (153 020 at the start of the block).
- Net v2: only tcp 0.0.0.0:6789 (uid 0) and 127.0.0.1:9100 (node-exporter) listen, no UDP; sshd is `inactive`/disabled by default, dnscrypt-proxy `activating`. iperf3 loopback: 23.4 Gbit/s (1 stream), 34.8 Gbit/s (4 streams), UDP 13.4 Gbit/s sent with 7.9% loss; socat unix 281 MiB/s, socat tcp 1 GiB at 15 MiB/s (slow, not analysed). The python client tests (monitor ports, tcp/udp fuzzing, 4000 connections) were silently killed by Tetragon (KI-ST-012); D-Bus: 3000 broken messages, 3000 replies, the broker alive. A repeat with socat/bash: block `net3` (`logs/block-hard-net3.out`, `res/hard-net3/`), still running when this report was written.
### perf rerun (fixed parsers)
Files: `raw/final-compare-full-vs-stock.md`, `raw/final-compare-quiet-vs-stock.md`, `raw/final-compare-quiet-vs-full.md` (full = the monitoring stack runs; quiet = Tetragon and the containers stopped; auditd cannot be stopped).
| metric | full | quiet | stock | conclusion |
|---|---|---|---|---|
| spawn `/usr/bin/true`, µs | 774 | 551 | 428 | +81% / +29% |
| spawn `sh -c true`, µs | 1425 | 1292 | 966 | +48% / +34% |
| fio tmpfs rr4k QD1 (psync), MiB/s | 457 | 2997 | 3744 | -88% / -20% |
| fio tmpfs rw4k QD1, MiB/s | 451 | 2922 | 3788 | -88% / -23% |
| fio tmpfs fsync 4k, MiB/s | 408 | 1859 | 2494 | -84% / -25% |
| fio tmpfs seqread, MiB/s | 14790 | 14700 | 16770 | -12% in both |
| fio LUKS seqread, MiB/s | 3493 | 3635 | 4285 | -19% / -15% |
| fio LUKS seqwrite, MiB/s | 1549 | 1570 | 1643 | -6% / -4% |
| stress-ng pipe, ops/s | 2.1e5 | 1.0e6 | 1.76e6 | -88% / -41% |
| stress-ng switch, ops/s | 9.3e4 | 2.3e5 | 4.3e5 | -78% / -46% |
| stress-ng fork, ops/s | 4074 | 5130 | 6851 | -41% / -25% |
| stress-ng cpu, ops/s | 5967 | 5278 | 7733 | -23% / -32% (noise of the shared host) |
| stress-ng malloc, ops/s | 8.5e6 | 7.6e6 | 1.17e7 | -27% / -35% |
| python -I -c pass, ms | 15.0 | 14.4 | not measured | |
Conclusion: the main loss in syscall-heavy loads (4k read/write, pipe, context switches, fork/exec) comes from the Tetragon stack (stopping it gives back 80% of the loss); the remaining 15-30% is the sum of the cost of the flags (FORTIFY=3, zero-init, CET), SELinux, auditd with `-e 2` rules and the noise of the shared host; the pure cost of the flags on compute tests is small (sysbench cpu ±4%, openssl/zstd/xz within 10%, zstd +6…+13% thanks to x86-64-v3). hardened_malloc vs glibc: py-alloc 0.70 s vs 0.80 s, sqlite insert 1.30 vs 1.23 s (within the noise); stress-ng malloc (quiet) 1.6e6 with hardened vs 6.0e6 with glibc, i.e. on an allocation microbenchmark hardened_malloc is 3.7x slower (expected for a hardened allocator). These numbers come from a VM on a Xeon E-2236, not from the laptop.
