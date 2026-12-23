#!/bin/bash
# Build-time assertions on the finished image tree (docs/archvm/PLAN.md P3, O7). Usage: assert-image.sh ROOT release|debug selinux(1|0)
# Prints one line per check; exit 1 if any fails. Called by build-vmimage.sh; also usable on an unpacked squashfs.
R=${1:?root}; FLAVOUR=${2:?flavour}; SEL=${3:-1}; TC=${4:-0}   # TC=1: release-test image (root console on ttyS0, see customize.sh)
bad=0
chk() { if eval "$2"; then echo "assert ok:   $1"; else echo "assert FAIL: $1"; bad=1; fi; }
chk "no setuid or setgid file anywhere" '[ -z "$(find "$R" -xdev -type f \( -perm -4000 -o -perm -2000 \) 2>/dev/null | head -1)" ]'
chk "tmpfiles does not set setgid on utempter again" '[ "$(readlink "$R/etc/tmpfiles.d/libutempter.conf")" = /dev/null ]'
chk "no sudo, doas or su-like escalation binary except su (setuid stripped)" '! ls "$R"/usr/bin/sudo "$R"/usr/bin/doas "$R"/usr/bin/sudoedit "$R"/usr/bin/run0 >/dev/null 2>&1'
chk "no sudoers file" '[ ! -e "$R/etc/sudoers" ] && [ -z "$(ls "$R"/etc/sudoers.d 2>/dev/null)" ]'
chk "root password locked" 'awk -F: '"'"'$1=="root"{ok=($2 ~ /^[!*]/)} END{exit !ok}'"'"' "$R/etc/shadow"'
chk "no other account has a password hash" '! awk -F: '"'"'$2 !~ /^[!*]/ && $2 != ""{f=1} END{exit !f}'"'"' "$R/etc/shadow"'
chk "desktop user uid 1000, bash, in group autologin" 'grep -q "^user:x:1000:1000:.*:/bin/bash$" "$R/etc/passwd" && grep -q "^autologin:.*[:,]user\(,\|$\)" "$R/etc/group"'
chk "no other login shell users (uid>=1000)" '[ "$(awk -F: '"'"'$3>=1000 && $3<65534{n++} END{print n+0}'"'"' "$R/etc/passwd")" = 1 ]'
chk "root has no usable shell in release" '[ "$FLAVOUR" != release ] || [ "$TC" = 1 ] || grep -q "^root:x:0:0:.*:/usr/bin/nologin$" "$R/etc/passwd"'
chk "LightDM autologin of user" 'grep -q "^autologin-user=user$" "$R/etc/lightdm/lightdm.conf.d/50-archvm.conf"'
chk "LightDM autologin again after Log Out (timeout 1, KI-AV-063)" 'grep -q "^autologin-user-timeout=1$" "$R/etc/lightdm/lightdm.conf.d/50-archvm.conf"'
chk "polkit: only time and tor for the desktop user" 'grep -q "timedate1.set-time" "$R/etc/polkit-1/rules.d/50-archvm.rules"'
chk "tor.service not enabled (the time dialog starts it)" '! find "$R/etc/systemd/system" "$R/usr/lib/systemd/system" -path "*.wants/tor.service" 2>/dev/null | grep -q .'
chk "nftables.service and NetworkManager enabled" '[ -L "$R/etc/systemd/system/multi-user.target.wants/nftables.service" ] && [ -L "$R/etc/systemd/system/multi-user.target.wants/NetworkManager.service" ]'
chk "kill switch table present in nftables.conf include" 'grep -q "nftables.d/\*.nft" "$R/etc/nftables.conf" && grep -q "table inet archvm" "$R/etc/nftables.d/archvm.nft"'
chk "userns sysctl on (owner decision KI-AV-033)" 'grep -q "^kernel.unprivileged_userns_clone = 1" "$R/etc/sysctl.d/99-archvm-userns.conf"'
chk "release: no serial getty, serial-getty masked" '[ "$FLAVOUR" != release ] || [ "$TC" = 1 ] || [ "$(readlink "$R/etc/systemd/system/serial-getty@ttyS0.service")" = /dev/null ]'
chk "LibreWolf menu entries (hardened, wasm, strict) in the image, with the mode launcher" 'for f in librewolf archvm-wasm archvm-strict; do grep -q "^Exec=/usr/local/bin/librewolf-mode " "$R/usr/local/share/applications/$f.desktop" || exit 1; done; [ -x "$R/usr/local/bin/librewolf-mode" ] && [ -x "$R/usr/bin/librewolf" ]'
chk "LibreWolf (Hardened) is in the top level of the menu (X-Xfce-Toplevel; the Network menu excludes it, so without the category it appeared nowhere)" 'grep -q "^Categories=.*X-Xfce-Toplevel" "$R/usr/local/share/applications/librewolf.desktop" && ! grep -q "X-Xfce-Toplevel" "$R/usr/local/share/applications/archvm-wasm.desktop"'
chk "menu file hides About Xfce, Mail Reader and the generic Web Browser; package files kept" 'for f in xfce4-about xfce4-mail-reader xfce4-web-browser; do grep -q "<Filename>$f.desktop</Filename>" "$R/etc/xdg/menus/xfce-applications.menu" || exit 1; done; [ -e "$R/usr/share/applications/xfce4-web-browser.desktop" ]'
chk "exo preferred browser is LibreWolf hardened" 'grep -q "^WebBrowser=archvm-librewolf$" "$R/etc/xdg/xfce4/helpers.rc" && grep -q "^X-XFCE-Category=WebBrowser$" "$R/usr/local/share/xfce4/helpers/archvm-librewolf.desktop"'
chk "XFCE preferred applications are installed" '(
  for app in thunar xfce4-terminal; do [ -f "$R/usr/share/xfce4/helpers/$app.desktop" ] || exit 1; done
  grep -qx FileManager=thunar "$R/etc/xdg/xfce4/helpers.rc" &&
  grep -qx TerminalEmulator=xfce4-terminal "$R/etc/xdg/xfce4/helpers.rc" &&
  grep -Fxq "x-scheme-handler/https=librewolf.desktop;" "$R/etc/xdg/mimeapps.list" &&
  [ -f "$R/usr/share/applications/xfce4-mime-settings.desktop" ]
)'
chk "private XDG directories in the live account" '(
  cmp "$R/etc/skel/.config/user-dirs.dirs" "$R/home/user/.config/user-dirs.dirs" || exit 1
  for name in Desktop Documents Downloads Music Pictures Public Templates Videos; do
    [ "$(stat -c %u:%g:%a "$R/home/user/$name")" = 1000:1000:700 ] || exit 1
  done
)'
chk "desktop shortcuts and diagnostics" '(
  for app in htop ifconfig xfce4-appfinder xfce4-popup-whiskermenu; do [ -x "$R/usr/bin/$app" ] || exit 1; done
  xml=$R/etc/xdg/xfce4/xfconf/xfce-perchannel-xml
  grep -q "xfce4-terminal -x htop" "$xml/xfce4-keyboard-shortcuts.xml" &&
  ! grep -q "xflock4" "$xml/xfce4-keyboard-shortcuts.xml" &&
  grep -q -- "-lock-screen" "$xml/xfce4-panel.xml" &&
  grep -q "THUNAR_EXECUTE_SHELL_SCRIPT_NEVER" "$xml/thunar.xml" &&
  grep -qx "GDK_CORE_DEVICE_EVENTS=1" "$R/etc/environment" &&
  grep -qx "gtk-recent-files-enabled=false" "$R/etc/gtk-3.0/settings.ini"
)'
chk "Tor Controls and the restricted new circuits service" '(
  unit=$R/usr/lib/systemd/system/archvm-tor-newnym.service
  [ -x "$R/usr/lib/archvm/tor-menu" ] && [ -x "$R/usr/lib/archvm/tor-newnym" ] &&
  grep -qx "Exec=/usr/lib/archvm/tor-menu" "$R/usr/local/share/applications/archvm-tor-menu.desktop" &&
  grep -qx "User=tor" "$unit" && grep -Fxq "Requisite=tor.service" "$unit" &&
  grep -Fxq "RestrictAddressFamilies=AF_UNIX" "$unit" &&
  grep -Fq "archvm-tor-newnym.service" "$R/etc/polkit-1/rules.d/50-archvm.rules"
)'
chk "Restart Tor menu item and script; polkit rule for tor.service sorts before the catch-all" '[ -x "$R/usr/lib/archvm/tor-restart" ] && grep -q "^Exec=/usr/lib/archvm/tor-menu --restart$" "$R/usr/local/share/applications/archvm-tor-restart.desktop" && grep -q "tor.service" "$R/etc/polkit-1/rules.d/50-archvm.rules" && ls "$R"/etc/polkit-1/rules.d/ | sort | head -1 | grep -q "^49-"'
chk "panel has the Tor status item (genmon tor-status)" 'grep -q "/usr/lib/archvm/tor-status" "$R/etc/xdg/xfce4/xfconf/xfce-perchannel-xml/xfce4-panel.xml" && [ -x "$R/usr/lib/archvm/tor-status" ]'
chk "all RC1 programs present: archvm-clip, psi-plus, gpa, electrum, monero (CLI + GUI), librewolf + overlay launcher" 'for f in usr/bin/archvm-clip usr/bin/psi-plus usr/bin/gpa usr/bin/electrum usr/bin/monero-wallet-cli usr/bin/monero-wallet-gui usr/bin/librewolf usr/local/bin/librewolf-mode usr/lib/archvm/time-dialog usr/bin/tor; do [ -x "$R/$f" ] || { echo "missing $f" >&2; exit 1; }; done'
chk "qTox image store is in the image (a read-only containers store with at least one image)" '[ -s "$R/usr/lib/containers/storage/overlay-images/images.json" ] && grep -q "archvm-qtox" "$R/usr/lib/containers/storage/overlay-images/images.json" || [ "${ARCHVM_SKIP_TOX:-0}" = 1 ]'
chk "LibreWolf binaries carry user.pax.flags=m (OpenPaX MPROTECT would kill the JS engine; KI-AV-051)" 'for f in librewolf librewolf-bin; do [ "$(python3 -I -c "import os,sys; print(os.getxattr(sys.argv[1], \"user.pax.flags\").decode())" "$R/usr/lib/librewolf/$f" 2>/dev/null)" = m ] || exit 1; done'
[ "$SEL" = 1 ] && chk "systemd --user gets its SELinux context (pam_selinux in /usr/lib/pam.d/systemd-user)" 'grep -q "^session[[:space:]]\+required[[:space:]]\+pam_selinux.so open" "$R/usr/lib/pam.d/systemd-user"'
[ "$SEL" = 1 ] && chk "archvm SELinux module installed" 'ls "$R"/var/lib/selinux/hardarch/active/modules/*/archvm_user >/dev/null 2>&1'
chk "release-test only: marker present exactly when TC=1" '[ "$TC" = 1 ] && grep -q "^ARCHVM_TEST_CONSOLE=1" "$R/etc/archvm-release" || { [ "$TC" = 0 ] && ! grep -q ARCHVM_TEST_CONSOLE "$R/etc/archvm-release"; }'
exit $bad
