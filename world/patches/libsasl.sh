#!/bin/bash
# cyrus-sasl: the public header include/sasl.h declares `sasl_secret_t { unsigned long len; unsigned char data[1]; }` (struct hack);
# ~17 sites (plugins/cram.c, digestmd5.c, scram.c, otp.c, srp.c, lib/checkpw.c, ...) allocate malloc(sizeof(sasl_secret_t) + len)
# and strncpy()/memcpy() len+1 bytes into data. With -fstrict-flex-arrays=3 (and =2) the trailing [1] is a real 1-byte array,
# so _FORTIFY_SOURCE=3 aborts in __strncpy_chk when a server-side mechanism (CRAM-MD5, DIGEST-MD5, SCRAM) builds the secret.
# `data[]` would shrink sizeof by 8 and break every allocation here AND in every external consumer of the public header
# (postfix, dovecot, openldap, ...), so: -fstrict-flex-arrays=1 for this package (trailing [1] stays flexible).
# FORTIFY=3 and all other hardening stay on.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
flex1 PKGBUILD
