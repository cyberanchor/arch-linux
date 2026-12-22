#!/bin/bash
# 1. SHSTK: Rust std/crates are not built with cf-protection, so the output is unmarked -> force the mark at link time.
#    Cargo.lock of glycin 2.2.6 has no stack-switching crates (stacker/psm/corosensei/context/generator/may):
#    plain call/ret shadow stacks are correct for libglycin-2.so and the loaders.
#    The exports live inside build(): assignments at PKGBUILD top level are not reliably seen by meson/cargo.
# 2. hardened_malloc from /etc/ld.so.preload (archvm PLAN A13). glycin sets RLIMIT_AS on the bwrap child before exec
#    (sandbox.rs, pre_exec -> set_memory_limit, at most 80 % of 20 GB). hardened_malloc reserves about 12 TiB of address
#    space at init, so a preloaded bwrap aborts (SIGABRT) and every sandboxed image load fails; glycin's own bwrap self-check
#    only treats SIGSYS as "blocked", so it does not fall back, the load just fails (test/archvm-glycin-preload.sh).
#    - RLIMIT_AS -> RLIMIT_DATA: still caps what a loader can allocate (brk + private writable mappings), but
#      PROT_NONE reservations do not count.
#    - bind /etc/ld.so.preload into the sandbox (--ro-bind-try: no-op without the file), so the image decoders themselves
#      run on hardened_malloc (/usr, where the library lives, is already bound).
#    On a system without /etc/ld.so.preload (hardarch) only the limit kind changes.
set -euo pipefail
f=PKGBUILD
if ! grep -q 'RLIMIT_DATA' "$f"; then
  [ "$(grep -c '^  cd glycin$' "$f")" = 1 ] || { echo "glycin.sh: prepare anchor 'cd glycin' not found exactly once" >&2; exit 1; }
  cat > /tmp/glycin-malloc.ins <<'EOT'
  # archvm: hardened_malloc preload in and around the bwrap sandbox (world/patches/glycin.sh)
  [ "$(grep -c 'resource::Resource::RLIMIT_AS' glycin-core/src/sandbox.rs)" = 1 ] || { echo "glycin: RLIMIT_AS anchor" >&2; return 1; }
  [ "$(grep -c '// Add /nix/store on systems with Nix' glycin-core/src/sandbox.rs)" = 1 ] || { echo "glycin: bind anchor" >&2; return 1; }
  sed -i -e 's/resource::Resource::RLIMIT_AS/resource::Resource::RLIMIT_DATA/' -e 's/setrlimit(RLIMIT_AS)/setrlimit(RLIMIT_DATA)/' \
    -e 's|^\( *\)// Add /nix/store on systems with Nix|\1// hardened_malloc preload (archvm)\n\1"--ro-bind-try",\n\1"/etc/ld.so.preload",\n\1"/etc/ld.so.preload",\n&|' \
    glycin-core/src/sandbox.rs
  grep -q 'resource::Resource::RLIMIT_DATA' glycin-core/src/sandbox.rs && grep -q '"/etc/ld.so.preload",' glycin-core/src/sandbox.rs
EOT
  sed -i '/^  cd glycin$/r /tmp/glycin-malloc.ins' "$f"
  grep -q 'RLIMIT_DATA' "$f" || { echo "glycin.sh: malloc edit failed" >&2; exit 1; }
fi
grep -q 'z,shstk' "$f" && exit 0
[ "$(grep -cx 'build() {' "$f")" = 1 ] || { echo "glycin.sh: build() { not found exactly once" >&2; exit 1; }
sed -i "/^build() {$/a\\
  # SHSTK: force the mark on Rust output and on the meson-linked objects\\
  export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'\\
  export LDFLAGS+=' -Wl,-z,shstk'" "$f"
grep -q 'z,shstk' "$f" || { echo "glycin.sh: edit failed" >&2; exit 1; }
