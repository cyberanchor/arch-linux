#!/bin/bash
# python-protobuf: google/_upb/_message.cpython-314*.so is built by Bazel (`bazel build //python/dist:binary_wheel`), which
# uses its own autodetected C toolchain and ignores CFLAGS/LDFLAGS of makepkg: objects compiled without -fcf-protection, so the
# linked .so has no IBT/SHSTK note. (The cmake part, libprotobuf/protoc, uses $CFLAGS and was already marked.)
# Pass the compile flag to Bazel; Bazel links with ld.gold (binutils 2.47), which merges the notes of the inputs (checked), so no
# -z shstk is needed (gold does not know it, and ld.bfd segfaults on the Bazel link line).
set -euo pipefail
. "$(dirname "$0")/_lib-shstk.sh"
shstk_done && exit 0
shstk_after_match 'bazel_options+=(--cpu=linux-aarch_64)' \
  '  bazel_options+=(--copt=-fcf-protection=full)  # SHSTK(hardarch)'
shstk_done || { echo "protobuf.sh: edit failed" >&2; exit 1; }
