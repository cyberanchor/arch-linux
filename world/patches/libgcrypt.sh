#!/bin/bash
# libgcrypt-1.12.4.tar.bz2.sig is made by Niibe Yutaka's GnuPG release key AC8E115BF73E2D8D47FA9908E98E9B2D19C6C8BD
# (an official GnuPG release signer). Arch ships that key in keys/pgp/ and lists it in the PKGBUILD, but commented out,
# so makepkg rejects the valid signature ("invalid public key"). Enable it next to Werner Koch's key.
set -euo pipefail
# since 1.12.5 Arch lists the Niibe key itself (and only that one): nothing to do
grep -q "^validpgpkeys=(.*AC8E115BF73E2D8D47FA9908E98E9B2D19C6C8BD" PKGBUILD && exit 0
[ -f keys/pgp/AC8E115BF73E2D8D47FA9908E98E9B2D19C6C8BD.asc ] || { echo "libgcrypt.sh: key file missing" >&2; exit 1; }
grep -q "^validpgpkeys=('6DAA6E64A76D2840571B4902528897B826403ADA')" PKGBUILD || { echo "libgcrypt.sh: validpgpkeys changed, review" >&2; exit 1; }
sed -i "s/^validpgpkeys=('6DAA6E64A76D2840571B4902528897B826403ADA')/validpgpkeys=('6DAA6E64A76D2840571B4902528897B826403ADA' 'AC8E115BF73E2D8D47FA9908E98E9B2D19C6C8BD')/" PKGBUILD
grep -q "AC8E115BF73E2D8D47FA9908E98E9B2D19C6C8BD')" PKGBUILD
