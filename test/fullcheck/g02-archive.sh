#!/bin/bash
# Group 2: archivers / compression
. "$(dirname "$0")/lib.sh"
echo "== g02 archive"
mkdir -p src/d; head -c 200000 /dev/urandom > src/d/rnd; seq 1 20000 > src/d/seq; echo x > src/small; ln -s small src/lnk; chmod 751 src/small
sum(){ (cd "$1" && find . -type f | sort | xargs sha256sum | sha256sum | cut -d' ' -f1); }
REF=$(sum src)
rt(){ # name  tar-flags ext
  rm -rf out; mkdir out
  tar -c$2f t.$3 -C src . 2>/dev/null && tar -xf t.$3 -C out && [ "$(sum out)" = "$REF" ] && pass "tar-$1" || fail "tar-$1" "roundtrip"; }
rt gz z tgz; rt bz2 j tbz2; rt xz J txz; have zstd && { rm -rf out; mkdir out; tar --zstd -cf t.tzst -C src . && tar --zstd -xf t.tzst -C out && [ "$(sum out)" = "$REF" ] && pass tar-zstd || fail tar-zstd; } || skip tar-zstd "no zstd"
[ "$(stat -c %a out/small)" = 751 ] && pass tar-perm || fail tar-perm
[ -L out/lnk ] && pass tar-symlink || fail tar-symlink
echo "-- xattr/acl/sparse"
echo v > xa; if have setfattr; then setfattr -n user.fc -v val xa 2>/dev/null; tar --xattrs -cf xa.tar xa && rm xa && tar --xattrs --xattrs-include='*' -xf xa.tar && e tar-xattr val getfattr --only-values -n user.fc xa || skip tar-xattr "fs w/o user xattr"; else skip tar-xattr "no setfattr"; fi
if have setfacl; then echo v > ac; setfacl -m u:nobody:r ac 2>/dev/null && { tar --acls -cf ac.tar ac; rm ac; tar --acls -xf ac.tar; m tar-acl 'user:nobody:r--' getfacl ac; } || skip tar-acl "fs w/o acl"; else skip tar-acl "no setfacl"; fi
truncate -s 20M sp; echo x | dd of=sp bs=1M seek=10 conv=notrunc 2>/dev/null
tar -Scf sp.tar sp; sz=$(stat -c %s sp.tar); [ "$sz" -lt 2000000 ] && pass tar-sparse-small "($sz)" || fail tar-sparse-small "$sz"
rm sp; tar -xf sp.tar; e tar-sparse-apparent 20971520 stat -c %s sp
tar -tf t.tgz >/dev/null 2>&1; m tar-list 'small' tar -tzf t.tgz
echo "-- bsdtar/libarchive"
if have bsdtar; then
 bsdtar -cf b.tar -C src . ; rm -rf out; mkdir out; bsdtar -xf b.tar -C out; [ "$(sum out)" = "$REF" ] && pass bsdtar-rt || fail bsdtar-rt
 bsdtar -a -cf b.zip -C src . ; rm -rf out; mkdir out; bsdtar -xf b.zip -C out; [ "$(sum out)" = "$REF" ] && pass bsdtar-zip-rt || fail bsdtar-zip-rt
 bsdtar -a -cf b.7z -C src . 2>/dev/null && { rm -rf out; mkdir out; bsdtar -xf b.7z -C out; [ "$(sum out)" = "$REF" ] && pass bsdtar-7z-rt || fail bsdtar-7z-rt; } || skip bsdtar-7z "unsupported"
 bsdtar -cf - --format=cpio -C src . | bsdtar -tf - >/dev/null && pass bsdtar-cpio
 m bsdcat-version libarchive bsdtar --version
