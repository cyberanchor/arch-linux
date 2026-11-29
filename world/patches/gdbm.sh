#!/bin/bash
# git.gnu.org.ua (upstream's own host) answers HTTP 500 -> clone the same signed tag from the Savannah mirror.
# The tag signature is still checked against validpgpkeys.
#
# gdbm 1.26 uses the old struct hack: tools/lex.l `struct file_name { ...; char str[1]; }` and `struct strseg { ...; char ptr[1]; }`
# (memcpy into them with the real length), tools/gdbmshell.c `int index[1]`, src/gdbmdefs.h av_table[1] / h_table[1] / ca_bucket[1].
# With -fstrict-flex-arrays=3 the trailing [1] is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts: `gdbmtool` dies at start
# ("*** buffer overflow detected ***" in __memcpy_chk). Building with -fstrict-flex-arrays=1 keeps trailing [1]/[0]/[] flexible
# as before (the allocations rely on the sizeof slack); FORTIFY=3 and all other hardening stay on. Same approach as gnupg.sh.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
sed -i 's#git+https://git.gnu.org.ua/gdbm.git#git+https://git.savannah.gnu.org/git/gdbm.git#' PKGBUILD
grep -q git.savannah.gnu.org PKGBUILD
flex1 PKGBUILD
