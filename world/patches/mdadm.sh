#!/bin/bash
# super-ddf.c: trailing `[0]` flexible arrays (struct virtual_entry[0], phys_disk_entry[0], be32[0]) + hardcoded -Werror -Warray-bounds
# fail under -fstrict-flex-arrays=3. Level 2 for this package, all other hardening stays on.
set -euo pipefail
. "$(dirname "$0")/_lib-flex2.sh"
flex2 PKGBUILD
