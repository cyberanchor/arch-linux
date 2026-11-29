#!/bin/bash
# hardarch runtime smoke test. Run as root inside a DISPOSABLE system (test VM or a container made from the
# rootfs): it executes every ELF program of the image with --version and --help and then exercises key
# libraries and services. Flags SIGABRT/SIGSEGV/SIGILL/SIGBUS/SIGFPE, fortify/ssp/assert messages and
# loader failures (missing library, symbol, GLIBC version).
# Usage: smoke-binaries.sh [all|bins|services|post]   (default all)     Env: OUT=/var/log/smoke JOBS=4 TMO=5 OPTS='--version --help NOARG -h -V FILE'
# Result: $OUT/{bins.tsv,skipped.txt,flagged.txt,services.txt,post.txt,summary.txt,flagged/}
export LC_ALL=C
OUT=${OUT:-/var/log/smoke}; JOBS=${JOBS:-4}; TMO=${TMO:-5}
OPTS=${OPTS:---version --help NOARG -h -V FILE}; W=${W:-/var/tmp/smoke-work}   # OPTS: arguments tried for every binary (NOARG = none, FILE = /etc/os-release)
DENY='^(shutdown|reboot|poweroff|halt|init|telinit|kexec|mkfs.*|mke2fs|mke[0-9a-z]*fs|mkswap|mkdosfs|wipefs|sgdisk|sfdisk|fdisk|cfdisk|gdisk|cgdisk|parted|partprobe|cryptsetup.*|veritysetup|integritysetup|dd|shred|kill|killall|pkill|skill|snice|nft|iptables.*|ip6tables.*|xtables.*|ebtables.*|arptables.*|setenforce|load_policy|.*wipe.*|blkdiscard|fstrim|swapoff|swapon|fsck.*|e2fsck|resize2fs|tune2fs|mount.*|umount.*|pivot_root|switch_root|chroot|agetty|getty|login|sulogin|reset|chvt|openvt|deallocvt|loadkeys|setfont|kbd_mode|systemd-shutdown|systemd-sleep|systemd-initctl|systemd-cryptsetup|systemd-makefs|systemd-repart|systemd-growfs|systemd-integritysetup|systemd-veritysetup|systemd-hibernate-resume|systemd-reply-password|systemd-ask-password|systemd-sulogin-shell|userdel|groupdel|passwd|chpasswd|sysrq.*|lkrg.*|auditctl|rmmod|insmod)$'
PAT='buffer overflow detected|stack smashing detected|\*\*\* .* terminated|Assertion .* failed|Illegal instruction|illegal instruction|Segmentation fault|double free|free\(\): (invalid|double)|malloc\(\): |corrupted size|munmap_chunk\(\)|control protection|Bus error|Floating point exception|__chk_fail'
LOADPAT='symbol lookup error|version .GLIBC[^ ]* not found|version .[A-Za-z_0-9.]*. not found \(required|cannot open shared object|error while loading shared libraries|undefined symbol|cannot execute binary file|Exec format error'
H=$W/home

