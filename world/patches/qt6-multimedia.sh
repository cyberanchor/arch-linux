#!/bin/bash
# archvm (docs/archvm/PLAN.md P7, KI-AV-040): Psi+ links Qt6 Multimedia (QSoundEffect, QMediaPlayer), but the guest has no sound and
# no media decoders (KI-AV-018: no ffmpeg, no gstreamer). Build only the core library: no FFmpeg and no GStreamer backend, so the
# package no longer depends on qt6-multimedia-backend and the image gets neither ffmpeg nor gstreamer. Without a backend plugin Qt
# reports an error when a program tries to play something; Psi+ stays usable.
set -euo pipefail
f=PKGBUILD
[ "$(grep -c '^pkgname=(qt6-multimedia$' "$f")" = 1 ] || { echo "qt6-multimedia.sh: pkgname anchor" >&2; exit 1; }
[ "$(grep -c -- '-DCMAKE_MESSAGE_LOG_LEVEL=STATUS' "$f")" = 1 ] || { echo "qt6-multimedia.sh: cmake anchor" >&2; exit 1; }
[ "$(grep -c '^package_qt6-multimedia-gstreamer() {$' "$f")" = 1 ] || { echo "qt6-multimedia.sh: gstreamer anchor" >&2; exit 1; }
sed -i '/^pkgname=(qt6-multimedia$/,/qt6-multimedia-gstreamer)$/c\pkgname=(qt6-multimedia)' "$f"
sed -i -E '/^ +(ffmpeg|gst-plugins-bad-libs|gst-plugins-base)$/d' "$f"
sed -i 's/-DCMAKE_MESSAGE_LOG_LEVEL=STATUS/-DCMAKE_MESSAGE_LOG_LEVEL=STATUS -DFEATURE_ffmpeg=OFF -DFEATURE_gstreamer=OFF/' "$f"
sed -i '/depends+=(qt6-multimedia-backend)/d' "$f"
sed -i '/# Split plugins/,/PluginImplPrivate.json$/d' "$f"
sed -i '/^package_qt6-multimedia-gstreamer() {$/,$d' "$f"
# the cmake call must still be well formed and the removed pieces must be gone
grep -q '^pkgname=(qt6-multimedia)$' "$f" && grep -q 'FEATURE_ffmpeg=OFF' "$f"
! grep -qE 'qt6-multimedia-backend|ffmpeg\)|gst-plugins|Split plugins|package_qt6-multimedia-(ffmpeg|gstreamer)' "$f" \
  || { echo "qt6-multimedia.sh: leftovers in PKGBUILD" >&2; grep -nE 'backend|ffmpeg|gst-' "$f" >&2; exit 1; }
