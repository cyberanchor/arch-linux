# sourced by patch scripts (world/patches/<pkgbase>.sh); edits ./PKGBUILD, fails loudly when an anchor is missing.
# Marker SHSTK(hardarch) on every inserted line makes the patches idempotent.
#
# shstk_insert FUNC 'shell line'   insert the line as the first line of FUNC() { ... } (the function must exist once)
# shstk_rust FUNC...               RUSTFLAGS += -C link-arg=-Wl,-z,shstk   (Rust output is never marked by rustc/std)
# shstk_ld FUNC...                 LDFLAGS += -Wl,-z,shstk                 (asm objects without .note.gnu.property)
# Exports are needed in every function that (re)builds: makepkg runs build() and package() in separate subshells,
# and `cargo install` / `make install` in package() rebuild with whatever RUSTFLAGS/LDFLAGS they see.
shstk_insert() {
  local fn=$1 line=$2 f=PKGBUILD n
  n=$(grep -c "^${fn}() *{" "$f" || true)
  [ "$n" = 1 ] || { echo "shstk: ${fn}() not found exactly once in $f (found $n)" >&2; return 1; }
  sed -i "/^${fn}() *{/a\\
  ${line}  # SHSTK(hardarch)" "$f"
  grep -qF "${line}  # SHSTK(hardarch)" "$f" || { echo "shstk: insert into ${fn}() failed" >&2; return 1; }
}
shstk_rust() { local fn; for fn in "$@"; do shstk_insert "$fn" "export RUSTFLAGS+=' -C link-arg=-Wl,-z,shstk'"; done; }
shstk_ld()   { local fn; for fn in "$@"; do shstk_insert "$fn" "export LDFLAGS+=' -Wl,-z,shstk'"; done; }
shstk_done() { grep -q 'SHSTK(hardarch)' PKGBUILD; }

# shstk_before_match 'fixed text' 'new text'  /  shstk_after_match ...   insert (possibly multi-line) text before/after the
# one PKGBUILD line that contains the fixed text (exactly one line must match).
_shstk_ins() {
  local mode=$1 key=$2 text=$3 f=PKGBUILD n
  n=$(grep -cF -- "$key" "$f" || true)
  [ "$n" = 1 ] || { echo "shstk: anchor '$key' matches $n lines in $f (need exactly 1)" >&2; return 1; }
  K="$key" T="$text" M="$mode" awk '
    index($0, ENVIRON["K"]) { if (ENVIRON["M"]=="before") print ENVIRON["T"]; print; if (ENVIRON["M"]=="after") print ENVIRON["T"]; next }
    { print }' "$f" > "$f.new" && mv "$f.new" "$f" && chmod 644 "$f"
}
shstk_before_match() { _shstk_ins before "$1" "$2"; }
shstk_after_match()  { _shstk_ins after  "$1" "$2"; }
# shstk_replace_once 'fixed old' 'fixed new'  (exactly one line contains old; only that substring is replaced)
shstk_replace_once() {
  local old=$1 new=$2 f=PKGBUILD n
  n=$(grep -cF -- "$old" "$f" || true)
  [ "$n" = 1 ] || { echo "shstk: '$old' matches $n lines in $f (need exactly 1)" >&2; return 1; }
  O="$old" N="$new" awk '{ i=index($0, ENVIRON["O"]); if (i) $0 = substr($0,1,i-1) ENVIRON["N"] substr($0,i+length(ENVIRON["O"])); print }' "$f" > "$f.new" \
    && mv "$f.new" "$f" && chmod 644 "$f"
}
# shstk_delete_line 'exact line'  (exactly one line equals it)
shstk_delete_line() {
  local line=$1 f=PKGBUILD n
  n=$(grep -cxF -- "$line" "$f" || true)
  [ "$n" = 1 ] || { echo "shstk: line '$line' found $n times in $f (need exactly 1)" >&2; return 1; }
  L="$line" awk '$0 != ENVIRON["L"] { print }' "$f" > "$f.new" && mv "$f.new" "$f" && chmod 644 "$f"
}
