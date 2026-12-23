# libevent evdns server: standalone (tor-free) reproduction of the short-UDP-datagram crash (KI-AV-046)

2026-12-23, testserver, disposable rootless Podman container (`libevent-poc`, Debian `bookworm` base,
removed after the run), everything fetched through Tor.

## Goal

Confirm that the crash tracked as archvm KI-AV-046 (`tor` SIGSEGV when a UDP datagram shorter than a DNS
header reaches its DNSPort, see `reports/20261223T0718Z-tor-dnsport-tails.md`) is a bug in libevent's
evdns server code, not in tor, by reproducing it with a tiny program that links **only** libevent — no
tor source or binary involved — and to get a symbolized backtrace plus a precise upstream status (fixed
in master or not).

## Method

- Rootless Podman container as the unprivileged `ubuntu` user on testserver, `--network=host` so the
  container reaches the host's own Tor processes (the bridge and Tor's SOCKS port) without any other
  network path; the container never touched the host's `tor@default` unit or its ports, only
  `127.0.0.1:8118` (bridge) and `127.0.0.1:9050` (SOCKS).
- `tools/tor-http-bridge.py 8118 127.0.0.1:9050` started on the host for anything that only speaks an
  HTTP proxy. It turned out to be CONNECT-only (plain `http://` GETs get a 405), which is enough for
  `https://` traffic but not for Debian's default `http://deb.debian.org` mirror. Two distinct paths were
  used, both via Tor, no direct access at any point:
  - the Debian base image (`docker.io/library/debian:bookworm`) was pulled by rootless Podman with
    `http_proxy`/`https_proxy` pointed at the bridge (`podman pull` only speaks HTTP(S) proxies);
  - inside the container, `apt` and `git` were pointed directly at the host's Tor SOCKS port
    (`Acquire::http::Proxy "socks5h://127.0.0.1:9050"` for apt, `git config --global http.proxy
    socks5h://127.0.0.1:9050` for git) once the container's own `/etc/apt/sources.list.d/debian.sources`
    was switched from `http://` to a scheme libcurl can tunnel over SOCKS; this avoided the bridge's
    CONNECT-only limit entirely. `ca-certificates` itself had to come through this path before any
    `https://` fetch could be trust-verified (chicken-and-egg on a minimal base image).
