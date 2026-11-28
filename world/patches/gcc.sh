#!/bin/bash
# libgcc/unwind-dw2.c (_Unwind_RaiseException & co, built for libgcc.a, libgcc_eh.a, libgcc_s.so, 64- and 32-bit multilib) fails with
#   unwind.inc:141:1: sorry, unimplemented: Stack realignment not supported with '__builtin_eh_return'
# under -ftrivial-auto-var-init=zero (reproduced with gcc 16.2.1 -march=x86-64-v3 on the exact source commit: only that flag triggers it;
# -fzero-call-used-regs=used-gpr and -fstrict-flex-arrays=3 compile fine): zero-initialising the big aligned _Unwind_Context locals
# with AVX stores needs a realigned stack, which eh_return functions cannot have. Relax ONLY that flag, ONLY for unwind-dw2.c, via the
# per-source hook libgcc/Makefile.in already has (gcc_compile_bare = $(CC) $(INTERNAL_CFLAGS) $(CFLAGS-$(<F)); later option wins).
# Everything else (compiler, other libgcc objects, libstdc++, ...) keeps the full hardened flag set.
set -euo pipefail
f=PKGBUILD
grep -q 'CFLAGS-unwind-dw2.c' "$f" && exit 0
grep -q '^prepare() *{' "$f" || { echo "gcc.sh: no prepare()" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'

  # hardarch: -ftrivial-auto-var-init=zero breaks __builtin_eh_return functions (stack realignment); relax it for unwind-dw2.c only
  printf '\n# hardarch\nCFLAGS-unwind-dw2.c += -ftrivial-auto-var-init=uninitialized\n' >> libgcc/Makefile.in
  grep -q '^CFLAGS-unwind-dw2.c += ' libgcc/Makefile.in
EOT
sed -i '/^prepare() *{/,/^}/ { /^  cd gcc$/ r '"$ins"'
}' "$f"
rm -f "$ins"
grep -q 'CFLAGS-unwind-dw2.c' "$f" || { echo "gcc.sh: edit failed" >&2; exit 1; }