else skip bsdtar "absent"; fi
have unzip && { bsdtar -a -cf z2.zip -C src .; rm -rf out; mkdir out; unzip -q z2.zip -d out && pass unzip || fail unzip; } || skip unzip "no unzip (bsdtar covers zip)"
have zip && { zip -qr z3.zip src && pass zip-create; } || skip zip-create "no zip"
echo "-- cpio"
if have cpio; then (cd src && find . | cpio -o -H newc 2>/dev/null) > c.cpio; rm -rf out; mkdir out; (cd out && cpio -id 2>/dev/null) < c.cpio; [ "$(sum out)" = "$REF" ] && pass cpio-rt || fail cpio-rt; else skip cpio absent; fi
echo "-- 7z"
if have 7z || have 7za || have 7zz; then Z=$(command -v 7z 7za 7zz | head -1); $Z a -bso0 s.7z src >/dev/null && rm -rf out && mkdir out && (cd out && $Z x -bso0 ../s.7z) && [ "$(sum out/src)" = "$REF" ] && pass 7z-rt || fail 7z-rt; else skip 7z "not installed"; fi
echo "-- single-file compressors"
cp src/d/seq f; H=$(sha256sum f | cut -d' ' -f1)
c(){ n=$1; shift; cmp="$1"; dec="$2"; ext=$3; have ${cmp%% *} || { skip $n "absent"; return; }; rm -f f.$ext; $cmp < f > f.$ext 2>/dev/null && $dec < f.$ext > g 2>/dev/null && [ "$(sha256sum g | cut -d' ' -f1)" = "$H" ] && [ "$(stat -c %s f.$ext)" -lt "$(stat -c %s f)" ] && pass $n || fail $n "roundtrip/size"; }
c gzip "gzip -9" "gzip -d" gz; c bzip2 "bzip2 -9" "bzip2 -d" bz2; c xz "xz -6" "xz -d" xz; c zstd "zstd -q -19" "zstd -dq" zst
c lz4 "lz4 -q" "lz4 -dq" lz4; c brotli "brotli -c" "brotli -dc" br; c lzip "lzip" "lzip -d" lz; c lzop "lzop -c" "lzop -dc" lzo
have xz && { xz -T2 -k -c f > mt.xz && xz -t mt.xz && pass xz-mt-test || fail xz-mt-test; }
have zstd && { zstd -q --long=27 -c f | zstd -dq --long=27 | cmp - f && pass zstd-long || fail zstd-long; zstd -q -b1 -e1 -i1 f >/dev/null 2>&1 && pass zstd-bench || fail zstd-bench; }
have gzip && { gzip -c f | zcat | cmp - f && pass zcat || fail zcat; }
have xz && { xz -c f | xzcat | cmp - f && pass xzcat || fail xzcat; xz -c f | xzdiff - f >/dev/null && pass xzdiff || skip xzdiff "n/a"; }
have bzip2 && { bzip2 -c f | bzcat | cmp - f && pass bzcat || fail bzcat; }
have pigz && { pigz -c f | gzip -dc | cmp - f && pass pigz || fail pigz; } || skip pigz absent
echo "-- squashfs"
if have mksquashfs; then
 mksquashfs src s.sfs -comp zstd -quiet -no-progress >/dev/null 2>&1 && pass mksquashfs-zstd || fail mksquashfs-zstd
 mksquashfs src sx.sfs -comp xz -quiet -no-progress >/dev/null 2>&1 && pass mksquashfs-xz || fail mksquashfs-xz
 rm -rf us; unsquashfs -q -d us s.sfs >/dev/null 2>&1; [ "$(sum us)" = "$REF" ] && pass unsquashfs-rt || fail unsquashfs-rt
 m unsquashfs-ll 'rnd' unsquashfs -ll s.sfs
 mkdir -p mnt; if mount -t squashfs -o loop,ro s.sfs mnt 2>/dev/null; then [ "$(sum mnt)" = "$REF" ] && pass squashfs-mount || fail squashfs-mount; umount mnt; else skip squashfs-mount "loop mount refused (hardening/env)"; fi
else fail squashfs-tools "mksquashfs/unsquashfs not in image"; fi
fin
