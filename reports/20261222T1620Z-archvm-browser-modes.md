# archvm | LibreWolf modes after the owner's decisions (pre-build)

22 December 2026, 16:20 UTC, workserver. Code: 7c2653b (WebAssembly switch, no per-site circuits, no `--disable-jit`).

Package: librewolf-161.0.0_1-1.1 from the world build of 925bcdf (sha256 `f3aa630b…d881`), hardened-malloc 14-1.1
(`91ef4ed0…67b5`). `PREBUILD=1` appends the new `librewolf-archvm.cfg` to the installed `librewolf.cfg` (a later
`lockPref` wins), so the lock file and launcher are tested before the 162 build. The onion error patch is not in this
package and is not tested here.

| Test | Hardened | Hardened, WebAssembly on | Strict |
| --- | --- | --- | --- |
| [Offline](../test/archvm-browser-offline.sh): locked prefs read back | 48 | 48 | 48 |
| Page result (sum / `typeof WebAssembly` page / worker / `RTCPeerConnection` / wasm module) | `2399992/undefined/undefined/undefined/none` | `2399992/object/object/undefined/42` | `static` (no scripts) |
| Page and third-party image through the SOCKS fixture, A/B/A | yes | yes | yes |
| SOCKS credentials sent | none | none | none |
| [X11](../test/archvm-browser-x11.sh): own Xephyr display, marker title, X client without cookie refused, profile removed | PASS | PASS | PASS |

The hostile user.js of the offline test sets `javascript.options.wasm` and `ion` true and `socks5_remote_dns`
false; the lock wins in all three modes. WebAssembly instantiates a module with every JS JIT tier locked off
(`blinterp`, `baselinejit`, `ion`, `native_regexp`), as Codex also found independently (b42697f).

Negative control: the new recipe test fails (rc=2) on the 3c26ca8 patches (no `archvm-wasm.desktop`).

The same session: the rebuilt package passes test/archvm-librewolf-dns.sh (KI-AV-027, a739a36) and the
hardened_malloc test 17/17. Next: LibreWolf 162.0.1-1 (Arch recipe 162.0.1_1-1; source signature good, onion patch
applies with `--fuzz=0`) built with all of the above, then every test on that archive.
