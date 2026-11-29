#!/bin/bash
# gnupg 2.4.9 uses the old struct hack all over (common/iobuf.c `char fname[1]`, g10/packet.h `byte data[1]`,
# dirmngr/http.h `char buffer[1]`, tools/gpgtar.h `char name[1]`, g13/g13-syshelp.h `blockdev[1]`, agent/*.c, ... ~35 members),
# allocated as malloc(sizeof *p + strlen(s)) and filled with strcpy/memcpy. With -fstrict-flex-arrays=3 (and =2) a trailing [1]
# is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts: "*** buffer overflow detected ***" in __strcpy_chk
# (gpg --check-trustdb, --list-keys, pacman-key --init). Making each one `[]` would need +1 in every allocation (audit of
# every site, errors = heap overflow), so the package is built with -fstrict-flex-arrays=1 (trailing [1]/[0]/[] flexible,
# as before). FORTIFY=3 and all other hardening stay on.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
flex1 PKGBUILD
