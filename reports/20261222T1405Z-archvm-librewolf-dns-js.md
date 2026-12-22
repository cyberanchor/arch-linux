# archvm LibreWolf 161 | DNS, onion errors and script execution

22 December 2026 · Independent offline tests on workserver · [Decision checklist](../docs/archvm/BROWSER-HARDENING.md)

**The DNS locks survived a conflicting profile. A SOCKS failure reproduced
`dnsNotFound` without any external network. Disabling the optimizing Wasm
compiler alone still allowed Wasm in a page and a dedicated worker.**

## Scope and controls

- Same [package and image hashes](20261222T1038Z-archvm-librewolf.md) for
  LibreWolf 161.0.0_1-1.1 (SHA-256 `8641be46ec8cf9f680b7aaacdcb9d11334bc13e5723848b38303169a6770b496`)
  and hardened-malloc 14-1.1. The old binary was installed from local packages.
  The candidate was simulated by appending the [AutoConfig file](../world/patches/librewolf-archvm.cfg)
  from `925bcdf` and merging the two JSON policies from its [recipe](../world/patches/librewolf.sh)
  into the installed files. This skips package assembly. Repeat on the rebuilt archive before closing KI-AV-027.
- Disposable Podman, network disabled, 6 GiB memory, 512 MiB shared memory,
  global allocator preload, unprivileged headless browser. Each case used a new
  process and profile. No Tor daemon, external service or guest firewall was involved.
  Test-only Marionette read preferences using `Services.prefs` and `prefIsLocked`.
  All test files and settings stayed outside the release image.
- On this binary the command-line system access switch alone failed to enter
  Marionette's chrome context. The isolated test also required
  `MOZ_REMOTE_ALLOW_SYSTEM_ACCESS=1`. Keep privileged automation offline.
- One attempt at the error matrix with a 500-task container limit failed with a
  timer error and four child SIGSEGV log entries. The repeat at 1,500 sampled
  519–523 tasks, with zero pids.max events and no matching child signal lines.
  Resource pressure is plausible. The first failure's cause remains unconfirmed.
  All results below use the completed repeats at 1,500.

## DNS and proxy controls

The control used the seven networking preferences from the surf profile at
`8176f15`. The conflicting candidate user.js requested direct connections,
port 9050, SOCKS5 remote DNS off, native DNS on, the onion guard off and TRR
mode 3. The following values came from the running browser.

| Preference | Control, all unlocked | Candidate, all locked |
| --- | --- | --- |
| network.proxy.socks_port | 9050 | 9150 |
| network.proxy.socks5_remote_dns | true | true |
| network.dns.disabled | true | true |
| network.dns.blockDotOnion | true | true |
| network.trr.mode | 5 | 5 |
| network.proxy.allow_hijacking_localhost | false | true |

Two loopback-only SOCKS5 test listeners accepted the handshake, recorded the
CONNECT name and port, and returned an error without forwarding anything.
Both `archvm.test` and the NYT onion hostname from the surf list arrived as
domain names (ATYP 3) on 9050 for the control and 9150 for the candidate.
This proves hostname delegation for these requests. It does not measure
all background lookups, system DNS, guest egress or Tor availability.

In the 161.0-1 source archive, `nsProtocolProxyService::SOCKSRemoteDNS`
reads separate SOCKS4 and SOCKS5 flags. `StaticPrefList.yaml` defaults
`socks5_remote_dns` to true. `ProxyPolicies.sys.mjs` sets **both** flags
for UseProxyForDNS and locks both for Locked. This explains why the SOCKS5
flag was locked even though the candidate's AutoConfig names only the SOCKS4 flag.
`nsHostResolver::NativeLookup` and `TrrLookup` check `network.dns.disabled`.
The local DNS service's onion guard can stay on with remote SOCKS resolution.

### Separate live controls on workserver

I reviewed the [DNS harness](../test/archvm-librewolf-dns.sh) logs under
`/srv/hardarch/tmp-av/dns/`. These networked runs are separate from the
offline experiment and used a conflicting user.js.

