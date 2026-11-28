#!/bin/bash
# SHSTK: libxdp's test programs (usr/share/xdp-tools/tests/libxdp/{check_kern_compat,test_dispatcher_versions}) are
# statically linked against libxdp.a/libbpf.a and come out unmarked. They are test-only helpers (the xdp-tools package
# already removes usr/share/xdp-tools entirely) -> do not ship them in libxdp either.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_after_match '  make libxdp_install V=1' \
'  rm -rf "$pkgdir"/usr/share/xdp-tools/tests; rmdir "$pkgdir"/usr/share/xdp-tools 2>/dev/null || true  # SHSTK(hardarch)'
shstk_done || { echo "xdp-tools.sh: edit failed" >&2; exit 1; }
