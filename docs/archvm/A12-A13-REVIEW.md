# LibreWolf, glycin and hardened_malloc review

2026-12-22 · eight commits from `33a96ab..4ade725` · [A12 and A13](PLAN.md) · [issue register](KNOWN-ISSUES.md)

**Keep browser acceptance pending.** The patch applies to the actual recipe, and the active build has
`--disable-jemalloc`. The package test can report success without confirming both browser process roles
or a successful page render. These are test defects. The observations do not establish a failure in the new browser.

## Build evidence

- At 07:53 UTC, workserver reported `building` for LibreWolf `161.0.0_1-1` since 07:31:08.
  Its log recorded the local patch and `--disable-jemalloc`. There was no new output package yet.
  The two earlier attempts failed after 13 and 135 seconds. See `ba266e0` and `2d19c99`.
- The server's two patch files matched the local copies byte for byte by SHA-256. The server worktree
  was at `2d19c99`. The new browser test was committed separately in `4ade725`.
- The glycin log recorded a successful build of `2.2.6-2.1` at 07:26:59 UTC. Commit `f4e96ce`
  records 6/6 checks on that package and 3/6 on the previous one. I verified the build result and
  reviewed the test. I did not repeat the privileged container runs.
- The prior browser and the replacement use the same input version. Record the archive digest,
  build revision and test result together. The previous package's failure under preload says
  nothing conclusive about the new artifact.

## Reproduced false positives in the browser test

The following are isolated evaluations of the shell conditions in
[`test/archvm-librewolf-malloc.sh`](../../test/archvm-librewolf-malloc.sh) at `4ade725`.
I used temporary files, a synthetic PID source and a simulated metadata reader. No browser or guest was involved.

| Issue | Lines | Controlled input | Actual result | Acceptance criterion |
|---|---|---|---|---|
| KI-AV-022 | 53–64 | Two polls return the same PID and a map containing the library | `seen=2` and PASS | Require a distinct browser parent and content process, record each observed role and result, and flag incomplete sampling. |
| KI-AV-023 | 62–63 | Exit 137 with a nonempty output file | PASS for screenshot | Require exit zero, a fresh valid PNG and evidence that the page reached its expected state. |
| KI-AV-024 | 27–28 | Archive reader exits 2 without producing metadata | PASS for dependency | Require successful extraction and valid package identity before checking the dependency list. |
| KI-AV-024 | 65 | Log path does not exist | PASS for clean log | Require a readable log and distinguish no matches from a read error. |

A positive control containing `depend = ffmpeg` correctly produced FAIL. The failures above concern
missing evidence and process accounting. A mapping confirms that a library is present in a sampled process.
It does not measure which allocator serviced every allocation. The screenshot test checks file size only.
The local HTML sets the text to `done 200000`, which the test never verifies.

## Package and overlay checks

- I applied both patches twice to clean copies of the server PKGBUILDs and checked shell syntax. The
  second applications left the recipes unchanged. For glycin I redirected the fixed temporary insertion
  file to the private test directory. The LibreWolf diff removes the direct ffmpeg dependency, drops the
  two conflicting mozconfig options in prepare, adds the allocator flag, sets a default preference and
  updates the launcher. The existing PGO/LTO options remained in the recipe.
- A recipe previously patched with `ba266e0` stayed unchanged when patched with `2d19c99`.
  [The early exit at line 15](../../world/patches/librewolf.sh#L15) checks only for `--disable-jemalloc`.
  The normal [world build](../../world/build-one.sh#L11) copies a fresh recipe. For manual retries, start
  from pristine input or validate the entire patch before returning success.
- Both tests select the first filename when multiple versions are present. With versions 160 and 161 in
  a temporary directory the browser test chose 160. Require one unambiguous artifact or pass an exact path.
- The direct ffmpeg dependency and the effective browser preference are separate checks. The build log
  still contains `dom/media/platforms/ffmpeg` compilation paths. These do not establish a runtime dependency.
  Check the completed package, the resolved image inventory and the effective preference before closing A12.
- The library path agrees with the hardened-malloc package and the guest base list. The three new files
  under `/etc` survived a local zstd SquashFS round trip byte for byte with archived modes 0644.
  The offline image model passed all four combinations. It uses a simulated chroot and skips xattr extraction.

## Remaining runtime checks

1. Bind the test result to the rebuilt archive. Test launcher-only, global preload only and the combined
   configuration independently. The current test enables both together. Verify the intended profile starts,
   the local page reaches its expected state and both browser roles are observed.
2. The [glycin test](../../test/archvm-glycin-preload.sh#L64) checks the bwrap arguments. Its final probe
   reads maps from a stand-in process. Confirm the real loader's mapping and successful image load in
   the intended guest session with SELinux enforcing. Keep KI-AV-020 open until that check.
3. In P2, measure the effective map limit, the allocator mapping in PID 1 and selected services, and
   `PYTHONMALLOC` in both a PAM session and the relevant service environments. The overlay declares
   settings. A running guest is required to confirm that each process received them.
