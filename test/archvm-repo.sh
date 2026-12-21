#!/bin/bash
# Exercise the real repo wrapper and assembler against a disposable package tree.
# No signing, downloads or running containers. Only the pacman side is simulated.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "${tmp:?}"' EXIT
export HARDARCH_WORK=$tmp HARDARCH_KEYDIR=$tmp/unused
mkdir -p "$tmp/bin" "$tmp/world" "$tmp/pkgs"/{gcc,hybrid,archvm}
touch "$tmp/world/bases.txt" "$tmp/world/SNAPSHOT"
for repo in core extra; do
  d=$tmp/world/snap/$repo/os/x86_64
  mkdir -p "$d"
  tar -cf "$d/$repo.db" --files-from /dev/null
done
for variant in gcc hybrid archvm; do
  for pkg in linux-hardened-custom lkrg-linux-hardened-custom; do
    touch "$tmp/pkgs/$variant/$pkg-1-1-x86_64.pkg.tar.zst"
  done
done
cat > "$tmp/bin/podman" <<'STUB'
#!/bin/bash
case "$*" in
  *" -Sp "*) printf 'hardarch linux-hardened-custom 1-1\nhardarch lkrg-linux-hardened-custom 1-1\n' ;;
esac
STUB
chmod +x "$tmp/bin/podman"
export PATH="$tmp/bin:$PATH"
inventory() { bash tools/repo-build.sh --inventory-only --no-sign "$@" > "$tmp/log"; }
check_pair() {
  local file=$tmp/repo/INVENTORY$1.txt variant=$2
  for pkg in linux-hardened-custom lkrg-linux-hardened-custom; do
    grep -Eq "^$pkg +.*pkgs/$variant$" "$file"
  done
  echo "PASS INVENTORY$1.txt uses pkgs/$variant"
}
inventory --target archvm --kernel archvm
check_pair -archvm archvm
inventory --target archvm
check_pair -archvm archvm
inventory --target archvm --kernel hybrid
check_pair -archvm hybrid
inventory
check_pair '' gcc
if inventory --target hardarch --kernel archvm 2>"$tmp/err"; then
  echo "Guest kernel selected for the hardarch repository" >&2
  exit 1
fi
grep -q -- '--target archvm' "$tmp/err"
# An LKRG package from another variant must never complete an incomplete pair.
rm "$tmp/pkgs/archvm"/lkrg-*.pkg.tar.zst
if inventory --target archvm --kernel archvm 2>"$tmp/err"; then
  echo "Accepted guest kernel without matching LKRG" >&2
  exit 1
fi
grep -q 'lkrg-linux-hardened-custom missing' "$tmp/err"
echo "PASS rejected the wrong target and an incomplete guest pair"
