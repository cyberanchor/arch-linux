#!/bin/bash
# libksba 1.8.1 uses the old struct hack `T x[1]` (cert.h `key[1]`, certreq.h `der[1]`/`data[1]`, crl.h `der[1]`, cms.h `parm[1]`,
# ocsp.h `data[1]`, asn1-func.h `filename[1]`) with allocations of the forms sizeof *p + strlen(s), + n - 1, + n; filled by strcpy/memcpy.
# With -fstrict-flex-arrays=3 (and =2) a trailing [1] is a real 1-byte array, so _FORTIFY_SOURCE=3 aborts
# ("*** buffer overflow detected ***": make check t-reader, t-crl-parser, t-cms-parser, cert-basic; gpgsm/dirmngr use it).
# Converting every member to `[]` would need every allocation re-derived (+1/-1 mix), so: -fstrict-flex-arrays=1 for this package
# (trailing [1]/[0]/[] flexible, as before level 3). FORTIFY=3 and all other hardening stay on.
set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/_lib-flex2.sh"
flex1 PKGBUILD