| Run on 22 December UTC | Configuration | Site results | Browser UID drops / final drops |
| --- | --- | --- | --- |
| 14:07:23 | Original package, privileged readback also failed | 0/4 | 34 / 0 |
| 14:09:19 | Second negative control | 0/4 | 40 / 0 |
| 14:10:24 | LOCK_OVERLAY replacing configuration and policies | 4/4 | 0 / 0 |

The overlay run passed the Tor check, Wikipedia, DuckDuckGo onion and Tor
Project HTTP onion. The older controls had browser traffic blocked by nft.
A drop counter cannot identify every packet as DNS or establish that any of
these packets reached an external resolver. The live harness at `1cca7fb`
uses port 9150 for both Tor and diagnostic curl. Its preference checklist
comes from AutoConfig, so independently assert the policy-only SOCKS5 flag.
The guest Tor listener lacks the harness's ExtendedErrors option.

## KI-AV-026 | One hostname, nine forced SOCKS replies

The [surf run](20261222T123055Z-archvm-librewolf-surf-review.md) showed
`dnsNotFound` for NYT and a separate curl request returned 4. In the
[onion smoke run](20261222-archvm-onion.md) with ExtendedErrors the browser
showed `connectionFailure` and curl returned 240. Those were separate requests.
The offline test held the NYT hostname and candidate constant and controlled
each CONNECT reply. The listener received the hostname on 9150 in all nine cases.

| SOCKS5 reply | Meaning | LibreWolf document error |
| --- | --- | --- |
| 0x04 | Host unreachable | dnsNotFound |
| 0xF0 / 0xF1 | Descriptor missing / invalid | connectionFailure for both |
| 0xF2 / 0xF3 | Introduction / rendezvous failed | connectionFailure for both |
| 0xF4 / 0xF5 | Client authorization missing / wrong | connectionFailure for both |
| 0xF6 / 0xF7 | Address invalid / introduction timed out | connectionFailure for both |

LibreWolf's `netwerk/socket/nsSOCKSIOLayer.cpp` maps 4 to PR_BAD_ADDRESS_ERROR.
The eight [Tor extension replies](https://spec.torproject.org/socks-extensions.html)
take the default PR_CONNECT_REFUSED_ERROR path. [Tor Browser's corresponding code](https://gitlab.torproject.org/tpo/applications/tor-browser/-/blob/tor-browser-153.9.0esr-16.0-1-build2/netwerk/socket/nsSOCKSIOLayer.cpp#L970)
distinguishes all eight. A missing descriptor at the time of a request cannot
establish permanent downtime. This error page alone provides no evidence of a DNS leak.

## Four browser starts with local HTML

Each non-stock case used the candidate DNS policy and the [specified preference sets](../docs/archvm/BROWSER-HARDENING.md).
The bridge case models only the five IronFox JIT controls and the disabled
trusted JIT exception on desktop LibreWolf. IronFox itself was not run.

| Case | Page script and DOM | Page Wasm | Dedicated worker Wasm | blinterp / wasm_baselinejit |
| --- | --- | --- | --- | --- |
| Original package, clean profile | ran | instantiated | instantiated | on / on |
| IronFox JIT controls only, plus DNS policy | ran | instantiated | instantiated | on / on |
| Hardened | ran | undefined | undefined | off / off, locked |
| Strict | static title retained | script did not run | no worker started | off / off, locked |

Reproduction protocol for a local file in a fresh profile per case

1. Start with title `static`. Run three sums of `j % 17` for integers 0 through
   299999, write a DOM marker and send the worker result back to the title.
   All three scripted cases returned 2399992 on each pass and the DOM marker.
2. In the page and a Blob worker, read `typeof WebAssembly`. When present,
   construct a module and instance from the valid empty module bytes
   `00 61 73 6d 01 00 00 00`. The test covers module creation and instantiation.
3. Poll the title for about nine seconds. Strict retained the static title and
   `javascript.enabled=false` was locked. The script cannot test Wasm when it never runs.
4. Read back the configured booleans and lock states. Both hardened modes
   locked all ten engine controls off, WebGL disabled, WebRTC and HTTP/3 off.
   WebGL context creation already failed in stock headless mode, so a GPU-enabled
   guest needs a separate test. Timer precision was insufficient for a speed comparison.

These are functional and preference checks. They do not establish the absence
of executable code generation, coverage of privileged components or the
performance and compatibility of a build compiled without JIT support.
