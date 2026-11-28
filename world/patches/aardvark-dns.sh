#!/bin/bash
# SHSTK: Rust binary -> force the mark at link time. Cargo.lock (aardvark-dns 2.1.0) has no stack-switching crate
# (stacker/psm/corosensei/context/generator/may); tokio async = state machines on the normal stack. IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build
shstk_done || { echo "aardvark-dns.sh: edit failed" >&2; exit 1; }
