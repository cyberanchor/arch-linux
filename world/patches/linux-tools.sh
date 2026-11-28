#!/bin/bash
# The world only needs `bpf` (bpftool) from the linux-tools pkgbase. Building perf/cpupower/usbip/hyperv/... would pull
# in libunwind (unmarked, no shadow-stack support), llvm-libs and a lot of time for nothing the images ship.
# Reduce the PKGBUILD to the bpf package: pkgname=(bpf), build() = bpftool only, other package_*() removed.
# SHSTK: bpftool is built by the kernel tools build system, which ignores CFLAGS/LDFLAGS (no -fcf-protection) and links
# libLLVM (unmarked) for JIT disassembly. EXTRA_CFLAGS=-fcf-protection=full marks bpftool and its static libbpf, and
# SKIP_LLVM=1 makes it use libbfd (binutils) instead of libLLVM; llvm-libs is dropped from the dependencies.
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
f=PKGBUILD
grep -q "^pkgname=('bpf')" "$f" && exit 0
command -v perl >/dev/null || { echo "linux-tools.sh: perl missing" >&2; exit 1; }
perl -0pi -e '
  s/^pkgname=\(.*?^\)\n/pkgname=(\x27bpf\x27)\n/ms or die "pkgname array not found\n";
  s/^build\(\) \{.*?^\}\n/build() {\n  export CFLAGS="\${CFLAGS} -Wno-error=discarded-qualifiers"\n  echo \x27:: bpf\x27\n  pushd "\$_srcname"\/tools\/bpf\n  make -j1 -C bpftool all doc\n  make -W runqslower\n  popd\n}\n/ms or die "build() not found\n";
  s/^package_(?!bpf\()[\w-]+\(\) \{.*?^\}\n\n?//msg;
' "$f"
grep -q "^pkgname=('bpf')" "$f" || { echo "linux-tools.sh: pkgname edit failed" >&2; exit 1; }
[ "$(grep -c '^package_' "$f")" = 1 ] || { echo "linux-tools.sh: expected exactly one package_*() left" >&2; exit 1; }
grep -q '^package_bpf() {' "$f" || { echo "linux-tools.sh: package_bpf lost" >&2; exit 1; }
grep -q 'make -j1 -C bpftool all doc' "$f" || { echo "linux-tools.sh: build edit failed" >&2; exit 1; }
shstk_replace_once 'make -j1 -C bpftool all doc' 'make -j1 -C bpftool SKIP_LLVM=1 EXTRA_CFLAGS=-fcf-protection=full all doc'
shstk_replace_once 'make -W runqslower_install install prefix=/usr' 'make -W runqslower_install install SKIP_LLVM=1 EXTRA_CFLAGS=-fcf-protection=full prefix=/usr'
shstk_replace_once "'zstd' 'llvm-libs' 'binutils'" "'zstd' 'binutils'"
grep -q 'SKIP_LLVM=1 EXTRA_CFLAGS' "$f" || { echo "linux-tools.sh: bpftool flags edit failed" >&2; exit 1; }
