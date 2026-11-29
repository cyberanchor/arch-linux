# Known issues

Every defect found and NOT (yet) fixed is listed here; fixed defects are recorded as individual `fix(...)` commits.
Format: id · found · area · symptom · cause · status · workaround. Append new entries at the end; never reuse ids.

| id | found | area | symptom | cause | status | workaround |
|---|---|---|---|---|---|---|
| KI-001 | 2026-11-28 | repo signing | the repo signing key lives on the build server, without passphrase | created by tools/repo-build.sh for bootstrapping | open (owner) | rotate to an offline key, see docs/UPDATES.md |
| KI-002 | 2026-11-28 | CET | shadow stack enforcement not verified at run time | build server CPU (Xeon E-2236) has no CET | open (laptop test) | boot entry with `clearcpuid=user_shstk`; check `x86_Thread_features` in /proc/<pid>/status |
| KI-003 | 2026-11-28 | kernel | Clang/kCFI/ThinLTO kernel + LKRG only briefly tested (ThinLTO hook fix, docs/CLANG-LKRG.md) | LKRG hook target inlined by ThinLTO | experimental | release uses the GCC kernel |
| KI-004 | 2026-11-29 | SHSTK | Go binaries (podman, quadlet, rootlessport, tetragon, tetra, captree, checksec) and compiler-rt sanitizer runtimes carry no SHSTK mark | Go runtime switches goroutine stacks; sanitizers not CET-aware | accepted | none needed (processes run without shadow stack) |
| KI-005 | 2026-11-29 | SHSTK | libunwind cannot be marked | it transfers control without paired ret (unw_resume, setjmp) | accepted | nothing in the image links it (strace/gperftools/xorg/gstreamer moved off it) |
| KI-006 | 2026-11-29 | tetragon | root with CAP_SYS_ADMIN can `unshare -m` and write the real /etc/passwd; only alerted, not killed | Sigkill limited to the host mount ns so podman image unpacking works | accepted risk | SELinux + lockdown still apply; alert is raised |
| KI-007 | 2026-11-29 | tetragon | manual `podman load/pull/build` as root in a normal shell is killed by 20-credential-files | layer contains etc/passwd, written in host mount ns | open | `systemd-run --wait --pty -p PrivateMounts=yes podman load ...` |
| KI-008 | 2026-11-29 | tetragon | 40-ptrace-modules produces tens of thousands of events per boot (33761 in RC1 selftest) | unfiltered selectors | fixed in branch detect (commit fix(tetragon): 40-ptrace-modules) | — |
| KI-009 | 2026-11-29 | FORTIFY | compile-time overflow warnings without runtime verification in NetworkManager, wpa_supplicant, rdma-core (rcopy), zip, nano, lvm2 | old struct-hack patterns + -fstrict-flex-arrays=3 | open (fullcheck/laptop) | flex1/flex2 per package if an abort appears |
| KI-010 | 2026-11-29 | tests | test suites of curl (valgrind, ~7 h), glibc, openssl, python not run under our flags | time | open | run curl tests without valgrind mode |
| KI-011 | 2026-11-29 | packaging | overlay/ changes reach the image only if hardarch-config's version changes (RC1 first shipped stale configs) | repo-build picks packages by version | open | bump pkgrel in pkgbuilds/hardarch-config/PKGBUILD; TODO: derive the version automatically |
| KI-012 | 2026-11-29 | status | `hardarch-status` via sudo from staff_u shows incomplete systemd state ("Access denied") | SELinux role of the caller | open | run as sysadm_r / root |
| KI-013 | 2026-11-29 | installer | install tested only with aes-xts, no dm-integrity, no random fill, no serpent | test matrix | open | — |
| KI-014 | 2026-11-29 | graphics | mesa without Vulkan (no RADV), no OpenCL, no llvmpipe | built without LLVM by design | by design | RADV could be added (ACO, no LLVM) on request |
| KI-015 | 2026-11-29 | kernel | no core dumps (/proc/sys/kernel/core_pattern absent) | CONFIG_COREDUMP off (hardening) | by design | debug crashes via journal/segfault lines or gdb |
| KI-016 | 2026-11-29 | libsasl/gpgrt | public headers keep `[1]` struct hacks (sasl_secret_t, gpgrt_strlist_t); consumers built with -fstrict-flex-arrays=3 could abort | upstream API | open | build such consumers with flex1 |
