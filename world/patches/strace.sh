#!/bin/bash
# SHSTK: libunwind has no shadow-stack support (see docs/SHADOW-STACK.md) and stays unmarked; a binary that links it loses
# the shadow stack for the whole process. strace only needs it for `-k` stack traces: use libdw (elfutils, marked) instead.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
grep -q 'with-libdw' PKGBUILD && exit 0
shstk_replace_once '--with-libunwind' '--with-libdw'
shstk_replace_once '  libunwind' '  elfutils'
grep -q 'with-libdw' PKGBUILD || { echo "strace.sh: edit failed" >&2; exit 1; }
