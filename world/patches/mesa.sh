#!/bin/bash
# SHSTK: LLVM (libLLVM, libclang, spirv-llvm-translator, rust bindgen deps) and the Vulkan/Rusticl/virtio
# drivers are unmarked or drag in unmarked libs, and gallium dlopen()s nothing from them: build ONLY the
# `mesa` split package, radeonsi (ACO, no LLVM) + softpipe, VA-API/video codecs kept.
# Pure bash/sed/awk on purpose: this runs before makepkg -s installs makedepends.
set -euo pipefail
f=PKGBUILD
grep -q 'llvm=disabled' "$f" && exit 0
die() { echo "mesa.sh: $*" >&2; exit 1; }
cnt() { grep -c -- "$1" "$f" || true; }

# --- A. pkgname -> (mesa)
[ "$(cnt '^pkgname=($')" = 1 ] || die "pkgname=( block not found"
awk 'BEGIN{s=0} s==0 && $0=="pkgname=(" {print "pkgname=(mesa)"; s=1; next} s==1 { if ($0==")") s=2; next } {print}' "$f" > "$f.new" && mv "$f.new" "$f"
grep -qx 'pkgname=(mesa)' "$f" || die "pkgname rewrite failed"

# --- B. drop every split package function except package_mesa (expect 16)
n=$(grep -cE '^package_[A-Za-z0-9_-]+\(\) \{$' "$f" || true)
[ "$n" = 17 ] || die "expected 17 package_*() functions, found $n (Arch PKGBUILD changed?)"
awk '
  /^package_[A-Za-z0-9_-]+\(\) \{$/ { name=$0; sub(/\(\).*/,"",name); skip = (name != "package_mesa") }
  skip { if ($0=="}") { skip=0; getline; if ($0!="") print } ; next }
  {print}' "$f" > "$f.new" && mv "$f.new" "$f"
[ "$(grep -cE '^package_[A-Za-z0-9_-]+\(\) \{$' "$f")" = 1 ] || die "function removal failed"
grep -q '^package_mesa() {$' "$f" || die "package_mesa vanished"

# --- C. package_mesa: no splitting any more (expect 35 _pick lines + 'local libdir')
n=$(grep -c '^    _pick ' "$f" || true)
[ "$n" = 35 ] || die "expected 35 _pick lines in package_mesa, found $n"
sed -i -e '/^    _pick /d' -e '/^    local libdir=usr\/lib$/d' "$f"
sed -i 's|^    ln -sr \$libdir/libGLX_{mesa,indirect}.so.0$|    ln -sr usr/lib/libGLX_{mesa,indirect}.so.0|' "$f"
grep -q '^    ln -sr usr/lib/libGLX_{mesa,indirect}.so.0$' "$f" || die "libGLX symlink line not found"

# --- D. makedepends that only served LLVM/Vulkan/rusticl/virtio/docs
for d in clang-libs directx-headers llvm llvm-libs spirv-llvm-translator rust clang libclc rust-bindgen cbindgen venus-protocol graphviz python-sphinx python-sphinx-hawkmoth; do
  [ "$(grep -cx "  $d" "$f")" = 1 ] || die "makedepends entry '$d' not found exactly once"
  sed -i "/^  $d\$/d" "$f"
done

# --- E. meson options
[ "$(cnt '^  local meson_options=($')" = 1 ] || die "meson_options array not found"
awk '
 BEGIN{s=0}
 s==0 && $0=="  local meson_options=(" {
   print
   print "    --optimization 2"
   print "    -D amd-use-llvm=false"
   print "    -D android-libbacktrace=disabled"
   print "    -D b_ndebug=true"
   print "    -D gallium-drivers=radeonsi,softpipe"
   print "    -D gallium-extra-hud=true"
   print "    -D gallium-mediafoundation=disabled"
   print "    -D gallium-rusticl=false"
   print "    -D html-docs=disabled"
   print "    -D libunwind=disabled"
   print "    -D llvm=disabled"
   print "    -D microsoft-clc=disabled"
   print "    -D valgrind=enabled"
   print "    -D video-codecs=all"
   print "    -D vulkan-drivers="
   print "    -D vulkan-layers="
   s=1; next }
 s==1 { if ($0=="  )") { print; s=2 } ; next }
 {print}' "$f" > "$f.new" && mv "$f.new" "$f"
grep -q 'llvm=disabled' "$f" || die "meson options rewrite failed"

# --- F. package_mesa depends: no LLVM
[ "$(grep -cx '    llvm-libs' "$f")" = 1 ] || die "package_mesa llvm-libs dep not found exactly once"
sed -i '/^    llvm-libs$/d' "$f"

# tidy: squeeze the blank lines left by the removals
cat -s "$f" > "$f.new" && mv "$f.new" "$f"