one() { # $1 = binary; prints TSV lines: bin opt rc flag
  b=$1; t=$(mktemp -p "$W")
  for opt in $OPTS; do
    case $opt in NOARG) a=();; FILE) a=(/etc/os-release);; *) a=("$opt");; esac
    ( cd "$H" && timeout -k 1 "$TMO" env -i PATH=/usr/bin:/usr/sbin HOME="$H" LC_ALL=C TERM=dumb "$b" "${a[@]}" </dev/null >"$t" 2>&1 ); rc=$?
    f=-
    case $rc in 132) f=SIGILL;; 134) f=SIGABRT;; 135) f=SIGBUS;; 136) f=SIGFPE;; 139) f=SIGSEGV;; 124|137) f=TIMEOUT;; esac
    if [ $rc -ne 0 ] && grep -aqE "$LOADPAT" "$t"; then f="$f+LOADFAIL"; fi
    if grep -aqE "$PAT" "$t"; then f="$f+MSG"; fi
    f=${f#-+}
    printf '%s\t%s\t%s\t%s\n' "$b" "$opt" "$rc" "$f"
    case $f in -|TIMEOUT) ;; *) n=$(echo "$b$opt" | tr '/ ' '__'); mkdir -p "$OUT/flagged"; { echo "# $b $opt rc=$rc $f"; head -c 3000 "$t"; } > "$OUT/flagged/$n.txt";; esac
  done
  # loader check: unresolved libraries
  if m=$(ldd "$b" 2>&1 </dev/null | grep -a 'not found'); then printf '%s\tldd\t0\tMISSING-LIB\n' "$b"; mkdir -p "$OUT/flagged"; echo "$m" > "$OUT/flagged/$(echo "$b" | tr '/' '_').ldd.txt"; fi
  rm -f "$t"
}
if [ "$1" = --one ]; then one "$2"; exit 0; fi

MODE=${1:-all}
mkdir -p "$OUT" "$W" "$H"; chmod 700 "$W"
log() { echo "[$(date +%T)] $*" | tee -a "$OUT/summary.txt"; }

enum_elf() { python3 -I - <<'PY'
import os, struct, sys
seen = set()
def is_exe(h, p, f):
    # ET_DYN is an executable when it has PT_INTERP, or DT_FLAGS_1 has DF_1_PIE (static-pie); ld.so itself is allowed
    if f.startswith('ld-') or f.startswith('ld.'): return True
    phoff = struct.unpack_from('<Q', h, 32)[0]; phentsize = struct.unpack_from('<H', h, 54)[0]; phnum = struct.unpack_from('<H', h, 56)[0]
    with open(p, 'rb') as fh:
        fh.seek(phoff); ph = fh.read(phentsize * phnum)
        for k in range(phnum):
            pt, fl, off, va, pa, fsz, msz, al = struct.unpack_from('<IIQQQQQQ', ph, k * phentsize)
            if pt == 3: return True
        for k in range(phnum):
            pt, fl, off, va, pa, fsz, msz, al = struct.unpack_from('<IIQQQQQQ', ph, k * phentsize)
            if pt == 2:
                fh.seek(off); d = fh.read(fsz)
                for q in range(0, len(d) - 15, 16):
                    tag, val = struct.unpack_from('<qQ', d, q)
                    if tag == 0: break
                    if tag == 0x6ffffffb and (val & 0x08000000): return True
    return False
skip_dirs = ('/usr/lib/modules', '/usr/lib/firmware', '/usr/lib/debug', '/usr/share', '/usr/lib/python', '/usr/lib/perl5', '/usr/lib/ruby', '/usr/lib/lua', '/usr/lib/node_modules', '/usr/lib/go')
for top in ('/usr/bin', '/usr/sbin', '/usr/lib', '/usr/libexec', '/usr/local/bin', '/usr/local/sbin'):
    for dp, dn, fn in os.walk(top):
        if dp.startswith(skip_dirs):
            dn[:] = []; continue
        for f in fn:
            p = os.path.join(dp, f)
            try:
                st = os.lstat(p)
                if not os.path.isfile(p) or os.path.islink(p) or not (st.st_mode & 0o111): continue
                if (st.st_dev, st.st_ino) in seen: continue
                with open(p, 'rb') as fh: h = fh.read(64)
                if h[:4] != b'\x7fELF' or h[4] != 2: continue
                et = struct.unpack_from('<H', h, 16)[0]
                if et not in (2, 3): continue
                if et == 3 and not is_exe(h, p, f): continue
                seen.add((st.st_dev, st.st_ino)); print(p)
            except OSError: pass
PY
}

