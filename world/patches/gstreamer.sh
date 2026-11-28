#!/bin/bash
# SHSTK: libunwind (and libdw backtrace support) are not shadow-stack marked and libgstreamer-1.0 would
# pull them into every gst process -> build the core without them. gst-ptp-helper and dots-viewer are Rust
# -> force the mark at link time (Cargo.lock: no stack-switching crates, plain call/ret is correct).
set -euo pipefail
f=PKGBUILD
grep -q 'gstreamer:libunwind=disabled' "$f" && exit 0
die() { echo "gstreamer.sh: $*" >&2; exit 1; }

a='    -D gstreamer:dbghelp=disabled'
[ "$(grep -cxF "$a" "$f")" = 1 ] || die "meson option anchor not found exactly once"
sed -i "\|^$a\$|a\\
    -D gstreamer:libdw=disabled\\
    -D gstreamer:libunwind=disabled" "$f"

[ "$(grep -cx 'build() {' "$f")" = 1 ] || die "build() { not found exactly once"
sed -i "/^build() {\$/a\\
  # SHSTK: mark Rust output (gst-ptp-helper, dots-viewer) and meson-linked objects\\
  export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
  export LDFLAGS+=' -Wl,-z,shstk'" "$f"

# package_gstreamer: drop libunwind from depends (4-space indent = depends entry), and from makedepends (2-space)
[ "$(grep -cx '    libunwind' "$f")" = 1 ] || die "package depends libunwind not found exactly once"
[ "$(grep -cx '  libunwind' "$f")" = 1 ] || die "makedepends libunwind not found exactly once"
sed -i -e '/^    libunwind$/d' -e '/^  libunwind$/d' "$f"
grep -q 'libunwind=disabled' "$f" && grep -q 'z,shstk' "$f" || die "edit failed"
