# archvm update 2026-12-22 (interim, rewritten at the end of the run)

Snapshot `20261222` (Arch archive 2026/12/22), plan in reports/20261222T1727Z-archvm-update-survey.md.
Delta: 97 bases (librewolf and the 5 not-in-world bases excluded). All downloads of this run went through Tor.

## State at 20:55 UTC
- 83 light bases built on the new image `localhost/hardarch-world:20261222` (snapshot dir `/srv/hardarch/world/snap-20261222`): all ok, no change in the
  SHSTK unmarked lists against the previous build; one needed a patch (python-dnspython) and protobuf took the fallback flags once (below).
- Heavy bases (glibc, llvm, openssl, systemd, qemu, mesa, nss, ...) still building.
- Kernel 7.3.10.hardened1 + LKRG 14b2dcc built and boot-tested (see the kernel section of the final report).

## Failures and fixes so far
| item | cause | fix |
|---|---|---|
| python-dnspython rc=4 | pins uv_build<0.14.0, snapshot has 0.14.0 | world/patches/python-dnspython.sh (4e87fbd) |
| protobuf main build rc=4 | Bazel: bcr.bazel.build answers 403 to a Tor exit; first try also releases.bazel.build 403 | bazelisk from GitHub, HTTP bridge (9cc756f); the main build was retried, the first run finished only on the fallback flags |
| libgcrypt.sh, qemu.sh refused the new PKGBUILDs | Arch changed validpgpkeys; 57 -> 55 _pick lines | f39f2a1, 5fefe2e |
| tdb 1.4.16 prefetch: signature not found | samba.org serves tdb-1.4.16.tar.asc with Content-Encoding gzip stored compressed; makepkg keeps the gzip bytes | srcdest copy decompressed by hand, original kept in tmp/upd |
| nss: hg source | Mercurial has no SOCKS | tools/tor-http-bridge.py (5f1105c) |
| gpg key refreshes of some builds went direct | dirmngr ignores ALL_PROXY | use-tor (e00dd00), applies to builds started after it |
| KI-AV-037 | rmmod lkrg crashes the SLAB_VIRTUAL kernel (old kernel too) | documented |
