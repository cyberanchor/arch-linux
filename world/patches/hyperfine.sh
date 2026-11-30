#!/bin/bash
# test tool: hyperfine 2.0.0 no longer generates shell completions in target/release/build/*/out -> drop those install lines
set -euo pipefail
sed -i '/target\/release\/build\/hyperfine-\*\/out/d' PKGBUILD
