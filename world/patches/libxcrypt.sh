#!/bin/bash
# glibc 2.44 in C23 mode: strchr() on a const char * returns const char *, and crypt-{sm3,gost}-yescrypt.c store it in
# `char *hptr` -> -Werror=discarded-qualifiers (fails with the fallback flags too). hptr points into intbuf->outbuf, a
# writable buffer (encode64 writes through it), so the code is correct; making hptr const would only move the error to
# -Wcast-qual. Keep upstream code and only demote this one warning from error for this package.
set -euo pipefail
. "$(dirname "$0")/_lib-flex2.sh"
grep -q 'Wno-error=discarded-qualifiers' PKGBUILD && exit 0
addcflags '-Wno-error=discarded-qualifiers'
