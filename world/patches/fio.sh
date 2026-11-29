#!/bin/bash
# test tool (not part of the image): drop glusterfs (not in the hardarch repo; fio autodetects gfapi)
set -euo pipefail
sed -i 's/ glusterfs//' PKGBUILD
