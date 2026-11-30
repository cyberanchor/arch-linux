#!/bin/bash
# test tool (not part of the image): no MySQL/PostgreSQL drivers, bundled LuaJIT -> no extra runtime dependencies
set -euo pipefail
sed -i "s/^depends=.*/depends=()/; /--with-pgsql/d; /--with-system-luajit/d; s/--with-mysql/--without-mysql --without-pgsql/" PKGBUILD
sed -i 's/autoreconf -vi/autoreconf -vif/' PKGBUILD
