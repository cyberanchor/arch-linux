#!/bin/bash
# CMake 4 dropped compatibility with cmake_minimum_required < 3.5 and libebur128 1.2.6's top-level CMakeLists.txt still asks for 2.8:
# "Compatibility with CMake < 3.5 has been removed". Arch's own PKGBUILD only builds with the CMake of its time. The documented escape
# hatch is -DCMAKE_POLICY_VERSION_MINIMUM=3.5; no source change, all hardening flags stay on.
set -euo pipefail
grep -q 'CMAKE_POLICY_VERSION_MINIMUM' PKGBUILD && exit 0
sed -i 's/-DBUILD_STATIC_LIBS=OFF/-DBUILD_STATIC_LIBS=OFF \\\n    -DCMAKE_POLICY_VERSION_MINIMUM=3.5/' PKGBUILD
grep -q 'CMAKE_POLICY_VERSION_MINIMUM' PKGBUILD
