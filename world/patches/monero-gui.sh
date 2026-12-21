#!/bin/bash
# OOM risk like monero (world/patches/monero.sh): the PKGBUILD runs plain `make`, one job per CPU, and the bundled monero's
# wallet/rpc translation units take 1.5-2 GB each with -flto=auto. Cap the job count; flags unchanged.
set -euo pipefail
grep -q '^  make -j3$' PKGBUILD && exit 0
grep -q '^  make$' PKGBUILD || { echo "monero-gui.sh: anchor not found" >&2; exit 1; }
sed -i 's/^  make$/  make -j3/' PKGBUILD
grep -q '^  make -j3$' PKGBUILD