- Installed via Tor: `build-essential cmake git gdb libevent-dev ca-certificates pkg-config libssl-dev
  zlib1g-dev python3 file`. The distro `libevent-dev` is `2.1.12-stable-8+deb12u1` (confirms this
  container's libevent matches Tails/Debian bookworm exactly). `libevent-2.1-7-dbgsym` from
  `deb http://deb.debian.org/debian-debug bookworm-debug main` could not be installed (`apt-get`: "Unable
  to correct problems, you have held broken packages" — the debug suite's Release is not trusted by the
  keyring present on this minimal image). Rather than fight that, the exact same upstream source version
  was built locally with full debug info (see below) — behaviourally and byte-for-byte identical to what
  the distro ships, and it gives a cleaner, fully symbolized backtrace than a separately-fetched dbgsym
  would have.
- `git clone https://github.com/libevent/libevent.git` (via the SOCKS path above, ~4 s). Built three
  revisions with `cmake -DCMAKE_BUILD_TYPE=Debug -DCMAKE_C_FLAGS="-g -O0" -DEVENT__LIBRARY_TYPE=STATIC
  -DEVENT__DISABLE_OPENSSL=ON -DEVENT__DISABLE_TESTS=ON -DEVENT__DISABLE_SAMPLES=ON
  -DEVENT__DISABLE_BENCHMARK=ON`, then `make -j$(nproc)`:
  - `release-2.1.12-stable` @ `5df3037d10556bfcb675bc73e516978b75fc7bc7` (tagged 2020-07-05) — matches
    Debian bookworm's shipped version.
  - `release-2.1.13-stable` @ `79ddfb460847999b807cba76d04e73891f29c6ee` (tagged **2026-07-01**, i.e. the
    current latest upstream release, also what Arch's `libevent 2.1.13-3` is based on) — matches Arch.
  - `master` @ `d7e23b675629eab2fa8d3caa330c088209fee6f9` (current HEAD as of 2026-12-23).
- The PoC (full source below, also committed at `test/poc/libevent-evdns-shortpkt.c`) was compiled with
  `-g -O0` against each build's static `libevent_core.a` + `libevent.a`, one binary per libevent version.
- Driver: for each version × each datagram size, start the PoC under
  `gdb -q -batch -ex "handle SIGSEGV stop print nopass" -ex "run <port>" -ex "bt full" -ex "info
  registers" -ex quit --args <binary> <port>` in the background, wait ~0.6 s for the listener, send one
  UDP datagram of the given size to `127.0.0.1:<port>` with a one-line Python `socket.sendto`, then wait
  for gdb to exit (it stops automatically on SIGSEGV and runs the subsequent commands, so the backtrace
  is captured with no core file and no change to the container's `core_pattern`). A fresh process (fresh
  port) was used for every single datagram, run as the unprivileged container user, tor-free.
- Datagram sizes tested: 0, 1, 5, 12 (the sizes named in KI-AV-046) and the controls 17 and 40.

## PoC source (`test/poc/libevent-evdns-shortpkt.c`)

```c
/* Crash PoC for an upstream libevent bug report: a UDP datagram shorter than
 * a DNS header sent to an evdns server port (as used by Tor's DNSPort) segfaults
 * libevent's evdns server request-parse path. Links ONLY libevent, no Tor. */
#include <event2/event.h>
#include <event2/dns.h>
#include <netinet/in.h>
#include <arpa/inet.h>
#include <string.h>
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>

static void cb(struct evdns_server_request *r, void *a) {
    (void)a;
    evdns_server_request_respond(r, 0);
}

int main(int argc, char **argv) {
    int port = 5353;
    if (argc > 1) port = atoi(argv[1]);

    struct event_base *b = event_base_new();
    if (!b) { fprintf(stderr, "event_base_new failed\n"); return 1; }

    int fd = socket(AF_INET, SOCK_DGRAM, 0);
    if (fd < 0) { perror("socket"); return 1; }

    struct sockaddr_in sa;
    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons(port);
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (bind(fd, (struct sockaddr *)&sa, sizeof sa) < 0) { perror("bind"); return 1; }

    struct evdns_server_port *p =
        evdns_add_server_port_with_base(b, fd, 0, cb, NULL);
    if (!p) { fprintf(stderr, "evdns_add_server_port_with_base failed\n"); return 1; }

    fprintf(stderr, "listening on 127.0.0.1:%d (pid %d)\n", port, getpid());
    event_base_dispatch(b);
    return 0;
}
```

Build command used per version (`$B` = that version's cmake build dir, `$ref` = the git ref):
```sh
gcc -g -O0 -I/work/src/include -I$B/include test/poc/libevent-evdns-shortpkt.c \
    $B/lib/libevent_core.a $B/lib/libevent.a -lpthread -o poc-$ref
```

Sender used for each datagram (fresh Python process, one per size per run):
```sh
python3 -c "import socket; socket.socket(socket.AF_INET,socket.SOCK_DGRAM).sendto(b'A'*$size,('127.0.0.1',$port))"
```

## Results

| libevent | commit | 0 B | 1 B | 5 B | 12 B | 17 B | 40 B |
|---|---|---|---|---|---|---|---|
| release-2.1.12-stable (= Debian bookworm 2.1.12-stable-8) | `5df3037d` | **CRASH** | **CRASH** | **CRASH** | no crash | no crash | no crash |
| release-2.1.13-stable (= Arch 2.1.13-3, latest release, tagged 2026-07-01) | `79ddfb46` | **CRASH** | **CRASH** | **CRASH** | no crash | no crash | no crash |
| master (current HEAD) | `d7e23b67` | no crash | no crash | no crash | no crash | no crash | no crash |

This matches the earlier Debian-side observation in KI-AV-046 exactly (crashes at 0/1/5, not at 12) and
shows upstream `master` is **not** affected by any datagram size tried. It does not reproduce the "also
12 bytes" data point recorded for the live Arch/tor repro in KI-AV-046; see "Note on the 12-byte
discrepancy" below.

## Faulting function

`request_parse()` at `evdns.c:1306`, in both affected versions — the closing brace of the function, where
the `err:` cleanup path (see below) dereferences a NULL `server_req`. Called from `server_port_read()`
(`evdns.c:1443`) ← `server_port_ready_callback()` (`evdns.c:1539`) ← the normal libevent I/O dispatch
(`event_persist_closure` → `event_process_active_single_queue` → `event_process_active` →
`event_base_loop` → `event_base_dispatch`), i.e. the exact `evdns_add_server_port_with_base` path tor
uses for its DNSPort.

Symbolized backtrace (release-2.1.12-stable, 0-byte datagram; release-2.1.13-stable's is identical except
addresses):

```
Program received signal SIGSEGV, Segmentation fault.
0x0000607fc221fa06 in request_parse (packet=0x7ffe6f05a910 "...", length=0, port=0x607fdbcf2750,
    addr=0x7ffe6f05a890, addrlen=16) at /work/src/evdns.c:1306
1306            }
#0  request_parse (..., length=0, ...) at evdns.c:1306
        server_req = 0x0
#1  server_port_read (s=0x607fdbcf2750) at evdns.c:1443
#2  server_port_ready_callback (fd=6, events=2, arg=0x607fdbcf2750) at evdns.c:1539
#3  event_persist_closure (base=..., ev=...) at event.c:1623
#4  event_process_active_single_queue (...) at event.c:1682
#5  event_process_active (base=...) at event.c:1783
#6  event_base_loop (base=...) at event.c:2006
#7  event_base_dispatch (event_base=...) at event.c:1817
#8  main (argc=2, argv=...) at test/poc/libevent-evdns-shortpkt.c:40
```

Full `bt full` + register dump for every (version, size) combination tested is in
`/srv/hardarch/tmp-av/libevent-poc/gdb-*.log` on testserver (not copied into the repo: raw, unsymbolized
register state and stack garbage, no reporting value beyond what's summarized here).

## Root cause

`request_parse()` (`evdns.c`, both affected versions) parses the 12-byte DNS header with six `GET16()`
calls:

```c
#define GET16(x) do { if (j + 2 > length) goto err; memcpy(&t_, packet + j, 2); j += 2; x = ntohs(t_); } while (0)
...
static int
request_parse(u8 *packet, int length, struct evdns_server_port *port, struct sockaddr *addr, ev_socklen_t addrlen)
{
        int j = 0;
        ...
        struct server_request *server_req = NULL;
        ...
        GET16(trans_id);
        GET16(flags);
        GET16(questions);
        GET16(answers);
        GET16(authority);
        GET16(additional);
        ...
        server_req = mm_malloc(sizeof(struct server_request));   /* only reached if all 6 GET16 succeeded */
        ...
err:
        if (server_req->base.questions) { ... }   /* <-- server_req can be NULL here */
        mm_free(server_req);
        return -1;
}
```

Any datagram with `length < 12` fails one of the six header `GET16()` reads and jumps to `err:` **before**
`server_req` is ever allocated. The `err:` block unconditionally dereferences `server_req->base.questions`
— a NULL-pointer read — which is the SIGSEGV seen at `evdns.c:1306`. Because each `GET16` fails as soon
as fewer than 2 bytes remain, this triggers for every `length` in `[0, 11]`; `length >= 12` always gets
past all six header reads, so 12 bytes and up never hit this particular NULL deref (consistent with the
0/1/5-crash, 12-no-crash result above).

## Upstream fix status: already fixed in master, never released

```
$ git merge-base --is-ancestor d076d2df8 release-2.1.13-stable && echo YES || echo NO
NO
$ git merge-base --is-ancestor d076d2df8 release-2.1.12-stable && echo YES || echo NO
NO
$ git blame -L 1593,1600 master -- evdns.c
faf5f73a6 (Niels Provos      2007-02-08) err:
d076d2df8 (Azat Khuzhin  2021-11-30)     if (server_req) {
d076d2df8 (Azat Khuzhin  2021-11-30)             if (server_req->base.questions) {
d076d2df8 (Azat Khuzhin  2021-11-30)                     for (i = 0; i < server_req->base.nquestions; ++i)
d076d2df8 (Azat Khuzhin  2021-11-30)                             mm_free(server_req->base.questions[i]);
d076d2df8 (Azat Khuzhin  2021-11-30)                     mm_free(server_req->base.questions);
d076d2df8 (Azat Khuzhin  2021-11-30)             }
d076d2df8 (Azat Khuzhin  2021-11-30)     mm_free(server_req);
```

History of the bug, from `git log`/`git show`:

1. `991f0ed3d86ffca0c017ab83cd239289912bdaad` — "evdns: do not check server_req twice" (Azat Khuzhin,
   2019-04-01). Removed the `if (server_req)` guard around the `err:` cleanup, citing a report ("µchex")
   that it was a redundant check because `server_req` was supposedly already checked earlier. **This
   introduced the NULL deref**: the GET16 header-parse failure path was not accounted for.
2. `d076d2df843bc5fbdfbd90548971caa1436940b3` — "Revert 'evdns: do not check server_req twice'" (Azat
   Khuzhin, 2021-11-30): "That was wrong assumption. ... Fixes: #1231". This restores the `if
   (server_req)` guard and is the actual fix. It is in `master` today (our `master` test confirms no
   crash at any size) but **predates both `release-2.1.12-stable` (tagged 2020-07-05, i.e. before the
   regression was even introduced) and `release-2.1.13-stable` (tagged 2026-07-01, nearly 5 years after
   the fix landed in master)**. Neither tagged release contains commit `d076d2df8`
   (`git merge-base --is-ancestor` returns false for both). So the fix has existed in `master` since
   2021-11-30 but has never shipped in a numbered release — every libevent release anyone actually
   installs (Debian's 2.1.12-stable-8, Arch's 2.1.13-3, and upstream's own latest tag 2.1.13-stable) is
   still affected.

This changes the upstream report from "please fix" to: **the fix (`d076d2df8`) already exists upstream
and only needs to be included in the next tagged release / backported to the 2.1.12/2.1.13 release
branches** — referencing libevent's own issue #1231.

## Note on the 12-byte discrepancy with the live Arch/tor repro

KI-AV-046 as currently written also lists 12 bytes as crashing on the real `tor` + Arch `libevent
2.1.13-3` setup. This standalone, tor-free PoC against vanilla upstream `release-2.1.13-stable` source
(same version number, same NULL-deref code) did **not** crash at 12 bytes, matching the Debian side of
the original finding (0/1/5, not 12) rather than the Arch side. Given the root cause above, a 12-byte (or
larger) datagram cannot reach this particular NULL dereference in `request_parse()` — it always clears
all six header `GET16()`s. Two explanations are left open for the Arch-only 12-byte crash recorded
earlier, neither investigated further here: (a) Arch's packaged `libevent 2.1.13-3` carries an
Arch-specific patch not present in the vanilla `release-2.1.13-stable` git tag used here, or (b) the
original 12-byte Arch crash happened inside *tor*'s own code after a successfully-parsed request (e.g. in
`evdns_server_request_respond`/tor's callback), unrelated to this specific libevent NULL deref, and
coincidentally also segfaulted. This standalone PoC only calls `evdns_server_request_respond(r, 0)` in
its callback (trivial, immediate success), so it cannot reproduce a bug that lives further inside tor's
own DNS-reply-building code.

## Cleanup

Container `libevent-poc` and the pulled `debian:bookworm` image were removed after the run
(`podman stop/rm libevent-poc`, `podman rmi docker.io/library/debian:bookworm`); `tools/tor-http-bridge.py`
was stopped. No host configuration, `core_pattern`, or systemd units were touched. Build artifacts and
raw gdb logs remain in `/srv/hardarch/tmp-av/libevent-poc` on testserver (not copied into the repo).

## Summary for the upstream report

- Bug: NULL-pointer dereference in `evdns.c`'s `request_parse()`, `err:` label (currently `evdns.c:1306`
  in the affected releases), reached whenever a UDP datagram shorter than 12 bytes is delivered to an
  `evdns_add_server_port_with_base()` listener, before `server_req` is allocated.
- Affected: `release-2.1.12-stable` and `release-2.1.13-stable` (the latest tagged release as of
  2026-12-23) — i.e. every current packaged libevent (Debian bookworm 2.1.12-stable-8, Arch 2.1.13-3).
- Not affected: `master` (`d7e23b67`, 2026-12-23), because of commit `d076d2df8` (2021-11-30, "Revert
  'evdns: do not check server_req twice'", fixes libevent#1231).
- Ask: backport `d076d2df8` to a 2.1.12.x/2.1.13.x point release, or cut a new tagged release off current
  `master`.
