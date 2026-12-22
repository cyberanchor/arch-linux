#!/bin/bash
# archvm LibreWolf (PLAN A12, KI-AV-018):
# 1. No ffmpeg. The Arch package depends on ffmpeg only to dlopen libavcodec at run time (H.264/AAC/HEVC); it is not a
#    build input. Dropping it keeps ~15 media libraries (x264, x265, vapoursynth, sdl3, ...) out of the image. The bundled
#    ffvpx/libvpx/dav1d decoders (VP8/VP9/AV1/Opus/Vorbis/FLAC/MP3) stay; media.ffmpeg.enabled=false stops the browser from
#    loading a system libavcodec even if one gets installed.
# 2. hardened_malloc instead of the bundled mozjemalloc: --disable-jemalloc makes Firefox use the libc malloc symbols, which
#    the preloaded hardened_malloc provides. RC1 loads it through /etc/ld.so.preload (system-wide); the launcher also sets
#    LD_PRELOAD so the browser keeps hardened_malloc if the global file is missing. Later: link it in (PLAN A13).
#    hardened-malloc is not added to depends: it is an own package that the world build containers cannot resolve
#    (makepkg fails "Could not resolve all dependencies"); packages/archvm-base.txt puts it into the image.
# 3. Tor-only DNS (KI-AV-027): librewolf-archvm.cfg (next to this file) is appended to librewolf.cfg in package() and
#    locks the proxy to Tor (127.0.0.1:9150), local DNS off, DNS over HTTPS off, no prefetch or speculative lookups.
#    policies.json gets DNSOverHTTPS and Proxy, both Locked, so the settings page shows them greyed out.
# 4. First-party SOCKS isolation at browser startup and Tor-specific network errors.
#    ARCHVM_NO_JIT=1 additionally requests a separate build without the JIT backend.
# All hardening/PGO/LTO options of the PKGBUILD stay as they are.
set -euo pipefail
f=PKGBUILD
here=$(dirname "$(readlink -f "$0")")
cfg="$here/librewolf-archvm.cfg"
case ${ARCHVM_NO_JIT:-0} in 0|1) ;; *) echo "invalid ARCHVM_NO_JIT" >&2; exit 1 ;; esac
[ -r "$cfg" ] || { echo "librewolf.sh: $cfg missing" >&2; exit 1; }
# All edits present = patched. Used for the final check and for a second run: a recipe that has only some of the edits
# (for example one patched by an older version of this file, ba266e0) fails instead of passing as done (Codex dbd34f5).
patched() {
  for file in librewolf-onion.patch librewolf-isolation.js librewolf-mode; do
    cmp -s "$file" "$here/$file" || return 1
  done
  grep -Fq 'patch --fuzz=0 -Np1 < "$startdir/librewolf-onion.patch"' "$f" || return 1
  grep -Fq 'cat "$startdir/librewolf-isolation.js" >> browser/components/BrowserGlue.sys.mjs' "$f" || return 1
  grep -Fq 'install -Dm755 "$startdir/librewolf-mode"' "$f" || return 1
  [[ $(grep -cx 'ac_add_options --disable-jit' "$f" || :) == "${ARCHVM_NO_JIT:-0}" ]] || return 1
  if [[ ${ARCHVM_NO_JIT:-0} == 1 ]]; then
    [[ $(grep -Fc 'grep -Fx "#define JS_CODEGEN_NONE 1"' "$f") == 2 ]] || return 1
  fi
  grep -q -- '--disable-jemalloc' "$f" && ! grep -qx '  ffmpeg' "$f" && grep -q 'enable-replace-malloc\$/d' "$f" \
    && grep -q 'media.ffmpeg.enabled' "$f" && grep -q 'export LD_PRELOAD=/usr/lib/libhardened_malloc.so' "$f" \
    && grep -q 'archvm-lock.cfg' "$f" && grep -q 'policies.DNSOverHTTPS = {"Enabled": false, "Locked": true}' "$f" && cmp -s archvm-lock.cfg "$cfg"
}
if grep -q -- '--disable-jemalloc' "$f"; then
  patched && exit 0
  echo "librewolf.sh: PKGBUILD is partly patched; start from the pristine recipe" >&2; exit 1
fi

[ "$(grep -cx '  ffmpeg' "$f")" = 1 ] || { echo "librewolf.sh: depends entry 'ffmpeg' not found exactly once" >&2; exit 1; }
sed -i '/^  ffmpeg$/d' "$f"

# LibreWolf's own mozconfig (in the source tarball) sets --enable-replace-malloc and --enable-jemalloc; configure refuses
# --enable-replace-malloc together with --disable-jemalloc ("not available in this configuration", 2026-12-22 build).
# Drop both right after prepare() moves that file to ../mozconfig.
[ "$(grep -cx '  mv mozconfig ../mozconfig' "$f")" = 1 ] || { echo "librewolf.sh: 'mv mozconfig' anchor not found" >&2; exit 1; }
sed -i 's|^  mv mozconfig ../mozconfig$|&\n  # archvm: no mozjemalloc/replace-malloc (world/patches/librewolf.sh)\n  grep -qx "ac_add_options --enable-replace-malloc" ../mozconfig \&\& grep -qx "ac_add_options --enable-jemalloc" ../mozconfig \|\| { echo "librewolf: malloc lines not in mozconfig" >\&2; return 1; }\n  sed -i -e "/^ac_add_options --enable-replace-malloc$/d" -e "/^ac_add_options --enable-jemalloc$/d" ../mozconfig|' "$f"

