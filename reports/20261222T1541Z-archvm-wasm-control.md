# LibreWolf 161 | Independent WebAssembly switch check

On 22 December 2026 at 15:41 UTC I tested a snapshot of the in-progress
AutoConfig changes in a disposable offline Podman container on workserver.
The configuration file SHA-256 was
`2791a4bede18fb3b63f03852572372dc4e0a52c1ac00df3d2dec196c5b831dfb`.
I did not change the shared recipe or replace the package.

The previous [candidate](20261222T1444Z-archvm-browser-candidate.md)
with per-site Tor credentials and a compile-time JIT removal was cancelled
while queued at 15:36:33 UTC. No archive was produced by that job.
Keep the nested display and profile tests separate from the decision about
Tor stream isolation.

## Observed on the existing binary

Inputs were the original package with SHA-256
`8641be46ec8cf9f680b7aaacdcb9d11334bc13e5723848b38303169a6770b496`,
hardened-malloc 14-1.1 and the candidate DNS policy JSON. Each run used a
new profile and process. I set the two variables directly for the
unprivileged headless browser and repeated the [local HTML and worker test](20261222T1405Z-archvm-librewolf-dns-js.md).
The driver also read back preferences and lock state.

| ARCHVM_BROWSER_MODE | ARCHVM_BROWSER_WASM | Page JS | Wasm on page / in dedicated worker |
| --- | --- | --- | --- |
| hardened | unset | DOM updated, sum 2399992 | undefined / undefined |
| hardened | 1 | DOM updated, sum 2399992 | module instantiated in both |
| strict | 1 | static title | no page script or worker, Wasm prefs locked off |
| invalid | 1 | static title | no page script or worker, Wasm prefs locked off |

In all four runs the locked values for blinterp, baselinejit, ion, jithints,
native_regexp, jit_trustedprincipals and wasm_trustedprincipals were false.
The wasm, wasm_baselinejit and wasm_optimizingjit switches were locked on
only for the second case. Keep the compiler backend available for this
option. The test cannot establish a lack of executable memory.

## Integration review

At the time of this test the launcher in `3c26ca8` cleared the environment.
A launcher supporting this option needs to pass an explicit selected value
through its clean environment. Check the new desktop action end to end.
The original test in `3c26ca8` expects literal JSON preference values,
per-site credentials and Wasm always off. Update those assertions with
the policy change. Remove the BrowserGlue filter installation for a
single SOCKS class and verify the handshake on a plain local fixture.

This test provides evidence about the configuration snapshot only. It
did not exercise LibreWolf 162, a newly compiled binary, a live Tor
connection or an enforcing guest.
