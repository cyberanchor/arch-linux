#!/bin/bash
# SHSTK: Rust binary -> force the mark at link time. Cargo.lock (netavark 2.1.0) has no stack-switching crate
# (stacker/psm/corosensei/context/generator/may); tokio async = state machines on the normal stack. IBT absent (Rust).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_rust build
shstk_done || { echo "netavark.sh: edit failed" >&2; exit 1; }
