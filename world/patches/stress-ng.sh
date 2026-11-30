#!/bin/bash
# test tool (not part of the image): drop the apparmor dependency (not in the hardarch repo)
set -euo pipefail
sed -i "s/'apparmor' //" PKGBUILD
