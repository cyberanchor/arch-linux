#!/bin/bash
# criu builds with its own -Werror. Two of the extra hardening flags trip it:
#  - -fstrict-flex-arrays=3: `struct iovec iovs[0]` trailing arrays -> -Werror=array-bounds (use level 2)
#  - -ftrivial-auto-var-init=zero: criu/tls.c "'packet' may be used uninitialized" false positive -> keep it a warning
# SHSTK: plugins/{amdgpu,cuda}/Makefile hard-code PLUGIN_CFLAGS and ignore CFLAGS, so usr/lib/criu/*_plugin.so come out
# without IBT/SHSTK (plain gcc here does not default to -fcf-protection). Append -fcf-protection=full to PLUGIN_CFLAGS
# (proper marking by the compiler, no forced link flag; the plugins are ordinary C, no stack switching).
set -euo pipefail
. "$(dirname "$0")/_lib-flex2.sh"
. "$(dirname "$0")/_lib-shstk.sh"
flex2 PKGBUILD
addcflags '-Wno-error=maybe-uninitialized'
shstk_done || shstk_before_match '  make criu crit amdgpu_plugin docs' \
"  sed -i 's/^\\(PLUGIN_CFLAGS[[:space:]]*:=.*\\)\$/\\1 -fcf-protection=full/' plugins/amdgpu/Makefile plugins/cuda/Makefile  # SHSTK(hardarch)
  grep -q 'fcf-protection=full' plugins/amdgpu/Makefile && grep -q 'fcf-protection=full' plugins/cuda/Makefile || { echo 'criu: PLUGIN_CFLAGS anchor missing in plugins/*/Makefile' >&2; exit 1; }  # SHSTK(hardarch)"
shstk_done || { echo "criu.sh: shstk edit failed" >&2; exit 1; }
