# archvm LibreWolf live browsing over Tor, 2026-12-22

Independent review of 11 saved runs on workserver under
`/srv/hardarch/tmp-av/surf/`, from 11:39:40 to 12:30:55 UTC (start times).
The last run, `20261222T123055Z`, passed the harness checks. Of 21 scenarios,
16 classified as `ok` after replaying the updated classifier on the saved
JSON. This review made no new web requests.

## Scope

[The launcher](../test/archvm-librewolf-surf.sh) runs headless LibreWolf in
privileged Podman with a test profile, a private Tor SOCKS proxy and an
output filter specific to the test. [The driver](../test/archvm-surf.py)
uses Marionette. These runs cover real web and onion services. Coverage of
the installed archvm profile, guest nftables rules, SELinux domains and
Xephyr still requires a guest test. The [offline rendering tests](20261222T1038Z-archvm-librewolf.md)
are a separate data set.

The final versions.txt lists LibreWolf 161.0.0_1-1.1, Tor 0.4.9.17-1.1
and hardened-malloc 14-1.1. The server package at review time matched the
offline test SHA-256. The launcher prints package hashes before it starts
saving run.log, so that log alone cannot establish the historical binary hash.

## What worked

- The Tor check returned the congratulations page. Wikipedia search reached
  *Onion routing* and a link opened *Anonymity*. DuckDuckGo onion returned a
  results page. Proton and Tor Project onion pages loaded.
- The direct Commons WebM recorded 101 total frames, one dropped, at
  4000 × 2250 after 3.37 seconds of playback. Peak sampled total PSS was
  1688 MiB in this run and 3107 MiB in the 12:00:02 run. See KI-AV-025.
- Browser exit status was zero, with no minidumps or sampled LibreWolf
  processes missing hardened_malloc. The log filter did catch a SWGL
  framebuffer warning.

## Five scenarios without a clean result

| Scenario | Observation |
| --- | --- |
| YouTube watch | Bot challenge |
| YouTube embed | Player refused playback with Error 153 |
| Facebook onion | Network error |
| New York Times onion | Network error |
| BBC onion | Empty body while still loading at sample time |

The saved report has 17 `ok` entries. Replaying `classify()` from
`c78024b` on all 21 entries changed only YouTube embed to `site-refusal`.
The page classification alone cannot establish that every interaction
succeeded. Ordinary site errors do not fail the harness. See also
[KI-AV-025 and KI-AV-026](../docs/archvm/KNOWN-ISSUES.md).

## Network evidence and earlier failures

In the final nft snapshot the browser UID drop counter and final drop
counter were both zero. Separate rules dropped five ICMPv6 packets and
nine TCP packets without SYN. The latter rule matches on flags, with no
socket ownership check. The saved nft-dropped-packets.txt was empty, so
the packets cannot be attributed to closed Tor sockets from this record.
These counters alone cannot rule out every traffic leak.

Four runs covered 21 scenarios. The 12:00:02, 12:25:37 and 12:30:55
runs passed. The 12:18:24 run failed with seven final drops. Commit
`24c326b` later split out non-SYN TCP. The earlier seven packets remain
unclassified. All 11 runs recorded zero browser UID drops.

Of the shorter runs, 11:39:40 stopped on an unset BROWSER_HUNG variable.
The 11:55:59 subset omitted check-tor and recorded a false failure because
the old driver treated absence as failure. Commit `6ddee1b` distinguishes
a skipped check. The other five shorter runs reported PASS.

## Final run evidence

| File | SHA-256 |
| --- | --- |
| report.json | `c2f9d499727dbd639e0c457cc095061e8f4a684af5b89e04d215a16df13e8403` |
| run.log | `dae6b519a1ee78baf8c15cfab1f717000531350f7f94931c7ab96381b2bba6b9` |
| nft-after.txt | `dc42e0232b2efec25296d0a659819e788563a6311de2af296bd28876c1ccb9f4` |
