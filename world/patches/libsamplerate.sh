#!/bin/bash
# libsamplerate 0.2.2's top-level CMakeLists.txt asks for cmake_minimum_required < 3.5, which CMake 4 (in the snapshot) rejects:
# "Compatibility with CMake < 3.5 has been removed". The documented escape hatch is -DCMAKE_POLICY_VERSION_MINIMUM=3.5;
# no source change, all hardening flags stay on. (Same class as libebur128.)
set -euo pipefail
grep -q 'CMAKE_POLICY_VERSION_MINIMUM' PKGBUILD && exit 0
grep -q '^    -Wno-dev$' PKGBUILD || { echo "libsamplerate.sh: anchor not found" >&2; exit 1; }
sed -i 's/^    -Wno-dev$/    -D CMAKE_POLICY_VERSION_MINIMUM=3.5\n    -Wno-dev/' PKGBUILD
grep -q 'CMAKE_POLICY_VERSION_MINIMUM' PKGBUILD