if [ "$MODE" = all ] || [ "$MODE" = bins ]; then
  : > "$OUT/bins.tsv"; : > "$OUT/skipped.txt"; rm -rf "$OUT/flagged"
  log "enumerating ELF executables"
  enum_elf | sort > "$W/all.lst"
  while read -r p; do if [[ "$(basename "$p")" =~ $DENY ]]; then echo "$p" >> "$OUT/skipped.txt"; else echo "$p"; fi; done < "$W/all.lst" > "$W/run.lst"
  log "binaries: $(wc -l < "$W/all.lst") total, $(wc -l < "$OUT/skipped.txt") skipped (deny list), $(wc -l < "$W/run.lst") to run"
  export -f one; export OUT TMO H W LOADPAT PAT OPTS
  xargs -a "$W/run.lst" -P "$JOBS" -n1 bash -c 'one "$0"' > "$OUT/bins.tsv" 2>/dev/null
  awk -F'\t' '$4!="-"' "$OUT/bins.tsv" | sort > "$OUT/flagged.txt"
  log "bins done: $(awk -F'\t' '$2!="ldd"' "$OUT/bins.tsv" | wc -l) runs, rc distribution:"
  awk -F'\t' '$2!="ldd"{c[$3]++} END{for(k in c) printf "   rc=%s: %d\n",k,c[k]}' "$OUT/bins.tsv" | sort | tee -a "$OUT/summary.txt"
  log "flagged (excluding plain TIMEOUT): $(grep -vcP '\tTIMEOUT$' "$OUT/flagged.txt")   timeouts: $(grep -cP '\tTIMEOUT$' "$OUT/flagged.txt")"
fi

