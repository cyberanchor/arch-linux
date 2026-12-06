# nodocs: build without the API documentation and without the -docs split package.
# sphinxygen (the lv2 projects' doxygen->sphinx glue) asserts in read_typedef() with the Python 3.14 / doxygen of the snapshot
# ("assert target_text[-2:] == '(*'"), which fails serd, zix and lilv at doc/api/*.rst. The docs are developer documentation
# (optdepends of the runtime packages); nothing in the image uses them.
nodocs() {
  local f=PKGBUILD
  grep -q 'docs=disabled' "$f" && return 0
  sed -i 's/^\(\s*\)arch-meson \$pkgname-\$pkgver build/& -D docs=disabled/' "$f"
  sed -i -E 's/\{,-\{docs,tools\}\}/{,-tools}/; s/\{,-docs\}//; s/ [a-z]+-docs\)/)/' "$f"
  sed -i '/_pick \$pkgname-docs usr\/share\/doc/d' "$f"
  grep -q 'docs=disabled' "$f" || { echo "nodocs: no arch-meson line" >&2; return 1; }
}
