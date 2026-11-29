#!/bin/bash
# Build valid seed files for every fuzz target (guest, unprivileged user). usage: mkseeds.sh DIR
S=${1:-$HOME/seeds}; rm -rf "$S"; mkdir -p "$S"/{xz,zst,gz,bz2,lz4,br,arch,sq,img,font,xml,html,json,der,pgp,ssh,sshpriv,db,elf,jrn,pkg,mix,wav}
cd "$S"
w() { echo "[seed] $*"; }
# sample payloads: text + binary
head -c 12000 /usr/bin/xz > pay.bin; ls -R /usr/share/licenses 2>/dev/null | head -c 6000 > pay.txt
cat /usr/share/licenses/*/LICENSE* 2>/dev/null | head -c 20000 >> pay.txt
python3 -I -c "
import random;r=random.Random(7);open('pay.rnd','wb').write(bytes(r.getrandbits(8) for _ in range(4000)))"
cat pay.txt pay.bin pay.rnd > pay.all
for f in pay.txt pay.bin pay.all; do
  xz -k -c $f > xz/$f.xz; xz -k -c -9e $f > xz/$f.9e.xz; xz --check=sha256 --lzma2=preset=1,dict=64KiB -c $f > xz/$f.sha.xz; xz --format=lzma -c $f > xz/$f.lzma
  zstd -q -c $f > zst/$f.zst; zstd -q -19 -c --long=20 $f > zst/$f.19.zst; zstd -q -c --no-check $f > zst/$f.nc.zst
  gzip -c $f > gz/$f.gz; gzip -9 -c $f > gz/$f.9.gz
  bzip2 -c $f > bz2/$f.bz2; lz4 -q -c $f > lz4/$f.lz4; lz4 -q -9 -c $f > lz4/$f.9.lz4; brotli -c $f > br/$f.br 2>/dev/null || true
done
zstd -q --train pay.* -o dict.zst 2>/dev/null || true
# archives
mkdir -p t && cp pay.txt pay.bin t/ && ln -s pay.txt t/lnk && mkdir t/sub && echo hi > t/sub/x
for fmt in ustar pax gnutar v7tar cpio newc odc zip 7zip ar shar mtree; do bsdtar -cf arch/a.$fmt --format $fmt t 2>/dev/null || rm -f arch/a.$fmt; done
bsdtar -czf arch/a.tgz t; bsdtar -cJf arch/a.txz t; bsdtar --zstd -cf arch/a.tzst t 2>/dev/null; bsdtar -cjf arch/a.tbz t
tar -cf arch/g.tar --format=gnu t; tar -cf arch/g2.tar --format=posix --sparse t
mksquashfs t sq/a.sqfs -quiet -noappend 2>/dev/null >/dev/null; mksquashfs t sq/b.sqfs -quiet -noappend -comp xz 2>/dev/null >/dev/null; mksquashfs t sq/c.sqfs -quiet -noappend -comp zstd 2>/dev/null >/dev/null
# images (Pillow)
python3 -I - <<'PY'
from PIL import Image, ImageDraw
import random
r = random.Random(3)
im = Image.new("RGB", (64, 48)); d = ImageDraw.Draw(im)
for i in range(40): x=sorted((r.randrange(64), r.randrange(64))); y=sorted((r.randrange(48), r.randrange(48))); d.rectangle([x[0], y[0], x[1], y[1]], fill=(r.randrange(256), r.randrange(256), r.randrange(256)))
for ext, kw in (("png", {}), ("jpg", {"quality": 60}), ("webp", {}), ("tif", {}), ("gif", {}), ("bmp", {}), ("ico", {}), ("ppm", {}), ("jpg", {"progressive": True, "quality": 40})):
    n = "img/s%d.%s" % (r.randrange(10**4), ext)
    try: (im.convert("P") if ext == "gif" else im).save(n, **kw)
    except Exception as e: print("img fail", ext, e)
im.convert("RGBA").save("img/rgba.png"); im.convert("L").save("img/l.png", optimize=True); im.save("img/lossless.webp", lossless=True)
im.save("img/lzw.tif", compression="tiff_lzw"); im.save("img/deflate.tif", compression="tiff_adobe_deflate"); im.save("img/jpg.tif", compression="jpeg")
PY
cat > img/a.svg <<'X'
<?xml version="1.0"?><svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" width="64" height="48" viewBox="0 0 64 48"><defs><linearGradient id="g"><stop offset="0" stop-color="red"/><stop offset="1" stop-color="blue"/></linearGradient><filter id="f"><feGaussianBlur stdDeviation="1"/></filter><clipPath id="c"><circle cx="20" cy="20" r="15"/></clipPath></defs><rect width="64" height="48" fill="url(#g)" filter="url(#f)"/><g clip-path="url(#c)"><path d="M0 0 L64 48 M10 10 C 20 0, 40 40, 60 10 Z" stroke="black" fill="none"/></g><text x="2" y="40" font-size="10">Hi</text><use xlink:href="#c" x="3"/></svg>
X
find /usr/share/icons -name '*.svg' -size -6k 2>/dev/null | head -6 | while read f; do cp "$f" img/ic-$(basename $f); done
# fonts
find /usr/share/fonts -type f \( -name '*.ttf' -o -name '*.otf' -o -name '*.pcf*' -o -name '*.pfb' -o -name '*.woff*' \) -size -400k 2>/dev/null | head -4 | while read f; do cp "$f" font/; done
# xml / html / json
cat > xml/a.xml <<'X'
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE r [<!ENTITY e "ent"><!ELEMENT r ANY>]><r xmlns:x="urn:x" a="1"><x:c b="&e;">text &amp; <![CDATA[cd]]></x:c><!-- c --><?pi data?></r>
X
cp xml/a.xml xml/b.xml; sed -i 's/UTF-8/ISO-8859-1/' xml/b.xml
cat > html/a.html <<'X'
<!DOCTYPE html><html><head><meta charset="utf-8"><title>t</title></head><body><p>one<p>two <b>bold<i>x</b></i><table><tr><td>1<td>2</table><script>var a=1<2;</script></body></html>
X
python3 -I -c "
import json,random;r=random.Random(5)
def g(d):
    if d>4: return r.choice([1,2.5,'s',None,True])
    return r.choice([lambda:[g(d+1) for _ in range(3)], lambda:{'k%d'%i:g(d+1) for i in range(3)}, lambda:'stré\\n', lambda:r.random()*1e300, lambda:-2**70])()
for i in range(4): open('json/s%d.json'%i,'w').write(json.dumps(g(0)))
open('json/nested.json','w').write('['*50+']'*50)"
# crypto: DER / PGP / SSH
export GNUPGHOME=$(mktemp -d); chmod 700 $GNUPGHOME
openssl req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -subj /CN=seed -days 2 -addext "subjectAltName=DNS:a.example,IP:1.2.3.4" 2>/dev/null
openssl x509 -in c.pem -outform DER -out der/cert.der; openssl pkey -in k.pem -outform DER -out der/key.der
openssl ecparam -name prime256v1 -genkey -noout -out ec.pem 2>/dev/null; openssl pkey -in ec.pem -outform DER -out der/ec.der
openssl req -new -key k.pem -subj /CN=csr -outform DER -out der/csr.der 2>/dev/null
openssl crl2pkcs7 -nocrl -certfile c.pem -outform DER -out der/p7.der 2>/dev/null
openssl pkcs12 -export -in c.pem -inkey k.pem -passout pass: -out der/p12.der 2>/dev/null
openssl cms -sign -in pay.txt -signer c.pem -inkey k.pem -outform DER -out der/cms.der 2>/dev/null
openssl genpkey -algorithm ed25519 -outform DER -out der/ed.der 2>/dev/null
gpg --batch --pinentry-mode loopback --passphrase '' --quick-gen-key seed@example.org rsa2048 2>/dev/null; gpg --export > pgp/pub.gpg 2>/dev/null; gpg --export-secret-keys --batch --pinentry-mode loopback --passphrase '' > pgp/sec.gpg 2>/dev/null
gpg --batch -o pgp/sig.gpg --sign pay.txt 2>/dev/null; gpg --batch --yes -o pgp/enc.gpg --symmetric --passphrase x --pinentry-mode loopback pay.txt 2>/dev/null
for t in ed25519 rsa ecdsa; do ssh-keygen -q -t $t -N '' -f ssh/id_$t -C seed; mv ssh/id_$t sshpriv/id_$t; done
ssh-keygen -q -t ed25519 -N pw -f sshpriv/id_enc -C seed
rm -rf $GNUPGHOME k.pem ec.pem c.pem
# sqlite
python3 -I - <<'PY'
import sqlite3, random
for n, ps in (("a", 4096), ("b", 512)):
    c = sqlite3.connect("db/%s.sqlite" % n); c.execute("pragma page_size=%d" % ps)
    c.executescript("create table t1(a integer primary key, b text, c blob, d real); create index i1 on t1(b); create view v as select a,b from t1; create table t2(x unique, y references t1(a)); create virtual table f using fts5(body); create trigger tr after insert on t1 begin insert into t2 values(new.a, new.a); end;")
    r = random.Random(1)
    for i in range(300): c.execute("insert into t1(b,c,d) values(?,?,?)", ("row%d" % i * r.randrange(1, 20), bytes(r.getrandbits(8) for _ in range(r.randrange(0, 300))), r.random()))
    c.execute("insert into f values('hello world fuzz')"); c.commit(); c.close()
PY
# ELF
cp /usr/bin/true elf/true; cp /usr/lib/initcpio/busybox elf/busybox 2>/dev/null; cp /usr/lib/libz.so.1 elf/libz.so 2>/dev/null; cp /usr/bin/xz elf/xz
# journal (copy of the user journal if readable, plus system journal via sudo helper if present)
for f in /var/log/journal/*/user-*.journal /run/log/journal/*/user-*.journal /var/tmp/seed-system.journal; do [ -r "$f" ] && head -c 3000000 "$f" > jrn/$(basename $f); done
# packages (small ones)
for p in /mnt/s/pkgs/judy-* /mnt/s/pkgs/xxhash-* /mnt/s/pkgs/oniguruma-*; do [ -r "$p" ] && cp "$p" pkg/; done
# wav for gstreamer
python3 -I -c "
import wave,struct,math
w=wave.open('wav/a.wav','wb');w.setnchannels(1);w.setsampwidth(2);w.setframerate(8000)
w.writeframes(b''.join(struct.pack('<h',int(8000*math.sin(i/9))) for i in range(4000)));w.close()"
# mixed seeds for file(1)
cp img/*.png img/*.jpg arch/a.zip arch/a.7zip arch/g.tar sq/a.sqfs der/cert.der db/a.sqlite elf/true xz/pay.txt.xz gz/pay.txt.gz pay.txt wav/a.wav xml/a.xml json/s0.json font/* mix/ 2>/dev/null
rm -rf t pay.* dict.zst
find "$S" -type f -size 0 -delete
for d in "$S"/*/; do echo "$(basename $d): $(ls $d | wc -l) files"; done | paste -sd' '
