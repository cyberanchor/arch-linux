# LibreWolf onion test

2026-12-22 · [test/archvm-librewolf-onion.sh](../test/archvm-librewolf-onion.sh) · list [test/onion-sites.tsv](../test/onion-sites.tsv)

**Full run 20261222T134740Z: RESULT PASS.** The browser side was clean:
- browser leak counter 0, final drop 0;
- every process on hardened_malloc;
- no crash or minidump, exit 0;
- peak PSS 1293 MB.

35 of 77 entries loaded: 21 of 25 http:// and 14 of 52 https://. Of the failures, the one browser-side suspect (a certificate error on an onion that curl verifies) did not reproduce in four reruns. Every other failure is the site's: offline services, refused ports, expired or mismatched certificates, TLS rejection and timeouts.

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

## Full run 20261222T134740Z (77 entries)

| Class | Count | Cause, from Tor's SOCKS5 reply or a curl check through Tor |
|---|---|---|
| ok | 35 | |
| onion descriptor not found (0xF0) | 30 | The service is not published. All 16 RFE/RL and VOA onions, NYT (both), ProPublica, The Intercept, Yahoo News, Privacy International, WikiFesad, five blogs |
| connection refused (0x05) | 3 | The service is up but nothing listens on 443: alexander-f-r-y, nick-frichette, decoded.legal |
| TLS rejected (`nssFailure2`) | 2 | Facebook and Facebook mobile: the server sends a TLS handshake_failure alert, to curl as well |
| certificate error | 3 | Twitter onion: `SEC_ERROR_EXPIRED_CERTIFICATE`, and curl also says expired. HardenedBSD: the http onion redirects to clearnet `git.hardenedbsd.org`, whose certificate is for `rsync.hardenedbsd.org`. Ming Di Leom: see below |
| circuit timeout (0x06) | 1 | DEF CON Groups |
| navigation timeout (90 s) | 1 | archive.today |
| cookie banner classed as consent page | 2 | BBC Learning English (two paths). The page loaded |

**Ming Di Leom.** The first run showed a certificate error. curl through Tor verifies its certificate (HARICA DV TLS ECC, valid to 2026-12-30), and the same onion loaded in four later runs. The first run did not record the error code; the driver now records it for every certificate and network error page (`errCode`). Treated as transient; not reproduced.

**Content to note, not a browser issue.** The keybase.io onion (in the upstream list) now serves a page titled "Order Offshore Servers Anonymously". impreza.host shows a "Security Verification" page, which the classifier counted as ok.
