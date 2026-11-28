#!/bin/bash
# criu builds with its own -Werror. Two of the extra hardening flags trip it:
#  - -fstrict-flex-arrays=3: `struct iovec iovs[0]` trailing arrays -> -Werror=array-bounds (use level 2)
#  - -ftrivial-auto-var-init=zero: criu/tls.c "'packet' may be used uninitialized" false positive -> keep it a warning
set -euo pipefail
. "$(dirname "$0")/_lib-flex2.sh"
flex2 PKGBUILD
addcflags '-Wno-error=maybe-uninitialized'
