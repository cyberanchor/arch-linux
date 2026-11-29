#!/bin/bash
# libarchive/archive_read_open_filename.c: struct read_file_data ends in `union { char m[1]; wchar_t w[1]; } filename;` (struct hack,
# allocated as sizeof(*mine) + len) and archive_read_open_filenames_w() strcpy()s the converted name into filename.m. With
# -fstrict-flex-arrays=3 the trailing [1] arrays are real, so _FORTIFY_SOURCE=3 aborts in __strcpy_chk (libarchive_test
# test_archive_match_path; any archive_read_open_filename_w()/_filenames_w() caller on Linux). A flexible array member is not
# allowed inside a union, so the union becomes one trailing `wchar_t filename[]` (MBS access through a (char *) cast, WCS directly)
# and both allocations get the terminating NUL explicitly (the old sizeof included 4 bytes of slack). All hardening stays on.
set -euo pipefail
f=PKGBUILD
grep -q 'trips FORTIFY' "$f" && exit 0
grep -q '^  autoreconf -fiv$' "$f" || { echo "libarchive.sh: no 'autoreconf -fiv' line in PKGBUILD" >&2; exit 1; }
ins=$(mktemp)
cat > "$ins" <<'EOT'
  # read_file_data.filename: union of [1] arrays + strcpy trips FORTIFY with -fstrict-flex-arrays=3 -> one flexible array
  _f=libarchive/archive_read_open_filename.c
  test "$(grep -c '^	union {$' $_f)" = 1
  sed -i -e '/^	union {$/,/^	} filename; \/\* Must be last! \*\/$/c\	wchar_t	 filename[];	/* MBS (as char) or WCS name: must be last! */' \
         -e 's/mine->filename\.m/((char *)mine->filename)/g' \
         -e 's/mine->filename\.w/mine->filename/g' \
         -e 's/calloc(1, sizeof(\*mine) + len);/calloc(1, sizeof(*mine) + len + 1);/' \
         -e 's/sizeof(\*mine) + wcslen(wfilename) \* MB_LEN_MAX);/sizeof(*mine) + (wcslen(wfilename) + 1) * MB_LEN_MAX);/' $_f
  test "$(grep -c 'wchar_t	 filename\[\];' $_f)" = 1
  test "$(grep -c 'filename\.[mw]' $_f)" = 0
  test "$(grep -c 'len + 1);' $_f)" -ge 2
  test "$(grep -c '(wcslen(wfilename) + 1) \* MB_LEN_MAX' $_f)" = 1

EOT
awk -v ins="$ins" '!done && $0 == "  autoreconf -fiv" { while ((getline l < ins) > 0) print l; done=1 } { print }' "$f" > "$f.new" && mv "$f.new" "$f"
rm -f "$ins"
grep -q 'trips FORTIFY' "$f" || { echo "libarchive.sh: edit failed" >&2; exit 1; }