[ "$(grep -cx 'ac_add_options --disable-updater' "$f")" = 1 ] || { echo "librewolf.sh: mozconfig anchor not found" >&2; exit 1; }
sed -i 's/^ac_add_options --disable-updater$/ac_add_options --disable-updater\n\n# archvm: system malloc (hardened_malloc) instead of mozjemalloc\nac_add_options --disable-jemalloc/' "$f"

[ "$(grep -cx 'pref("spellchecker.dictionary_path", "/usr/share/hunspell");' "$f")" = 1 ] || { echo "librewolf.sh: vendor.js anchor not found" >&2; exit 1; }
sed -i 's|^pref("spellchecker.dictionary_path", "/usr/share/hunspell");$|&\n\n// archvm: no system ffmpeg (KI-AV-018); bundled ffvpx/libvpx/dav1d decoders stay\npref("media.ffmpeg.enabled", false);|' "$f"

[ "$(grep -cx 'exec /usr/lib/$pkgname/librewolf "\\$@"' "$f")" = 1 ] || { echo "librewolf.sh: wrapper anchor not found" >&2; exit 1; }
sed -i 's|^exec /usr/lib/$pkgname/librewolf "\\$@"$|# archvm: hardened_malloc (also in /etc/ld.so.preload on archvm; loading it twice is a no-op)\nexport LD_PRELOAD=/usr/lib/libhardened_malloc.so\\${LD_PRELOAD:+:\\$LD_PRELOAD}\n&|' "$f"

for file in librewolf-onion.patch librewolf-isolation.js librewolf-mode; do
  cp "$here/$file" "$file"
done
if [[ ${ARCHVM_NO_JIT:-0} == 1 ]]; then
  [[ $(grep -Fxc '  ./mach build --priority normal' "$f") == 2 ]] || { echo "PGO anchors missing" >&2; exit 1; }
  sed -i '/^ac_add_options --disable-jemalloc$/a ac_add_options --disable-jit' "$f"
  sed -i '/^  \.\/mach build --priority normal$/a\  grep -Fx "JS_CODEGEN_NONE = 1" obj/config/autoconf.mk || return 1\n  grep -Fx "#define JS_CODEGEN_NONE 1" obj/mozilla-config.h || return 1' "$f"
fi
ins=$(mktemp)
trap 'rm -f "$ins"' EXIT
cat > "$ins" <<'PKG'
  # archvm: apply before both PGO stages. Refuse stale or missing source anchors.
  patch --fuzz=0 -Np1 < "$startdir/librewolf-onion.patch" || return 1
  grep -q 'function BG__beforeUIStartup' browser/components/BrowserGlue.sys.mjs || return 1
  cat "$startdir/librewolf-isolation.js" >> browser/components/BrowserGlue.sys.mjs
PKG
sed -i '/^  mv mozconfig ..\/mozconfig$/r '"$ins" "$f"

# Tor-only DNS: the locked prefs travel as a file next to the PKGBUILD ($startdir in makepkg).
cp "$cfg" archvm-lock.cfg
[ "$(grep -cx '  touch "$appdir/is-packaged-app"' "$f")" = 1 ] || { echo "librewolf.sh: package() anchor not found" >&2; exit 1; }
cat > "$ins" <<'PKG'
  # archvm: Tor-only DNS and proxy, locked (world/patches/librewolf.sh, KI-AV-027)
  cat "$startdir/archvm-lock.cfg" >> "$appdir/librewolf.cfg"
  jq '.policies.DNSOverHTTPS = {"Enabled": false, "Locked": true}
    | .policies.Proxy = {"Mode": "manual", "Locked": true, "SOCKSProxy": "127.0.0.1:9150", "SOCKSVersion": 5,
                         "UseProxyForDNS": true, "Passthrough": ""}' \
    "$appdir/distribution/policies.json" > "$srcdir/policies-archvm.json"
  install -m644 "$srcdir/policies-archvm.json" "$appdir/distribution/policies.json"
PKG
sed -i '/^  touch "\$appdir\/is-packaged-app"$/r '"$ins" "$f"

cat > "$ins" <<'PKG'
  install -Dm755 "$startdir/librewolf-mode" "$pkgdir/usr/bin/librewolf-mode"
  # Replace the upstream desktop entry and its direct-binary actions.
  # The Hardened entry retains the original desktop ID for URL handlers.
  local mode entry
  for mode in hardened strict; do
    entry=archvm-strict
    if [[ $mode == hardened ]]; then entry=librewolf; fi
    install -Dm644 /dev/stdin "$pkgdir/usr/share/applications/$entry.desktop" <<DESKTOP
[Desktop Entry]
Type=Application
Name=LibreWolf (${mode^})
Exec=/usr/bin/librewolf-mode $mode %u
Icon=librewolf
Categories=Network;WebBrowser;
Terminal=false
DESKTOP
    if [[ $mode == hardened ]]; then
      echo 'MimeType=text/html;application/xhtml+xml;x-scheme-handler/http;x-scheme-handler/https;' >> "$pkgdir/usr/share/applications/$entry.desktop"
    fi
  done
PKG
desktop='  install -Dvm644 ../$pkgname.desktop "$pkgdir/usr/share/applications/$pkgname.desktop"'
[[ $(grep -Fxc "$desktop" "$f") == 1 ]] || { echo "desktop anchor missing" >&2; exit 1; }
sed -i '/^  install -Dvm644 \.\.\/\$pkgname\.desktop /r '"$ins" "$f"

patched || { echo "librewolf.sh: edit check failed" >&2; exit 1; }
