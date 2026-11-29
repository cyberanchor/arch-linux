#!/bin/bash
# OOM (memcg 11g) at ~40% of the build: the PKGBUILD calls plain `ninja -C build`, i.e. nproc+2 = 14 jobs, and ignores
# NINJAFLAGS (-j12). Cap the compile jobs in build() and limit parallel links (clangSema/libLLVM/lldb links are the big
# memory users). Hardening flags and the package layout are untouched. LLVM_ENABLE_SPHINX stays ON: the split package()
# functions install the docs-*-man distribution components, dropping sphinx would break them.
set -euo pipefail
JOBS=8
f=PKGBUILD
grep -q 'LLVM_DISABLE_ASSEMBLY_FILES' "$f" && exit 0
# 1) every ninja call inside build() (up to check())
sed -i "/^build() *{/,/^check() *{/ s/\bninja -C /ninja -j$JOBS -C /" "$f"
# 2) limit the link jobs of the main llvm/clang/lldb build
sed -i '/^  local cmake_args=(/a\    -DLLVM_PARALLEL_LINK_JOBS=2' "$f"
# 3) SHSTK: lib/Support/BLAKE3/*.S (hand-written SIMD asm) carries no GNU property note, so libLLVM.so came out unmarked
#    and every process linking it (bpftrace, bcc, clang) would run without shadow stack. Build BLAKE3 from C instead.
sed -i '/^  local cmake_args=(/a\    -DLLVM_DISABLE_ASSEMBLY_FILES=ON' "$f"
grep -q 'LLVM_DISABLE_ASSEMBLY_FILES=ON' "$f" || { echo "llvm.sh: asm edit failed" >&2; exit 1; }
# checks
grep -q 'LLVM_PARALLEL_LINK_JOBS=2' "$f" || { echo "llvm.sh: cmake edit failed" >&2; exit 1; }
n=$(sed -n '/^build() *{/,/^check() *{/p' "$f" | grep -c "ninja -j$JOBS -C ")
[ "$n" -ge 5 ] || { echo "llvm.sh: expected >=5 ninja calls in build(), got $n" >&2; exit 1; }
if sed -n '/^build() *{/,/^check() *{/p' "$f" | grep -E '\bninja -C ' >/dev/null; then echo "llvm.sh: unpatched ninja call left in build()" >&2; exit 1; fi
# package() functions only install: untouched
