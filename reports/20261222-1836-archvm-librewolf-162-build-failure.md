# LibreWolf 162.0.1 build failure: PGO profile merge (2026-12-22)

Status: the 162.0.1-1 candidate build did NOT produce a package. No test (offline, X11, DNS, malloc, surf, onion) could run.
The failure is in the Arch recipe's PGO profiling stage, not in our patches.

## Run
- Start 2026-12-22 17:07:47 UTC, failure 18:33 UTC (about 86 min). Candidate tool exit 1.
- Run directory (kept): `/srv/hardarch/tmp-av/archvm-browser.m0gO4swT` (build.log, run.log, `out/` is empty).
- Recipe `/srv/hardarch/tmp-av/lw162/recipe` (tag 162.0.1_1-1, PKGBUILD sha256 bc11c27b...ddc94f), source sha256 bd73aa4a...13a3.
- Repo state: bef3eca (worktree of the build server).

## What worked
- `librewolf.sh` edits and `librewolf-onion.patch` applied with `--fuzz=0` (hunks with offsets only, e.g. +2, +7, +55, +48, +1 lines; none rejected).
  So the onion patch applies on 162.0.1 sources. Whether it compiles into a working browser is still untested: the first, instrumented
  build (`--enable-profile-generate=cross`) finished ("your build finally finished successfully", wall 4417 s), which includes the patched files.
- `./mach package` of the instrumented build succeeded (tar.xz created).

## What failed
`build/pgo/profileserver.py` (run under dbus-run-session + xvfb-run, PKGBUILD lines ~201-206):
1. Content processes of the instrumented browser did not exit within the 8000 ms shutdown limit
   ("Process N may be hanging at shutdown; will wait for up to 8000ms"), then the parent killed them with SIGABRT
   ("hanging at shutdown; attempting crash report", "exited on signal 6") - five processes in the second browser instance (parent 43613).
2. The killed/aborting processes were writing `.profraw` files at exit: `LLVM Profile Error: Invalid profile data to merge`,
   `Profile Merging of file default_43742_random_*_0.profraw failed: File exists`, `Failed to write file ...: File exists`.
3. `llvm-profdata`: "truncated profile data" for both profraw files, "error: no profile can be merged".
4. profileserver.py: `INFRA-ERROR: Failed to merge profile data. Corrupt profile?`; makepkg: "A failure occurred in build()", rc=4.

## Root cause (assessment)
Instrumented processes need more than 8 s to flush their profile counters at exit. Under CPU contention they exceed the
limit and the parent aborts them in the middle of the profraw write, which truncates the file. The builder was not idle: load average was
11 at the time (`world-protobuf-c-main` and other world work shared the 12 cores; the container has `--memory 24g`, no CPU limit).
Not verified: whether a quiet machine avoids it. The 161 build (world log `/srv/hardarch/world/logs/librewolf.log`) saw
two "may be hanging at shutdown" warnings too, but no abort, and its profile merged. So this looks like a timing flake of the
instrumented shutdown, not a deterministic defect of 162.0.1 or of our patches. hardened_malloc is not involved (the container builds the
package with the stock allocator; the browser under profiling is an instrumented build, not our package).

## Not done / next steps (decision for the owner)
- Rerun the same candidate build while the server is otherwise idle (no parallel world builds). About 2 h; the 161 build took 7241 s.
- Do not patch the recipe unless the failure repeats; if it does, the options are a longer shutdown timeout in profileserver.py
  (`MOZ_...` hang limit) or a recipe tweak - both change the Arch recipe and were not tried.
- KI-AV-026 and KI-AV-028 stay unchanged: no 162 result exists.
