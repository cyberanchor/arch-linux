#!/bin/bash
# Build QEMU for x86 only (owner decision 2026-12-06: "we only need x86_64"). Arch builds every softmmu and linux-user
# target twice (dynamic + static user mode), 84 split packages, ~2 h on the build host; the image uses 10 of them.
# Kept as in Arch: i386 + x86_64 (Arch packs both binaries into qemu-system-x86, so that package stays as it is),
# the static user-mode build (x86 targets only), every module, TCG and every other configure option.
# Removed: the non-x86 qemu-system-* and qemu-system-*-firmware split packages and qemu-hw-s390x-virtio-gpu-ccw;
# package_qemu-common deletes their files instead of picking them (firmware blobs are installed for all targets).
# Pure bash/sed/awk on purpose: this runs before makepkg -s installs makedepends.
set -euo pipefail
MARK='# hardarch: world/patches/qemu.sh applied (x86 targets only)'
TL_SYS='--target-list=i386-softmmu,x86_64-softmmu,i386-linux-user,x86_64-linux-user'
TL_STATIC='--target-list=i386-linux-user,x86_64-linux-user'
grep -qxF -- "$MARK" PKGBUILD && exit 0
# every edit goes to a work copy; PKGBUILD is replaced only when all checks passed
f=PKGBUILD.qemu-sh.work
cp PKGBUILD "$f"
trap 'rm -f "$f" "$f.new"' EXIT
die() { echo "qemu.sh: $*" >&2; exit 1; }
once() { [ "$(grep -cxF -- "$1" "$f" || true)" = 1 ] || die "line not found exactly once: $1"; }

SYS="aarch64 alpha arm avr hexagon hppa loongarch64 m68k microblaze mips or1k ppc riscv rx s390x sh4 sparc tricore xtensa"
FW="alpha arm hppa microblaze ppc riscv s390x sparc"
REMOVED="qemu-hw-s390x-virtio-gpu-ccw"
for a in $SYS; do REMOVED+=" qemu-system-$a"; done
for a in $FW; do REMOVED+=" qemu-system-$a-firmware"; done

# --- A. pkgname: only the x86 system emulator and its firmware
P1='  qemu-system-{aarch64,alpha,arm,avr,hexagon,hppa,loongarch64,m68k,microblaze,mips,or1k,ppc,riscv,rx,s390x,sh4,sparc,tricore,x86,xtensa}'
P2='  qemu-system-{alpha,arm,hppa,microblaze,ppc,riscv,s390x,sparc,x86}-firmware'
P3='  qemu-hw-s390x-virtio-gpu-ccw'
for l in "$P1" "$P2" "$P3"; do once "$l"; done
awk -v p1="$P1" -v p2="$P2" -v p3="$P3" '
  $0==p1 { print "  qemu-system-x86"; next }
  $0==p2 { print "  qemu-system-x86-firmware"; next }
  $0==p3 { next }
  { print }' "$f" > "$f.new" && mv "$f.new" "$f"

# --- B. configure: x86 targets only (dynamic build: system + user mode; static build: user mode)
once '    --enable-modules'
once '    --enable-linux-user'
awk -v s="    $TL_SYS" -v t="    $TL_STATIC" '
  { print }
  $0=="    --enable-modules"    { print s }
  $0=="    --enable-linux-user" { print t }' "$f" > "$f.new" && mv "$f.new" "$f"
[ "$(grep -c -- "$TL_SYS" "$f")" = 1 ] && [ "$(grep -c -- "$TL_STATIC" "$f")" = 1 ] || die "target-list insertion failed"

# --- C. package_qemu-common: delete the files of the removed packages instead of picking them (expect 55 lines, 57 before qemu 11.2.0)
n=$(awk -v r=" $REMOVED " '$1=="_pick" && index(r, " " $2 " ") { c++ } END { print c+0 }' "$f")
# 57 up to 11.1.x; Arch dropped the 2 qemu-system-arm-firmware edk2-arm picks in 11.2.0 (edk2 removed 32-bit ARM)
case "$n" in 55|57) ;; *) die "expected 55 or 57 _pick lines of removed packages, found $n (Arch PKGBUILD changed?)";; esac
awk -v r=" $REMOVED " '
  $1=="_pick" && index(r, " " $2 " ") { line=$0; sub(/_pick [^ ]+ /, "rm -frv ", line); print line; next }
  { print }' "$f" > "$f.new" && mv "$f.new" "$f"
# the user-mode pick lists every architecture: only the x86 emulators exist now
U='    _pick qemu-user usr/bin/qemu-{aarch64{,_be},alpha,arm{,eb},hexagon,hppa,i386,loongarch64,m68k,microblaze{,el},mips{,64,64el,el,n32,n32el},or1k,ppc{,64,64le},riscv{32,64},s390x,sh4{,eb},sparc{,32plus,64},x86_64,xtensa{,eb}}'
once "$U"
awk -v u="$U" '$0==u { print "    _pick qemu-user usr/bin/qemu-{i386,x86_64}"; next } { print }' "$f" > "$f.new" && mv "$f.new" "$f"

# --- D. drop the package functions of the removed packages (expect 28)
n=0; for p in $REMOVED; do grep -qx "package_$p() {" "$f" && n=$((n+1)); done
[ "$n" = 28 ] || die "expected 28 package functions to remove, found $n"
awk -v r=" $REMOVED " '
  /^package_[A-Za-z0-9_.+-]+\(\) \{$/ { name=$0; sub(/^package_/, "", name); sub(/\(\).*/, "", name); skip = index(r, " " name " ") > 0 }
  skip { if ($0=="}") skip=0; next }
  { print }' "$f" > "$f.new" && mv "$f.new" "$f"
for p in $REMOVED; do ! grep -qx "package_$p() {" "$f" || die "package_$p still there"; done

# --- E. meta packages that depended on the removed ones
E1='    qemu-system-{aarch64,alpha,arm,avr,hexagon,hppa,loongarch64,m68k,microblaze,mips,or1k,ppc,riscv,rx,s390x,sh4,sparc,tricore,x86,xtensa}=$pkgver-$pkgrel'
E2='    qemu-hw-s390x-virtio-gpu-ccw=$pkgver-$pkgrel'
once "$E1"; once "$E2"
awk -v e1="$E1" -v e2="$E2" '
  $0==e1 { print "    qemu-system-x86=$pkgver-$pkgrel"; next }
  $0==e2 { next }
  { print }' "$f" > "$f.new" && mv "$f.new" "$f"

# --- F. nothing may still depend on or pick a removed package
for p in $REMOVED; do
  ! grep -qE "^ +_pick $p |^ +$p=\\\$pkgver|^  $p\$" "$f" || die "reference to $p left"
done
cat -s "$f" > "$f.new" && mv "$f.new" "$f"
echo "$MARK" >> "$f"
mv "$f" PKGBUILD
