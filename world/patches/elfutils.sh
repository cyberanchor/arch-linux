#!/bin/bash
# -fstrict-flex-arrays=3 + -Werror=array-bounds: old-style trailing `[0]` flexible arrays -> use level 2 for this package.
set -euo pipefail
. "$(dirname "$0")/_lib-flex2.sh"
flex2 PKGBUILD