if [ "$MODE" = all ] || [ "$MODE" = services ]; then
  S=$OUT/services.txt; : > "$S"; T=$W/svc; rm -rf "$T"; mkdir -p "$T"; cd "$T" || exit 1
  t() { # t NAME CMD...   run, record PASS/FAIL/CRASH
    n=$1; shift; command -v "$1" >/dev/null 2>&1 || [ -x "$1" ] || { echo "SKIP  $n (no $1)" >> "$S"; return; }
    o=$(timeout -k 2 "${TT:-60}" "$@" 2>&1 </dev/null); rc=$?
    st=PASS; [ $rc -ne 0 ] && st=FAIL
    case $rc in 132|134|135|136|139) st=CRASH;; esac
    echo "$o" | grep -aqE "$PAT" && st=CRASH
    printf '%-6s %s (rc=%s)\n' "$st" "$n" "$rc" >> "$S"
    [ "$st" != PASS ] && { echo "$o" | head -c 1500 | sed 's/^/        | /'; echo; } >> "$S"
    return $rc
  }
  sh() { n=$1; shift; t "$n" bash -c "$*"; }
  echo "== services / libraries $(date -u +%FT%TZ)" >> "$S"
  t nmcli-general nmcli general status; t nmcli-dev nmcli dev; t nmcli-con nmcli con show
  t wpa_cli-h wpa_cli -h; t wpa_supplicant-v wpa_supplicant -v
  if command -v wpa_supplicant >/dev/null; then
    IF=$(ls /sys/class/net | grep -v '^lo$' | head -1); [ -n "$IF" ] || { ip link add dummy0 type dummy 2>/dev/null; IF=dummy0; }; ip link set "$IF" up 2>/dev/null
    printf 'ctrl_interface=/var/tmp/smoke-work/wpa-ctrl\nnetwork={\n ssid="smoke"\n key_mgmt=NONE\n}\n' > wpa.conf
    TT=6 t wpa_supplicant-wired-iface wpa_supplicant -c wpa.conf -i "$IF" -D wired -dd; ip link del dummy0 2>/dev/null
    # exit 124 (timeout while running) is the expected "alive" result
    sed -i 's/^FAIL   wpa_supplicant-wired-iface (rc=124)/PASS   wpa_supplicant-wired-iface (rc=124, ran until timeout)/' "$S"
  fi
  # LVM on loop
  if command -v lvm >/dev/null; then
    truncate -s 200M lvm.img; LD=$(losetup -f --show lvm.img 2>/dev/null)
    if [ -n "$LD" ]; then
      TT=90 t pvcreate pvcreate -ff -y "$LD"; TT=90 t vgcreate vgcreate smokevg "$LD"; TT=90 t lvcreate lvcreate -y -L 50M -n smokelv smokevg
      t pvs pvs; t vgs vgs; t lvs lvs; TT=90 t lvremove lvremove -f smokevg/smokelv; TT=90 t vgremove vgremove -f smokevg; TT=90 t pvremove pvremove -f "$LD"
      losetup -d "$LD"; else echo "SKIP  lvm (no loop device)" >> "$S"; fi
  else echo "SKIP  lvm (lvm2 is not in the image)" >> "$S"; fi
  # archives and compression
  head -c 3000000 /dev/urandom > blob; for d in 1 2 3 4 5 6 7 8 9; do cat /usr/bin/ls >> blob; done; sha256sum blob > blob.sum
  mkdir zt; cp blob zt/; echo hi > zt/a.txt
  sh zip-unzip 'zip -qr z.zip zt && mkdir zx && cd zx && { command -v unzip >/dev/null && unzip -q ../z.zip || bsdtar -xf ../z.zip; } && cmp zt/blob ../blob && python3 -I -c "import zipfile; zipfile.ZipFile(\"../z.zip\").testzip()"'
  for c in "xz -k" "zstd -q -k" "gzip -k" "bzip2 -k" "lz4 -q -k" "lzip -k" "brotli -k"; do set -- $c; command -v "$1" >/dev/null && sh "rt-$1" "rm -f b b.*; cp blob b; $c b && rm b && $1 -d b.* && cmp b blob"; done
  sh tar-xattr-acl 'mkdir -p ta && echo x > ta/f && setfattr -n user.smoke -v 1 ta/f && setfacl -m u:nobody:r ta/f && tar --xattrs --acls -cf ta.tar ta && mkdir tb && tar --xattrs --acls -xf ta.tar -C tb && getfattr -n user.smoke tb/ta/f && getfacl tb/ta/f | grep -q nobody'
  sh bsdtar 'bsdtar -cf b.tar zt && mkdir -p bx && bsdtar -xf b.tar -C bx && cmp bx/zt/blob blob'
  sh cpio 'find zt | cpio -o 2>/dev/null > c.cpio && mkdir -p cx && cd cx && cpio -id < ../c.cpio 2>/dev/null && cmp zt/blob ../blob'
  sh sqlite3 'sqlite3 :memory: "create table t(a); insert into t values (1),(2); select sum(a) from t;"'
  # gpg
  export GNUPGHOME=$T/gnupg; mkdir -m700 "$GNUPGHOME"
  sh gpg-genkey 'gpg --batch --pinentry-mode loopback --passphrase "" --quick-gen-key smoke@example.invalid default default never'
  sh gpg-sign-verify 'gpg --batch --pinentry-mode loopback --passphrase "" --detach-sign -o blob.sig blob && gpg --batch --verify blob.sig blob'
  sh gpg-enc-dec 'gpg --batch --pinentry-mode loopback --passphrase "" -r smoke@example.invalid --trust-model always -e -o blob.gpg blob && gpg --batch --pinentry-mode loopback --passphrase "" -d blob.gpg | cmp - blob'
  sh gpgsm-version 'gpgsm --version >/dev/null && gpg-agent --version >/dev/null && dirmngr --version >/dev/null'
  gpgconf --kill all 2>/dev/null; unset GNUPGHOME
  # pacman, openssl, ssh, curl, scripting languages
  sh pacman-Qkk-sample 'pacman -Qkk bash glibc coreutils zlib openssl pacman util-linux-selinux systemd-selinux 2>&1 | tail -n 25; true'
  TT=400 sh pacman-Qkk-all 'pacman -Qkk > pkk.txt 2>&1; echo "altered-files lines: $(grep -c "altered files" pkk.txt); non-zero: $(grep "altered files" pkk.txt | grep -vc " 0 altered")"; true'
  sh pacman-Dk 'pacman -Dk 2>&1 | head -30'
  t openssl-speed openssl speed -seconds 1 sha256
  t openssl-speed-aes openssl speed -seconds 1 -evp aes-256-gcm
  sh openssl-x509 'openssl req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -days 1 -subj /CN=smoke && openssl x509 -in c.pem -noout -subject && openssl verify -CAfile c.pem c.pem'
  sh openssl-ec 'openssl genpkey -algorithm ed25519 -out e.pem && openssl pkey -in e.pem -pubout | openssl pkey -pubin -noout -text >/dev/null'
  sh ssh-keygen 'for k in ed25519 rsa ecdsa; do ssh-keygen -q -t $k -N "" -f sk_$k && ssh-keygen -l -f sk_$k.pub || exit 1; done'
  sh sshd-config 'ssh-keygen -q -t ed25519 -N "" -f hk && /usr/bin/sshd -t -f /dev/null -h $PWD/hk'
  sh curl-file 'curl -sS file://$PWD/blob | cmp - blob && curl -sS --version | head -1'
  sh python-modules 'python3 -I -c "import ssl, sqlite3, ctypes, lzma, bz2, zlib, json, hashlib, gzip, zipfile, tarfile, socket, struct, decimal, asyncio, uuid, curses, readline, hmac, secrets; ssl.create_default_context(); sqlite3.connect(\":memory:\").execute(\"select 1\"); ctypes.CDLL(None); print(1)"'
  sh perl-modules 'perl -MDigest::SHA -MData::Dumper -MList::Util -MPOSIX -MSocket -MIO::Socket -e "print Digest::SHA::sha256_hex(q(a)),qq(\n)"'
  sh coreutils-mix 'sort blob | wc -c; sha512sum blob; base64 blob | base64 -d | cmp - blob; find / -xdev -maxdepth 2 | wc -l; grep -c . /etc/passwd; sed s/a/b/ /etc/passwd >/dev/null; awk "BEGIN{print 1}"; diff -q blob blob'
  sh bash-zsh 'bash -c "echo \${BASH_VERSION}"; command -v zsh >/dev/null && zsh -c "print \$ZSH_VERSION"; true'
  sh ldconfig 'ldconfig -p | wc -l; ld.so --version | head -1 2>/dev/null || /usr/lib/ld-linux-x86-64.so.2 --version | head -1'
  sh glibc-iconv-locale 'echo aaa | iconv -f utf8 -t utf16 | iconv -f utf16 -t utf8; locale -a | head -3; localedef --list-archive 2>&1 | head -1; getent passwd root'
  sh glib-fc 'command -v fc-list >/dev/null && fc-list | wc -l; command -v gio >/dev/null && gio version; command -v glib-compile-schemas >/dev/null && glib-compile-schemas --version; true'
  sh xml-json 'echo "<a><b>1</b></a>" | xmllint --xpath "//b/text()" - ; echo "{\"a\":1}" | jq .a; true'
  sh selinux-tools 'command -v getenforce >/dev/null && getenforce; command -v sestatus >/dev/null && sestatus | head -3; command -v semodule >/dev/null && semodule -l | wc -l; true'
  sh systemd-tools 'systemctl --failed --no-legend; systemd-analyze verify /usr/lib/systemd/system/multi-user.target 2>&1 | head -3; busctl --no-pager list | head -3; journalctl --verify 2>&1 | tail -2; udevadm info /dev/null | head -2; systemd-detect-virt; true'
  sh kernel-modules-tools 'kmod --version; depmod -n 2>&1 | head -1; lsmod | head -2'
  # assorted real work with common tools (each is skipped when the command is absent)
  g() { n=$1; c=$2; shift 2; command -v "$c" >/dev/null 2>&1 || { echo "SKIP  $n (no $c)" >> "$S"; return; }; sh "$n" "$@"; }
  g nano nano 'nano --version | head -1'
  g less less 'echo hi | less -F -R'
  g vim vim 'vim --version | head -1; vim -es -u NONE -c "call writefile([1+1], \"v.out\")" -c q; cat v.out'
  g git git 'git init -q g && cd g && git config user.email a@b.c && git config user.name n && echo x > f && git add f && git commit -qm m && git log --oneline | wc -l && git gc -q'
  g rsync rsync 'rsync -a zt/ rs/ && cmp rs/blob zt/blob'
  g tmux tmux 'tmux -V && tmux -L smk new-session -d "sleep 1" && tmux -L smk list-sessions; tmux -L smk kill-server; true'
  g ip ip 'ip -br a; ip route; ip -6 route | head -3'
  g ss ss 'ss -tulpn | head -5'
  g lsblk lsblk 'lsblk | head -3; findmnt | head -3; lspci 2>&1 | head -1; lsusb 2>&1 | head -1; true'
  g strace strace 'strace -f -c -o /dev/null true && strace -o /dev/null ls /'
  g man man 'man -w ls | head -1; man ls 2>/dev/null | head -3 | wc -l'
  g bc bc 'echo "2^64" | bc'
  g nft nft 'nft list ruleset | head -5'
  g selinux2 restorecon 'restorecon -n -v /etc/passwd; semanage login -l | head -3; seinfo -t 2>/dev/null | head -1; true'
  g loginctl loginctl 'loginctl list-sessions --no-pager | head -3'
  g podman podman 'podman --version; podman info --format "{{.Host.Arch}} {{.Store.GraphDriverName}}" 2>&1 | tail -2'
  g virsh virsh 'virsh --version; true'
  g fc-cache fc-cache 'fc-cache -s -v 2>&1 | tail -2'
  g mime update-mime-database 'mkdir -p mm && update-mime-database mm 2>&1 | tail -1; true'
  g pixbuf gdk-pixbuf-query-loaders 'gdk-pixbuf-query-loaders | head -3'
  g gtkim gtk-query-immodules-3.0 'gtk-query-immodules-3.0 | head -3'
  g rsvg rsvg-convert 'printf "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"20\" height=\"20\"><rect width=\"10\" height=\"10\" fill=\"red\"/></svg>" > t.svg && rsvg-convert t.svg -o t.png && file t.png 2>/dev/null; test -s t.png'
  g magick magick 'magick -size 20x20 xc:red t.png && magick identify t.png'
  g pdf pdftotext 'pdftotext -v 2>&1 | head -1'
  g ffmpeg ffmpeg 'ffmpeg -hide_banner -f lavfi -i testsrc=d=1:s=64x64 -f null - 2>&1 | tail -2'
  g sox sox 'sox -n -r 8000 t.wav synth 0.2 sine 440 && soxi t.wav | head -2'
  g lua lua 'lua -e "print(1+1)"'
  g ruby ruby 'ruby -e "require %q(digest); puts Digest::SHA256.hexdigest(%q(a))"'
  g node node 'node -e "console.log(require(\"crypto\").createHash(\"sha256\").update(\"a\").digest(\"hex\"))"'
  g gcc gcc 'printf "#include <stdio.h>\n#include <string.h>\nint main(int c,char**v){char b[8];strncpy(b,v[0],7);b[7]=0;puts(b);return 0;}" > h.c && gcc -O2 -D_FORTIFY_SOURCE=3 -fcf-protection h.c -o h && readelf -h h | head -3; ldd h | head -2; mkdir -p xt && mount -t tmpfs -o exec,mode=1777 tmpfs xt && cp h xt/h && { ./xt/h || echo "(run from tmpfs refused: rc=$? - exec policy of the test kernel)"; }; umount xt; true'
  g python-extra python3 'for m in numpy scipy gi dbus cairo PIL yaml lxml cryptography requests urllib3 psutil markupsafe jinja2 setuptools pip; do python3 -I -c "import $m" 2>&1 | grep -q ModuleNotFoundError && echo "absent: $m" || python3 -I -c "import $m" || exit 1; done'
  # networking tools with real data (iproute2, ethtool, tcpdump ...)
  g ip-more ip 'ip -s link; ip addr show; ip neigh; ip rule; ip maddr; ip -d link | head -20; ip route show table all | head; ip -4 -o addr; ip netns list; ip netns list-id; ip tuntap show; ip -s -s link show lo; ip addr add 10.99.0.1/24 dev lo && ip addr del 10.99.0.1/24 dev lo'
  g ss-more ss 'ss -tulpn; ss -s; ss -x; ss -aeimp | head -30; ss -ltn "sport = :22"; ss -4 state established; ss -ntlp -O; ss -f inet6 -a | head -3'
  g tc tc 'tc -s qdisc show; tc filter show dev lo; tc class show dev lo; tc qdisc add dev lo root netem delay 1ms && tc qdisc del dev lo root'
  g bridge bridge 'bridge link; bridge fdb | head -3; bridge vlan | head -3; true'
  g nstat nstat 'nstat -a | head -3; ifstat -a 1 1 2>&1 | head -4; lnstat -c1 2>&1 | head -3; rtacct 2>&1 | head -2; true'
  g ethtool ethtool 'IF=$(ls /sys/class/net | grep -v "^lo$" | head -1); ethtool -i $IF; ethtool $IF | head -5; ethtool -S $IF | head -3; true'
  g ping ping 'ping -c1 -W1 127.0.0.1'
  g tcpdump tcpdump 'tcpdump -D; (tcpdump -n -i lo -c 2 icmp & sleep 1; ping -c2 -W1 127.0.0.1 >/dev/null; wait) 2>&1 | tail -3'
  g dig dig 'dig -v; dig +short +time=1 +tries=1 localhost @127.0.0.1 | head -2; true'
  # process / system tools (procps, util-linux, shadow, audit, selinux, systemd)
  g procps ps 'ps aux | head -3; ps -eo pid,comm,label | head -3; top -b -n1 | head -5; free -m; vmstat 1 2; w; pgrep -a systemd | head -2; pstree | head -3; uptime; slabtop -o 2>/dev/null | head -3; true'
  g lsof lsof 'lsof -p $$ | head -3; lsof -i -P -n | head -3; true'
  g util-linux lscpu 'lscpu | head -3; lsipc | head -3; lsmem | head -3; lslocks | head -2; lsns | head -3; blkid | head -2; mountpoint /; getent group wheel; hexdump -C /etc/hostname | head -2; column -t /etc/fstab | head -2; rev /etc/hostname; script -qc true /dev/null; setpriv --version; taskset -p $$; ionice -p $$; chrt -p $$; flock --version | head -1; uuidgen; whereis ls; true'
  g systemd-more hostnamectl 'hostnamectl; timedatectl | head -3; localectl | head -3; resolvectl status 2>&1 | head -3; systemd-analyze blame | head -3; systemd-analyze security --no-pager 2>&1 | head -3; busctl tree org.freedesktop.DBus | head -3; systemd-cgls --no-pager | head -3; systemd-cgtop -n1 -b 2>&1 | head -3; systemd-run --wait --collect --pipe true; journalctl -b --no-pager -n 3; journalctl --disk-usage; loginctl show-session 1 2>&1 | head -2; true'
  g audit auditctl 'auditctl -s; aureport --summary 2>&1 | head -3; ausearch -m USER_LOGIN 2>&1 | head -2; true'
  g selinux3 getsebool 'getsebool -a | head -3; semanage fcontext -l | head -3; semanage boolean -l | head -2; semodule -l | head -3; ls -lZ /etc/passwd; id -Z; ps -eZ | head -2; matchpathcon /etc/passwd; audit2allow -h >/dev/null 2>&1; seinfo --stats 2>&1 | head -3; true'
  g shadow useradd 'useradd -m smkuser && passwd -S smkuser && chage -l smkuser | head -2 && usermod -aG wheel smkuser && id smkuser && groupadd smkg && groupmod -n smkg2 smkg && groupdel smkg2 && userdel -r smkuser; pwck -r | head -2; grpck -r | head -2; lastlog | head -2; getent shadow root | cut -c1-5'
  g sudo sudo 'visudo -c; sudo -V | head -1; sudo -n -u nobody true 2>&1 | head -1; true'
  g pam su 'su --version | head -1; su -c true nobody 2>&1 | head -1; true'
  g logrotate logrotate 'logrotate -d /etc/logrotate.conf 2>&1 | tail -3'
  g crontab crontab 'crontab -l 2>&1 | head -1; true'
  g aide aide 'aide --version; true'
  g suricata suricata 'suricata --build-info | head -3; suricata -T -c /etc/suricata/suricata.yaml 2>&1 | tail -2; true'
  g chronyc chronyc 'chronyc tracking 2>&1 | head -3; chronyc sources 2>&1 | head -3; true'
  g dbus dbus-send 'dbus-send --system --print-reply --dest=org.freedesktop.DBus /org/freedesktop/DBus org.freedesktop.DBus.ListNames | head -3; busctl --system status | head -3'
  g pzstd pzstd 'cp blob pz && pzstd -q -k pz && rm pz && pzstd -q -d pz.zst && cmp pz blob'
  g glib-gio gdbus 'gdbus introspect --system --dest org.freedesktop.DBus --object-path / | head -3; gsettings list-schemas | head -2; true'
  # synthetic crash (SIGSEGV of a throw-away bash): must show up in coredumpctl; EXPECTED, not a finding
  ( timeout 5 bash -c 'kill -SEGV $$' ) >/dev/null 2>&1; echo "INFO   coredump-synthetic: deliberate SIGSEGV of a throw-away bash sent (expect one bash entry in coredumpctl)" >> "$S"
  cd /; rm -rf "$T"
  log "services: $(grep -c '^PASS' "$S") PASS, $(grep -c '^FAIL' "$S") FAIL, $(grep -c '^CRASH' "$S") CRASH, $(grep -c '^SKIP' "$S") SKIP"
