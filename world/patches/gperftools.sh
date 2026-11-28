#!/bin/bash
# SHSTK: libunwind has no shadow-stack support (see docs/SHADOW-STACK.md) and stays unmarked; linking it into libtcmalloc /
# libprofiler would switch the shadow stack off for every process that uses gperftools. The build already uses
# --enable-frame-pointers (and all of the world is built with frame pointers), so backtraces work without libunwind.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
grep -q 'disable-libunwind' PKGBUILD && exit 0
shstk_replace_once '--enable-libunwind' '--disable-libunwind'
shstk_delete_line '  libunwind'
grep -q 'disable-libunwind' PKGBUILD || { echo "gperftools.sh: edit failed" >&2; exit 1; }
