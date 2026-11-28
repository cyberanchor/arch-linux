#!/bin/bash
# swig >= 4.3/4.4 no longer defines the Python 2 compat macros PyInt_AsLong / PyString_FromString for Python 3 builds,
# but pylibfdt/libfdt.i (dtc 1.8.1) still uses them inside its typemaps -> implicit declaration (+ -Werror). Use the
# Python 3 API directly (identical semantics for Python 3: PyInt_* == PyLong_*, PyString_FromString == PyUnicode_FromString).
set -euo pipefail
f=PKGBUILD
grep -q 'PyLong_AsLong' "$f" && exit 0
grep -q '^build() *{' "$f" || { echo "dtc.sh: no build() in PKGBUILD" >&2; exit 1; }
grep -q '^prepare() *{' "$f" && { echo "dtc.sh: PKGBUILD already has prepare(), adjust the patch" >&2; exit 1; }
sed -i '0,/^build() *{/ s//prepare() {\n  # PyLong_AsLong: swig no longer maps the Python 2 names\n  sed -i -e "s\/\\bPyInt_AsLong\\b\/PyLong_AsLong\/g" -e "s\/\\bPyString_FromString\\b\/PyUnicode_FromString\/g" "$pkgname\/pylibfdt\/libfdt.i"\n  grep -q PyLong_AsLong "$pkgname\/pylibfdt\/libfdt.i"\n}\n\nbuild() {/' "$f"
grep -q 'PyLong_AsLong' "$f" || { echo "dtc.sh: edit failed" >&2; exit 1; }