fi

if [ "$MODE" = all ] || [ "$MODE" = post ]; then
  P=$OUT/post.txt; : > "$P"
  { echo "== core_pattern: $(cat /proc/sys/kernel/core_pattern) ulimit -c: $(ulimit -c) suid_dumpable: $(cat /proc/sys/fs/suid_dumpable)"; echo "== coredumpctl list"; coredumpctl list --no-pager 2>&1 | tail -80
    echo "== journal grep"; journalctl -b --no-pager 2>/dev/null | grep -Ei 'buffer overflow|stack smashing|segfault|general protection|traps:|illegal instruction|control protection' | head -80
    echo "== kernel ring"; dmesg 2>/dev/null | grep -Ei 'segfault|general protection|traps:|illegal instruction|control protection|lkrg' | head -40
    echo "== failed units"; systemctl --failed --no-legend
    echo "== hardarch-* units"; for u in $(systemctl list-units --all --plain --no-legend 'hardarch-*' | awk '{print $1}'); do printf '%-40s %s\n' "$u" "$(systemctl is-active "$u")"; done
    echo "== journal errors of this boot (priority err and worse, last 60)"; journalctl -b -p err --no-pager 2>/dev/null | tail -60 | cut -c1-240
    for u in $(systemctl list-units --all --plain --no-legend 'hardarch-*' | awk '$3=="failed"{print $1}'); do echo "== journal of failed $u"; journalctl -u "$u" -b --no-pager -n 15 | cut -c1-240; done
    echo "== left-over processes of this run"; ps -eo pid,comm,args --no-headers | grep -E 'smoke-work' | grep -v grep | head
  } >> "$P" 2>&1
  log "post: $(wc -l < "$P") lines in $P"
fi
log "smoke run finished ($MODE)"
