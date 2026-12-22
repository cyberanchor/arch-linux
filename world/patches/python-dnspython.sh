#!/bin/bash
# snapshot skew (2026-12-22): dnspython 2.9.2 pins `uv_build<0.14.0,>=0.9.21`, the snapshot has python-uv-build 0.14.0 (Arch
# has not rebuilt/relaxed it yet), so `python -m build --no-isolation` stops at "Unmet dependencies". The wheel is a pure
# Python one built by that backend; skip the version check (the backend itself is the Arch binary of the snapshot).
set -euo pipefail
f=PKGBUILD
grep -q 'skip-dependency-check' "$f" && exit 0
[ "$(grep -c '^  python -m build --wheel --no-isolation$' "$f")" = 1 ] || { echo "python-dnspython.sh: build line not found exactly once" >&2; exit 1; }
sed -i 's/^  python -m build --wheel --no-isolation$/  python -m build --wheel --no-isolation --skip-dependency-check  # hardarch: uv_build 0.14.0 vs <0.14.0 pin/' "$f"
grep -q 'skip-dependency-check' "$f"
