#!/bin/bash
# Build the kernel .config: Arch linux-hardened config -> localmodconfig (laptop lsmod)
# -> merge fragments -> olddefconfig -> verify every requested value.
# Usage (inside hardarch-builder as builder): apply.sh [gcc|clang|hybrid]
# hybrid: the experimental kernel of tools/hybrid-build.sh; KTREE points to its tree (with the kernel-hybrid patches applied)
# archvm: the hybrid kernel as a QEMU guest (tools/archvm-kernel.sh): guest lsmod (no modules) + 60-archvm-guest.config
set -euo pipefail
VARIANT=${1:-gcc}
K=${KTREE:-/build/src/linux-hardened/src/linux-7.3.6}        # pristine, patched tree from `makepkg -od`
F=/build/kconfig
OUT=$F/generated/final-$VARIANT.config
MK=(make -s)
FRAGS=("$F/10-remove.config" "$F/20-hardening.config" "$F/30-required.config")
if [ "$VARIANT" = clang ]; then MK+=(LLVM=1); FRAGS+=("$F/40-clang.config"); fi
if [ "$VARIANT" = hybrid ]; then FRAGS+=("$F/50-hybrid.config"); fi
LSMOD=$F/laptop-lsmod.txt
if [ "$VARIANT" = archvm ]; then FRAGS+=("$F/50-hybrid.config" "$F/60-archvm-guest.config"); LSMOD=$F/archvm-lsmod.txt; fi
cd "$K"
cp /build/src/linux-hardened/config.x86_64 .config
"${MK[@]}" olddefconfig
cp .config $F/stock.config
yes '' | "${MK[@]}" LSMOD=$LSMOD localmodconfig >/dev/null 2>$F/localmod.err || true
cp .config $F/localmod.config
scripts/kconfig/merge_config.sh -m .config "${FRAGS[@]}" > $F/merge.log 2>&1
"${MK[@]}" olddefconfig
mkdir -p $F/generated; cp .config "$OUT"; cp .config $F/final.config
bad=0
# a later fragment overrides an earlier one (50-hybrid.config changes CONFIG_LSM, KFENCE): verify the last value per symbol
declare -A last
for f in "${FRAGS[@]}"; do
  while read -r line; do last[$(grep -oE 'CONFIG_[A-Za-z0-9_]+' <<<"$line" | head -1)]=$f; done \
    < <(grep -E '^(CONFIG_[A-Za-z0-9_]+=|# CONFIG_[A-Za-z0-9_]+ is not set$)' "$f")
done
for f in "${FRAGS[@]}"; do
  while read -r line; do
    sym=$(grep -oE 'CONFIG_[A-Za-z0-9_]+' <<<"$line" | head -1)
    [ "${last[$sym]}" = "$f" ] || continue
    want=$(sed -E 's/^# (CONFIG_[A-Za-z0-9_]+) is not set/\1=n/' <<<"$line")
    have=$(grep -E "^($sym=|# $sym is not set)" .config | sed -E 's/^# (CONFIG_[A-Za-z0-9_]+) is not set/\1=n/' || true)
    [ -z "$have" ] && have="$sym=n"
    [ "$want" = "$have" ] && continue
    # known and accepted: debugfs is selected by tracing, but built ALLOW_NONE (unmountable)
    [ "$sym" = CONFIG_DEBUG_FS ] && grep -q '^CONFIG_DEBUG_FS_ALLOW_NONE=y' .config && continue
    echo "MISMATCH $(basename "$f"): want $want have $have"; bad=1
  done < <(grep -E '^(CONFIG_[A-Za-z0-9_]+=|# CONFIG_[A-Za-z0-9_]+ is not set$)' "$f")   # not free-form comments that start with '# CONFIG_'
done
printf '%-9s modules=%-5s builtin=%s\n' stock "$(grep -c '=m$' $F/stock.config)" "$(grep -c '=y$' $F/stock.config)"
printf '%-9s modules=%-5s builtin=%s\n' "$VARIANT" "$(grep -c '=m$' "$OUT")" "$(grep -c '=y$' "$OUT")"
exit $bad
