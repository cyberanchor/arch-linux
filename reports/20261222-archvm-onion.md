# LibreWolf onion test

2026-12-22 · [test/archvm-librewolf-onion.sh](../test/archvm-librewolf-onion.sh) · list [test/onion-sites.tsv](../test/onion-sites.tsv)

**Status: full run in progress (started 13:47 UTC).** This report is updated when it ends.

## Setup

- Packages:
  - librewolf-161.0.0_1-1.1, sha256 8641be46…b496: hardened_malloc, no ffmpeg, no mozjemalloc;
  - tor-0.4.9.17-1.1;
  - hardened-malloc-14-1.1.
- Private tor in the container, `SocksPort 127.0.0.1:9050 ExtendedErrors`. nft lets only the tor user out, and the browser user has a counted drop rule.
- `/etc/ld.so.preload` = hardened_malloc, so the browser and tor both run on it.
- The sites are 77 entries from real-world-onion-sites at commit 2dba6fad (71 onion hosts, 25 http:// and 52 https://).

## Smoke run 20261222T134615Z (3 sites)

| Site | Result | Cause |
|---|---|---|
| the-new-york-times (https) | network-error | Tor SOCKS5 0xF0: onion descriptor not found. The service is not published, which is not a browser fault |
| duckduckgo-search (https) | ok, 5.0 s | |
| tor-project-home (http) | ok, 3.2 s | |

Checks:
- leak counters: t=0, final=0, orphan 0;
- every process maps hardened_malloc;
- browser exit 0, no minidumps, RESULT PASS;
- peak PSS 1098 MB.

With ExtendedErrors the browser reports the offline onion as `connectionFailure`. Without it, the earlier surf runs got `dnsNotFound` (KI-AV-026).
