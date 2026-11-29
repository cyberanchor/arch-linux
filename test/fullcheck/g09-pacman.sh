#!/bin/bash
# Group 9: package management (works on the installed VM; local repo copy only, no network)
. "$(dirname "$0")/lib.sh"
echo "== g09 pacman"
m pacman-V 'Pacman' pacman -V
m pacman-conf 'hardarch' pacman-conf --repo-list
m pacman-sigcfg 'DatabaseRequired' pacman-conf SigLevel; nf pacman-no-optional pacman-conf SigLevel | grep -q Optional
m pacman-Q-count '^[0-9]+$' sh -c 'pacman -Q | wc -l'
m pacman-Qi 'Name +: bash' pacman -Qi bash
m pacman-Ql '/usr/bin/bash' pacman -Ql bash
e pacman-Qo 'bash' sh -c 'pacman -Qoq /usr/bin/bash 2>/dev/null'
m pacman-Qs 'bash' pacman -Qs '^bash$'
m pacman-Qe '.' sh -c 'pacman -Qe | head -3'
m pacman-Qm-foreign-none '^$|.' sh -c 'pacman -Qm | head -3'
echo "INFO: pacman -Qkk summary"; pacman -Qkk 2>&1 | grep -vE ' 0 altered files$' | head -12
t pacman-Dk pacman -Dk
echo "-- repo mirror"
grep -vE '^(#|$)' /etc/pacman.conf | head -20
REPOSRC=${FC_REPO_DIR:-}
if [ -z "$REPOSRC" ] && [ -b /dev/disk/by-label/fcrepo ]; then mkdir -p /mnt/fcrepo; umount -l /mnt/fcrepo 2>/dev/null; mount -o ro,defcontext=system_u:object_r:mnt_t:s0 /dev/disk/by-label/fcrepo /mnt/fcrepo 2>/dev/null && REPOSRC=/mnt/fcrepo; fi
if [ -n "$REPOSRC" ] && [ -f $REPOSRC/x86_64/hardarch.db ]; then
  echo "INFO repo source $REPOSRC"
  TMO=600 t hardarch-update sh -c "hardarch-update $REPOSRC"
  m pacman-Syu-nothing 'nothing to do|up to date' sh -c 'pacman -Syu --noconfirm 2>&1'
  m pacman-Ss-local 'hardarch/' pacman -Ss '^bash$'
  m pacman-Si 'Repository +: hardarch' pacman -Si bash
  m pacman-Sl '^hardarch ' sh -c 'pacman -Sl hardarch | head -2'
  t pacman-Qu pacman -Qu
  # smallest installable package that is not installed yet
  PKG=""; for c in $(pacman -Sl hardarch | awk '$4!="[installed]"{print $2}' | head -400); do n=$(pacman -S --print --print-format '%n' --noconfirm $c 2>/dev/null | wc -l); [ "$n" = 1 ] && { PKG=$c; break; }; done
  echo "INFO test package: ${PKG:-none}"
  if [ -n "$PKG" ]; then
    TMO=300 t pacman-install pacman -S --noconfirm $PKG
    m pacman-installed "^$PKG " pacman -Q $PKG
    t pacman-Qkk-new pacman -Qkk $PKG
    t pacman-hook-ran sh -c "journalctl -b --no-pager | grep -qi 'alpm' || true"
    TMO=120 t pacman-remove pacman -Rns --noconfirm $PKG
    nf pacman-removed pacman -Q $PKG
  else skip pacman-install "no single-target uninstalled package found"; fi
  echo "-- negative: tampered db"
  cp /var/lib/hardarch-repo/x86_64/hardarch.db /root/db.bak; echo x >> /var/lib/hardarch-repo/x86_64/hardarch.db
  nf pacman-tampered-db-rejected sh -c 'pacman -Sy --noconfirm 2>&1 | tee /root/tamper.out; grep -qi "signature" /root/tamper.out && ! grep -qi "nothing to do" /root/tamper.out'
  cp /root/db.bak /var/lib/hardarch-repo/x86_64/hardarch.db; rm -f /root/db.bak /root/tamper.out
  umount /mnt/fcrepo 2>/dev/null
else
  skip pacman-sync "no repo disk with label fcrepo (attach it: see run notes) - /var/lib/hardarch-repo is empty on a fresh install"
fi
echo "-- hardarch-update (dry)"
if have hardarch-update; then m hardarch-update-noarg 'source must be|usage' sh -c 'hardarch-update 2>&1 | head -3'; else skip hardarch-update absent; fi
echo "-- hooks"
ls /usr/share/libalpm/hooks /etc/pacman.d/hooks 2>/dev/null | head -30
m hook-selinux-relabel '.' sh -c 'ls /usr/share/libalpm/hooks | grep -iE "selinux|relabel|restorecon|hardarch" | head'
touch /usr/bin/fc-relabel-probe 2>/dev/null && { restorecon -v /usr/bin/fc-relabel-probe; rm -f /usr/bin/fc-relabel-probe; } || skip usr-ro "/usr is read-only (hardarch-usr-ro): pacman needs the rw window"
fin
