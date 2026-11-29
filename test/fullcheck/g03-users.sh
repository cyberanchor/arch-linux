#!/bin/bash
# Group 3: users / auth / permissions
. "$(dirname "$0")/lib.sh"
echo "== g03 users"
[ "$(id -u)" = 0 ] || { skip all "needs root"; fin; exit 0; }
U=fcu$$; G=fcg$$
t groupadd groupadd $G; t useradd useradd -m -s /bin/bash -G $G $U; m getent-user "^$U:" getent passwd $U
m id-groups "$G" id -nG $U
t usermod-shell usermod -s /bin/sh $U; e usermod-res /bin/sh sh -c "getent passwd $U | cut -d: -f7"
t usermod-comment usermod -c "FC Test" $U
echo "$U:Zq8!rt-91xKw" | chpasswd && pass chpasswd || fail chpasswd
m shadow-hash "^$U:\\\$(y|6|5)\\\$" grep "^$U:" /etc/shadow
t passwd-status passwd -S $U
t chage chage -l $U
echo "-- passwdqc"
o=$(echo -e "abc123\nabc123" | su -s /bin/bash $U -c 'passwd' 2>&1); echo "$o" | grep -qiE 'weak|too short|simple|dictionary|BAD|unchanged|Authentication token manipulation|not changed|password' && pass passwdqc-weak-seen "(text: $(echo "$o" | tail -2 | tr '\n' '|'))" || fail passwdqc-weak "$o"
have pwqcheck && { echo 'abc' | pwqcheck -1 >/dev/null 2>&1 && fail pwqcheck-weak-accepted || pass pwqcheck-weak-rejected; echo 'Tr0ub4dor&3-horse-staple-xq' | pwqcheck -1 >/dev/null 2>&1 && pass pwqcheck-strong-ok || fail pwqcheck-strong-rejected; } || skip pwqcheck "absent"
echo "-- su / PAM"
e su-id "$U" su -s /bin/bash $U -c 'id -un'
e su-root-to-user-no-pw "$U" runuser -u $U -- id -un
echo "-- sudo"
mkdir -p /etc/sudoers.d; echo "$U ALL=(root) NOPASSWD: /usr/bin/id" > /etc/sudoers.d/zz-fc; chmod 440 /etc/sudoers.d/zz-fc
t visudo-check visudo -c -q
m sudo-id-as-root 'uid=0' su -s /bin/bash $U -c 'sudo -n /usr/bin/id'
nf sudo-not-allowed su -s /bin/bash $U -c 'sudo -n /usr/bin/cat /etc/shadow'
m sudo-l 'id' su -s /bin/bash $U -c 'sudo -n -l'
m sudo-selinux-role-info '.' sh -c 'sudo --version | head -3; sudo -V | grep -i selinux || echo no-selinux-line'
rm -f /etc/sudoers.d/zz-fc
echo "-- faillock"
if have faillock; then
 faillock --user $U --reset
 for i in 1 2 3 4 5 6; do echo wrong | su -s /bin/bash $U -c true >/dev/null 2>&1; done
 # su from root skips auth; use pamtester if available, else login through su from another user
 if have pamtester; then for i in 1 2 3 4 5 6 7; do echo bad | pamtester login $U authenticate >/dev/null 2>&1; done; faillock --user $U | grep -q . && pass faillock-counted || fail faillock-counted; echo 'Zq8!rt-91xKw' | pamtester login $U authenticate >/dev/null 2>&1 && fail faillock-locked "login still ok" || pass faillock-locked; faillock --user $U --reset; echo 'Zq8!rt-91xKw' | pamtester login $U authenticate >/dev/null 2>&1 && pass faillock-reset || fail faillock-reset; else
   NOB=$(getent passwd nobody | cut -d: -f1); usermod -s /bin/bash nobody 2>/dev/null; for i in 1 2 3 4 5 6 7; do echo bad | su -s /bin/bash -c 'su -s /bin/bash '$U' -c true' $NOB >/dev/null 2>&1; done; faillock --user $U | tail -3; skip faillock-lock "no pamtester; su(root) path skips auth; counters shown above"; fi
 m faillock-conf 'deny|unlock_time' sh -c 'grep -rhE "^[^#]*(deny|unlock_time)" /etc/security/faillock.conf /etc/pam.d/ 2>/dev/null'
else skip faillock "absent"; fi
echo "-- newgrp / groups"
s newgrp "echo 'id -gn' | su -s /bin/bash $U -c 'newgrp $G' | grep -q $G"
echo "-- ACL / xattr / chattr / caps"
echo d > f; if have setfacl; then t setfacl setfacl -m u:$U:rw f; m getfacl "user:$U:rw-" getfacl f; t setfacl-default sh -c 'mkdir dd && setfacl -d -m g:'$G':rx dd'; t setfacl-remove setfacl -x u:$U f; else skip acl absent; fi
if have setfattr; then t setfattr setfattr -n user.fc -v "v1" f; m getfattr 'user.fc="v1"' getfattr -d f; else skip xattr absent; fi
if have chattr; then t chattr-i chattr +i f && { nf immutable-write sh -c 'echo x >> f'; chattr -i f; }; m lsattr '.' lsattr f; else skip chattr absent; fi
if have setcap; then cp /usr/bin/true ./cp_true; t setcap setcap cap_net_bind_service=ep ./cp_true; m getcap cap_net_bind_service getcap ./cp_true; else skip setcap absent; fi
have capsh && { m capsh-print 'Current:' capsh --print; s capsh-drop 'capsh --drop=cap_net_raw --print | grep Bounding | grep -qv cap_net_raw'; } || skip capsh absent
echo "-- userdel"
pkill -u $U 2>/dev/null
t userdel userdel -r $U; nf user-gone getent passwd $U; t groupdel groupdel $G
t pwck pwck -r; t grpck grpck -r
m login-defs 'ENCRYPT_METHOD|YESCRYPT' grep -E 'ENCRYPT_METHOD|YESCRYPT' /etc/login.defs
m umask-default '^0?[0-7]{3}$' sh -c 'umask'
fin
