# LibreWolf hardening for archvm

22 December 2026 · Proposed A3 implementation and release checks · [Offline results](../../reports/20261222T1405Z-archvm-librewolf-dns-js.md)

**Keep LibreWolf as required. Ship one Tor-only network policy across two
startup modes.** Start with Hardened for ordinary browsing and offer Strict
for static pages. Both should disable the JS compilation tiers and WebAssembly.
A separate build experiment should determine whether the JIT backend can be
removed completely. The mode names below are local proposals.

## Scope and differences

The reference is the desktop Tor Browser source tag
`tor-browser-153.9.0esr-16.0-1-build2` and Tor Project documentation.
The target is archvm's native LibreWolf 161.0.0_1-1.1 with the proposed
`925bcdf` settings. The [hardarch container profile](../../containers/librewolf/librewolf.overrides.cfg)
belongs to another deployment. This comparison used source and functional
tests on LibreWolf. It does not measure the anonymity of any browser.

| Area | Tor Browser | archvm evidence and action |
| --- | --- | --- |
| Proxy and DNS | [Tor profile](https://gitlab.torproject.org/tpo/applications/tor-browser/-/blob/tor-browser-153.9.0esr-16.0-1-build2/browser/app/profile/000-tor-browser.js) uses loopback SOCKS, no local DNS, TRR off and no localhost exception | Candidate locks these in the offline test. Verify the installed archive and guest. |
| Onion services | [Specific errors, Onion-Location, authentication and status indicators](https://support.torproject.org/tor-browser/features/onion-services/) | Public onions work in live tests. All eight extended replies collapsed to one error in LibreWolf. Prioritize accurate errors. Treat discovery and authenticated services as separate features. |
| Site separation | [First-party isolation and site circuits](https://support.torproject.org/tor-browser/features/managing-identities/) | A dedicated 9150 listener separates applications. LibreWolf lacks the planned per-first-party credentials. Keep KI-AV-003 open. |
| Session reset | New Circuit for this Site keeps session state. New Identity clears private state and changes circuits. | RAM-only guest shutdown does not specify an in-session reset. Until tested, use a fresh session for unrelated identities. |
| Fingerprint | [Shared browser characteristics, letterboxing and font limits](https://support.torproject.org/tor-browser/features/fingerprinting-protections/) | LibreWolf source enables resistFingerprinting. Letterboxing was off at runtime. Compare visible characteristics and avoid promising Tor Browser's anonymity set. [LibreWolf's own FAQ](https://librewolf.net/docs/faq/) cautions against this assumption. |
| JavaScript | [Standard, Safer and Safest](https://support.torproject.org/tor-browser/features/security-levels/) vary page permissions. Safest disables JS by default. | archvm O3 calls for JIT off. Enforce a minimum in both modes, independent of page JS permission. |
| WebRTC, HTTP/3 | [Base profile](https://gitlab.torproject.org/tpo/applications/tor-browser/-/blob/tor-browser-153.9.0esr-16.0-1-build2/browser/app/profile/001-base-profile.js) disables WebRTC. The Tor profile disables HTTP/3. | The DNS candidate limits ICE but both main switches were still on. Disable both given the guest's browser use and TCP-only Tor path. This difference alone shows no observed leak. |
| Native code and media | Tor's UI levels also restrict some media. | archvm already uses hardened_malloc and omits system ffmpeg. [4K WebM still decoded](../../reports/20261222T123055Z-archvm-librewolf-surf-review.md). Keep media, process isolation and memory tests independent of JS. |

## What to take from IronFox

I reviewed [IronFox features](https://ironfoxoss.org/docs/features/) and
source at `31a921c9335146e673047e842f62112c67683fa5`. The Android
[settings defaults](https://gitlab.com/ironfox-oss/IronFox/-/blob/31a921c9335146e673047e842f62112c67683fa5/patches/fenix-overlay/app/src/main/java/org/ironfoxoss/ironfox/utils/IronFoxSettings.kt#L191)
turn off regular JIT and the trusted JIT exception. [Wasm defaults on](https://gitlab.com/ironfox-oss/IronFox/-/blob/31a921c9335146e673047e842f62112c67683fa5/patches/fenix-overlay/app/src/main/java/org/ironfoxoss/ironfox/utils/IronFoxSettings.kt#L354).
The [Gecko bridge](https://gitlab.com/ironfox-oss/IronFox/-/blob/31a921c9335146e673047e842f62112c67683fa5/patches/gecko-overlay/ironfox/utils/GeckoSettingsBridge.sys.mjs#L346)
groups five switches. The [Android bridge](https://gitlab.com/ironfox-oss/IronFox/-/blob/31a921c9335146e673047e842f62112c67683fa5/patches/fenix-overlay/app/src/main/java/org/ironfoxoss/ironfox/utils/GeckoSettingsBridge.kt#L156)
handles trusted JIT and Wasm separately. Use that separation in the design.
Do not copy Android UI glue, Phoenix networking defaults or explanatory
`.NOTE` entries into desktop AutoConfig.

In LibreWolf's `librewolf-161.0-1.source.tar.gz`, inspect
`js/xpconnect/src/XPCJSContext.cpp` at `LoadStartupJSPrefs` and
`SetPrefableContextOptions`, `modules/libpref/init/StaticPrefList.yaml`,
`modules/libpref/init/all.js` and `js/src/wasm/WasmFeatures.cpp`.
Startup controls require a new process. The baseline interpreter has its own
switch. Native regexp compilation is separate. Wasm has two compiler choices
and a trusted-principal exception. A visible preference alone is weak evidence
because Gecko can store an unused key.

### Candidate settings

Apply these as locked values before startup. Each name in the first four rows
has the prefix `javascript.options.`. The first row is the IronFox JIT group.
The offline bridge case also disabled `jit_trustedprincipals`.

| Controls | Hardened | Strict | Purpose and cost |
| --- | --- | --- | --- |
| `baselinejit`, `ion`, `jithints`, `native_regexp`, `wasm_optimizingjit` | false | false | Disable JS compilation tiers, hint cache, native regex and optimizing Wasm. Expect slower scripts. |
| `jit_trustedprincipals` | false | false | Keep the exception off. Check extensions and browser UI. |
| `blinterp` | false | false | Disable the separate baseline interpreter for this experiment. Benchmark CPU and responsiveness. |
| `wasm`, `wasm_baselinejit`, `wasm_trustedprincipals` | false | false | Cover the API, remaining compiler and trusted exception. Test PDF viewing, translations and extensions. |
| `javascript.enabled` | true | false | Dynamic pages remain possible in Hardened. Strict can break navigation and logins. |
| `webgl.disabled` | true | true | Some interactive maps and graphics will fail. |
| `media.peerconnection.enabled`, `network.http.http3.enable` | false | false | No browser peer connections or HTTP/3. Check ordinary HTTPS and media. |

Keep JIT, Wasm and network locks identical across modes. Start a separate
process with a fresh temporary profile for a mode change. Prevent accidental
reuse of a running browser. Reject an unknown mode. Keep the same settings
for extensions until a documented compatibility decision. Disabling a web API
can make archvm more distinctive, even when it reduces exposed functionality.

## Ordered work and acceptance checks

### 1. Verify DNS and the package before wider browsing tests

- [ ] Rebuild through the world pipeline. Record commit, package hash, active
  policies, test profile and image ID. Run [the DNS test](../../test/archvm-librewolf-dns.sh)
  on the installed package without file replacement. Keep a separate negative
  control on an isolated network. Check every requested site result independently.
- [ ] Assert `network.proxy.socks5_remote_dns=true` and locked explicitly,
  including a conflicting user.js. Test this key independently of the AutoConfig
  parser. `socks_remote_dns` controls SOCKS4. Proxy.UseProxyForDNS sets both.
  Keep `network.dns.disabled=true`, `network.trr.mode=5`, and
  `network.dns.blockDotOnion=true`. Verify both HTTP and HTTPS onions.
- [ ] In an enforcing guest, confirm that only Tor's 9150 socket receives
  browser destination names. Check loopback and external interfaces separately,
  including startup and idle, Tor down, restart and a fresh guest. Require
  zero browser resolver requests to local DNS, no direct external packets,
  and no configured DoH provider in use. Avoid retaining real browsing names.
  Port 53 counters alone cannot measure DNS over HTTPS.
- [ ] Test the separate [guest DNS path](../../overlay-archvm/rootfs/etc/tor/torrc)
  under the [guest nft rules](../../overlay-archvm/rootfs/etc/nftables.d/archvm.nft)
  with a system client. Expect UDP 53 to reach DNSPort 5353 and an automapped
  IPv4 connection to reach TransPort 9040. Browser use of that path would
  lose browser-specific isolation. Check the expected failure of unsupported
  queries and Tor unavailability. Keep KI-AV-027 open until guest evidence exists.

### 2. Enforce the runtime policy, then test a build without JIT

- [ ] Apply the table to both startup modes and verify values and locks after
  restart. Repeat the page and dedicated worker tests, plus iframe, shared and
  service workers on a controlled secure origin. Validate Strict with a static
  marker and a known-working positive control. Keep automation privileges out
  of production and public browsing.
- [ ] Compare ordinary page load, search, forms, uBlock Origin, downloads,
  PDF, fonts, canvas, video, memory, startup time and CPU with stock. Use
  repeated wall-clock measurements outside the page. Inspect WebGL on Xephyr.
  Track compatibility failures separately from security failures.
- [ ] Build a separate x86_64 candidate with `--disable-jit`. Verify
  `JS_CODEGEN_NONE` in generated configuration from `js/moz.configure`.
  Check package build, PGO, startup and the same tests. Review executable
  memory requirements per process under SELinux before narrowing permissions.
  Retain the sandbox. A successful preference test cannot certify a JIT-free
  binary. Record a failed build as a compatibility finding.

### 3. Separate sites and improve onion diagnostics

- [ ] Test two controlled first parties with a shared subresource. Require
  separate Tor isolation groups per first party and consistent grouping for
  its subresources. Check redirects, workers and a new session. Compare
  isolation identifiers without retaining credentials. Exit IP is inconclusive.
- [ ] Distinguish site circuit renewal from a full identity reset. Verify
  cookies, storage, caches, service workers, downloads and old processes.
  Avoid giving browser content direct access to Tor's control socket.
- [ ] For KI-AV-026 coordinate ExtendedErrors on the browser listener with
  explicit handling of 0xF0–0xF7. Retest all eight offline. Preserve distinct
  TLS and generic SOCKS failures. Never suggest changing DNS to fix a missing
  onion descriptor. [RFC 7686](https://www.rfc-editor.org/rfc/rfc7686.html)
  describes special handling of onion names.

### 4. Review the release as a whole

- [ ] Compare the guest with Tor Browser on the same controlled pages for
  viewport buckets, fonts, language, timezone, canvas and exposed APIs.
  Evaluate letterboxing with Xephyr. Document remaining differences.
- [ ] Retest the browser profile, Tor and nft isolation, SELinux Enforcing,
  child process sandbox, crash logs and memory after each upstream update.
  Record the Firefox base and security update lag for each build. Preserve
  a working security update path during any custom patch maintenance.
