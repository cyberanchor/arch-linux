#!/bin/bash
# SHSTK: `CXXFLAGS="-std=c++17" ./configure` REPLACES the whole makepkg CXXFLAGS, so everything C++ (pinentry-qt) is built
# without -fcf-protection and comes out unmarked (and without any of the other hardening flags). Keep the flags.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
grep -q 'CXXFLAGS="\$CXXFLAGS -std=c++17"' PKGBUILD && exit 0
shstk_replace_once 'CXXFLAGS="-std=c++17" ./configure' 'CXXFLAGS="$CXXFLAGS -std=c++17" ./configure'
grep -q 'CXXFLAGS="\$CXXFLAGS -std=c++17"' PKGBUILD || { echo "pinentry.sh: edit failed" >&2; exit 1; }
