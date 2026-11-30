#!/bin/bash
# slang 2.3.3 uses the old struct hack: slstring.c `SLstring_Type { ...; char bytes [1]; }` (+ _slang.h `char buf[1]`,
# slbstr.c union `bytes[1]`), allocated as malloc(len + sizeof *p) and filled with strncpy/memcpy. With -fstrict-flex-arrays=3
# the trailing [1] is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts in __strncpy_chk: libslang SLang_create_slstring()
# (reached from SLang_init_slang -> SLerr_new_exception) => "*** buffer overflow detected ***" at start of slsh and of every
# program that calls SLang_init_all (slsh, jed, slrn, ...). Turning the members into `[]` would change sizeof (the +1 for the
# terminating NUL comes from the padding of sizeof), so the package is built with -fstrict-flex-arrays=1 (trailing [1]/[0]/[]
# flexible, as before). FORTIFY=3 and all other hardening stay on. Same approach as gnupg.sh.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
flex1 PKGBUILD
