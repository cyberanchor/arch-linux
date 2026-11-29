#!/bin/bash
# Run installer/run-install-test.sh and save a report under reports/ (same layout as the existing install reports).
# usage: [ISO=/path/to.iso] installer/run-install-report.sh legacy|uefi [tag]     e.g. tag = testfill
set -uo pipefail
MODE=${1:?legacy|uefi}; TAG=${2:-}
TOP=$(cd "$(dirname "$0")/.." && pwd); L=/srv/hardarch/logs/rc
ISO=${ISO:-$(ls -t /srv/hardarch/iso/hardarch-*.iso | head -1)}; export ISO
OUT=$TOP/reports/$(date -u +%Y%m%dT%H%M%SZ)-install-$MODE${TAG:+-$TAG}.txt
{
  echo "hardarch installer end-to-end test: $MODE ($(date -u +%FT%TZ))${TAG:+ [$TAG]}"
  echo "ISO: $ISO $(stat -c %s "$ISO") bytes sha256 $(sha256sum "$ISO" | cut -d' ' -f1)"
  echo "worktree commit: $(git -C "$TOP" -c safe.directory='*' rev-parse --short HEAD)"
  echo; echo "== runner output"
  /srv/hardarch/installer/run-install-test.sh "$MODE" 2>&1
  echo; echo "== stage 1 (installer, unattended) log lines"
  grep -a '^hardarch-install' $L/install-stage1.log | tr -d '\r' | tail -60
  echo; echo "== stage 2 (installed system) serial log, tail"
  tr -d '\r' < $L/install-stage2.log | tail -70
} > "$OUT" 2>&1
echo "report: $OUT"
