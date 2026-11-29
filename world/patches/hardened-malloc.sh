# hardened_malloc's Makefile appends -march=native after our CFLAGS, so the build host's CPU wins over x86-64-v3 (a library
# built on a newer machine would SIGILL on older CPUs). Drop it; everything else stays (its own hardening flags are kept).
# Also enable the project's own test suite (`make test`: test programs run against the built allocator) as check().
grep -q 'gcc16.patch' PKGBUILD || { echo "hardened-malloc.sh: anchor missing" >&2; exit 1; }
awk '{print} /patch -Np1 -i \.\.\/gcc16\.patch/ {print "  sed -i \"s/ -march=native//g\" Makefile"}' PKGBUILD > PKGBUILD.new && mv PKGBUILD.new PKGBUILD
grep -q 'sed -i "s/ -march=native//g" Makefile' PKGBUILD || { echo "hardened-malloc.sh: edit not applied" >&2; exit 1; }
cat >> PKGBUILD <<'C'

check() {
  cd "$_pkgname"
  make test
}
C
