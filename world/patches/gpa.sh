#!/bin/bash
# gpa 0.11.1 (archvm P7, own PKGBUILD pkgbuilds/gpa): the uiserver start (src/server.c, after "using server socket ...") aborts with
# "*** buffer overflow detected ***" under -fstrict-flex-arrays=3 + _FORTIFY_SOURCE=3, the same family of old struct-hack
# arrays as in gnupg and libksba. Build with -fstrict-flex-arrays=1 (trailing [1]/[0]/[] stay flexible); FORTIFY=3 and all
# other hardening stay on.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
flex1 PKGBUILD
