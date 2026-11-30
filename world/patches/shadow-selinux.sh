# no check() in the selinux tree's PKGBUILD; upstream has unit tests (`make check`, cmocka) for the libshadow helpers
grep -q '^check()' PKGBUILD && exit 0
cat >> PKGBUILD <<'C'

makedepends+=(cmocka)
check() {
  cd "${pkgname/-selinux}"
  make check
}
C
