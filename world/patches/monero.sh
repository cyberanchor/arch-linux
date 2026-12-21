#!/bin/bash
# Two problems with the snapshot (abseil/protobuf 7.x need C++17, the build server has 12 CPUs):
# 1. monero's CMake sets C++14 (and the Trezor protobuf check C++11) while the snapshot's protobuf headers include abseil, which
#    refuses anything below C++17 ("C++ versions less than C++17 are not supported", log of the failed 2026-12-21 build).
#    monero-gui's PKGBUILD already carries the two seds below for its bundled monero; this package lacks them.
# 2. OOM in a 6g light lane: plain `make -C build` runs one job per CPU (-j12) and the template-heavy src/rpc and src/wallet
#    translation units take 1.5-2 GB each with -flto=auto ("Killed signal terminated program cc1plus"). Cap the job count.
# All hardening flags stay on.
set -euo pipefail
if ! grep -q 'CMAKE_CXX_STANDARD 14|CMAKE_CXX_STANDARD 17' PKGBUILD; then
  grep -q "contrib/depends/protobuf.mk$" PKGBUILD || { echo "monero.sh: prepare anchor not found" >&2; exit 1; }
  cat > /tmp/monero-cxx17.ins <<'EOT'
  find -name CMakeLists.txt | xargs sed -e 's|CMAKE_CXX_STANDARD 14|CMAKE_CXX_STANDARD 17|g' -e 's|CMAKE_CXX_STANDARD 11|CMAKE_CXX_STANDARD 17|g' -i
  sed -e 's|CMAKE_CXX_STANDARD=11|CMAKE_CXX_STANDARD=17|' -i cmake/CheckTrezor.cmake
EOT
  sed -i '/contrib\/depends\/protobuf.mk$/r /tmp/monero-cxx17.ins' PKGBUILD
fi
if ! grep -q '^  make -C build -j3$' PKGBUILD; then
  grep -q '^  make -C build$' PKGBUILD || { echo "monero.sh: build anchor not found" >&2; exit 1; }
  sed -i 's/^  make -C build$/  make -C build -j3/' PKGBUILD
fi
grep -q 'CMAKE_CXX_STANDARD 14|CMAKE_CXX_STANDARD 17' PKGBUILD && grep -q '^  make -C build -j3$' PKGBUILD
