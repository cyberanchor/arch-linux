#!/bin/bash
# Group 1: coreutils/findutils/grep/sed/gawk/diffutils/patch/file
. "$(dirname "$0")/lib.sh"
echo "== g01 core"
echo hello > a; t touch-cp cp a b; e cat-b hello cat b
t mv mv b c; [ ! -e b ] && pass mv-gone || fail mv-gone
t ln-s ln -s a sl; e readlink-sl a readlink sl; t ln-h ln a hl; e stat-nlink 2 stat -c %h a
chmod 640 a; e chmod-640 640 stat -c %a a
t chmod-sym chmod u+x,g-r a; e chmod-sym-res 700 stat -c %a a
t chown-self chown "$(id -u):$(id -g)" a
touch -d '2020-02-29 12:34:56 UTC' ts; e touch-d 1582979696 stat -c %Y ts
e date-math 2021-03-01 date -u -d '2020-02-29 + 1 year' +%F
e date-epoch '2001-09-09 01:46:40' date -u -d @1000000000 '+%F %T'
dd if=/dev/zero of=z bs=1k count=64 2>/dev/null; e dd-size 65536 stat -c %s z
e dd-skip 3 sh -c 'printf abcdef | dd bs=1 skip=3 2>/dev/null | wc -c'
seq 1 10 > n; t split split -l 3 n pre_; e split-count 4 sh -c 'ls pre_* | wc -l'
t csplit csplit -s -f cs n 5; e csplit-first 4 sh -c 'wc -l < cs00'
printf '3\n1\n2\n2\n' > u; e sort-u 1,2,3 sh -c 'sort -u u | paste -sd,'
printf '10\n9\n100\n' > nn; e sort-n 9,10,100 sh -c 'sort -n nn | paste -sd,'
printf 'a 3\nb 1\nc 2\n' > kk; e sort-k b,c,a sh -c 'sort -k2n kk | cut -d" " -f1 | paste -sd,'
e uniq-c '2 x' sh -c 'printf "x\nx\ny\n" | uniq -c | head -1 | sed "s/^ *//"'
e cut-f b sh -c 'echo a:b:c | cut -d: -f2'
printf '1\n2\n' > p1; printf 'a\nb\n' > p2; e paste 1,a sh -c 'paste -d, p1 p2 | head -1'
printf '1 x\n2 y\n' > j1; printf '1 p\n2 q\n' > j2; e join '2 y q' sh -c 'join j1 j2 | tail -1'
e tr ABC sh -c 'echo abc | tr a-z A-Z'
e wc '3 6 12' sh -c 'printf "a b\nc d\ne f\n" | wc | tr -s " " | sed "s/^ //"'
e head-n3 3 sh -c 'seq 10 | head -n3 | tail -1'
e tail-n2 10 sh -c 'seq 10 | tail -n1'
( : > f.log; (sleep 1; echo line1 >> f.log) & timeout 3 tail -f f.log > tf.out; true ); grep -q line1 tf.out && pass tail-f || fail tail-f "no line"
echo tee | tee t1 t2 >/dev/null; e tee-t2 tee cat t2
e basename x.txt basename /a/b/x.txt; e basename-suf x basename /a/b/x.txt .txt; e dirname /a/b dirname /a/b/x.txt
mkdir -p rp/d; ln -s d rp/l; e realpath "$PWD/rp/d" realpath rp/l
e readlink-f "$PWD/rp/d" readlink -f rp/l
mt=$(mktemp); [ -f "$mt" ] && pass mktemp || fail mktemp; rm -f "$mt"; md=$(mktemp -d) && [ -d "$md" ] && pass mktemp-d || fail mktemp-d; rmdir "$md"
t install install -D -m 750 a inst/dir/a; e install-mode 750 stat -c %a inst/dir/a
head -c 4096 /dev/urandom > sh1; t shred shred -u -z -n 1 sh1; [ ! -e sh1 ] && pass shred-removed || fail shred-removed
m df-root '^/' df --output=source / ; t du du -sh .; e du-apparent 65536 sh -c 'du -b z | cut -f1'
e seq-step '1 3 5' sh -c 'seq 1 2 5 | paste -sd" "'
e factor '360: 2 2 2 3 3 5' factor 360
printf abc > h; e sha1 a9993e364706816aba3e25717850c26c9cd0d89d sh -c 'sha1sum h | cut -d" " -f1'
e sha256 ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad sh -c 'sha256sum h | cut -d" " -f1'
e sha512 ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f sh -c 'sha512sum h | cut -d" " -f1'
e md5 900150983cd24fb0d6963f7d28e17f72 sh -c 'md5sum h | cut -d" " -f1'
e b2sum-len 128 sh -c 'b2sum h | cut -d" " -f1 | tr -d "\n" | wc -c'
sha256sum h > h.sum; t sha256-check sha256sum -c h.sum
e base64 YWJj sh -c 'base64 h'; e base64-d abc sh -c 'echo YWJj | base64 -d'
e numfmt 1.5M numfmt --to=si 1500000; e numfmt-iec 1.0K numfmt --to=iec 1024
nf timeout-kills timeout 1 sleep 5; e timeout-rc 124 sh -c 'timeout 1 sleep 5; echo $?'
nohup sleep 1 >/dev/null 2>&1; pass nohup
e env-var yes env FCV=yes sh -c 'echo $FCV'
e printf '007 3.14 x' printf '%03d %.2f %s' 7 3.14159 x
t test-f test -f a; t test-d test -d rp; nf test-neg test -e nonexist
m uname-k hardened uname -r
e id-u "$(id -u)" id -u; t whoami whoami; t hostname hostname; t stty-size sh -c 'stty size </dev/null || true'
echo "--- findutils"
mkdir -p ft/sub; touch ft/a.txt ft/sub/b.txt ft/sub/c.log; chmod 644 ft/sub/b.txt ft/sub/c.log; chmod 600 ft/a.txt
e find-name 2 sh -c 'find ft -name "*.txt" | wc -l'
e find-exec 2 sh -c 'find ft -name "*.txt" -exec echo {} \; | wc -l'
e find-perm ft/a.txt find ft -perm 600 -type f
touch -d '2000-01-01' ft/old; touch ft/sub/new; e find-newer ft/sub/new sh -c 'find ft -newer ft/old -name new'
e find-xdev 1 sh -c 'find /proc -xdev -maxdepth 0 | wc -l'
e find-print0-xargs 2 sh -c 'find ft -name "*.txt" -print0 | xargs -0 -n1 echo | wc -l'
e xargs-I 'x-a x-b' sh -c 'printf "a\nb\n" | xargs -I{} echo x-{} | paste -sd" "'
echo "--- grep/sed/awk"
printf 'foo1\nbar22\nbaz\n' > g; e grep-E 'bar22' grep -E 'bar[0-9]+' g
e grep-P '22' grep -oP '(?<=bar)\d+' g
e grep-c 2 grep -c ba g; e grep-v 1 sh -c 'grep -v ba g | wc -l' ; e grep-i foo1 grep -i FOO1 g
mkdir -p gr/x; echo needle > gr/x/f; e grep-r 'gr/x/f:needle' grep -r needle gr
e sed-s 'heLLo' sh -c 'echo hello | sed "s/l/L/g;s/L/l/;"| sed s/hel/heL/ | sed s/Llo/LLo/' 
cp g gi; t sed-i sed -i 's/foo/FOO/' gi; e sed-i-res FOO1 head -1 gi
e sed-E 'b-22' sh -c 'echo bar22 | sed -E "s/(b)ar([0-9]+)/\1-\2/"'
e sed-d 2 sh -c 'sed "/foo/d" g | wc -l'
e awk-sum 55 sh -c 'seq 10 | awk "{s+=\$1} END{print s}"'
e awk-field b sh -c 'echo "a b c" | awk "{print \$2}"'
e awk-F 'c' sh -c 'echo "a:b:c" | awk -F: "{print \$NF}"'
cat > prog.awk <<'A'
BEGIN{n=0} /^b/{n++; w[n]=$0} END{print n, w[1]}
A
e awk-script '2 bar22' awk -f prog.awk g
echo "--- diff/patch/cmp"
printf 'l1\nl2\nl3\n' > o1; printf 'l1\nL2\nl3\nl4\n' > o2
diff -u o1 o2 > p.diff; e diff-rc 1 sh -c 'diff -u o1 o2 >/dev/null; echo $?'
cp o1 pt; t patch-apply patch pt p.diff; t patch-same cmp pt o2
t patch-rev patch -R pt p.diff; t patch-rev-same cmp pt o1
e cmp-diff 1 sh -c 'cmp -s o1 o2; echo $?'; e diff-ident 0 sh -c 'diff -q o1 o1; echo $?'
e diff3-rc 0 sh -c 'diff3 -m o1 o1 o1 >/dev/null; echo $?'; t sdiff sh -c 'sdiff o1 o2 >/dev/null; [ $? -le 1 ]'
echo "--- file/which"
m file-text 'ASCII text' file a; m file-elf 'ELF 64-bit' file /usr/bin/ls; m file-dir directory file rp
m file-sl 'symbolic link' file sl; gzip -c a > a.gz; m file-gz gzip file a.gz
printf "\x89PNG\r\n\x1a\n\0\0\0\rIHDR\0\0\0\1\0\0\0\1\10\2\0\0\0\220wS\336" > p.png; m file-png-mime image/png file -b --mime-type p.png
t which which ls; e which-path /usr/bin/ls which ls
t realpath-ls realpath /usr/bin/ls
fin
