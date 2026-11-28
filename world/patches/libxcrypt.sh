#!/bin/bash
# glibc 2.44 in C23 mode: strchr() on a const char * returns const char * (const-preserving generic), and
# crypt-{sm3,gost}-yescrypt.c store it in `char *hptr` -> -Werror=discarded-qualifiers (fails with the fallback flags too).
# hptr is only read, so declare it const (source fix, no warning suppression). Applied at the top of build().
set -euo pipefail
f=PKGBUILD
grep -q 'const char \*hptr' "$f" && exit 0
grep -q '^build() *{' "$f" || { echo "libxcrypt.sh: no build()" >&2; exit 1; }
sed -i '0,/^build() *{/ s//build() {\n  sed -i "s\/^  char \\*hptr = strchr (\/  const char *hptr = strchr (\/" "$srcdir\/$pkgbase-$pkgver\/lib\/crypt-sm3-yescrypt.c" "$srcdir\/$pkgbase-$pkgver\/lib\/crypt-gost-yescrypt.c"\n  [ "$(grep -c "const char \\*hptr = strchr (" "$srcdir\/$pkgbase-$pkgver\/lib\/crypt-sm3-yescrypt.c" "$srcdir\/$pkgbase-$pkgver\/lib\/crypt-gost-yescrypt.c" | grep -c ":1$")" = 2 ]\n/' "$f"
grep -q 'const char \*hptr' "$f" || { echo "libxcrypt.sh: edit failed" >&2; exit 1; }
