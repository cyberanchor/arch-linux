#!/bin/bash
# Group 8: crypto / signing
. "$(dirname "$0")/lib.sh"
echo "== g08 crypto"
GH=/root/fc-gnupg; rm -rf $GH; mkdir -m700 $GH; cd $GH; W2=$W; export GNUPGHOME=$GH/a; mkdir -m700 $GNUPGHOME
echo "-- gpg"
t gpg-version gpg --version
TMO=120 t gpg-keygen gpg --batch --pinentry-mode loopback --passphrase 'fc-pass' --quick-gen-key 'FC Test <fc@example.invalid>' ed25519 sign 1d
FPR=$(gpg --list-keys --with-colons 2>/dev/null | awk -F: '/^fpr/{print $10; exit}')
[ -n "$FPR" ] && pass gpg-fpr || fail gpg-fpr "none"
t gpg-addkey gpg --batch --pinentry-mode loopback --passphrase 'fc-pass' --quick-add-key $FPR cv25519 encr 1d
echo 'payload data' > pl
t gpg-sign gpg --batch --pinentry-mode loopback --passphrase 'fc-pass' --detach-sign -o pl.sig pl
m gpg-verify 'Good signature' gpg --verify pl.sig pl
echo 'tamper' >> pl; nf gpg-verify-tampered gpg --verify pl.sig pl; echo 'payload data' > pl
t gpg-encrypt gpg --batch --trust-model always -r $FPR -o pl.gpg -e pl
t gpg-decrypt gpg --batch --pinentry-mode loopback --passphrase 'fc-pass' -o pl.dec -d pl.gpg; cmp pl pl.dec && pass gpg-roundtrip || fail gpg-roundtrip
t gpg-sym gpg --batch --pinentry-mode loopback --passphrase 'sym' --symmetric --cipher-algo AES256 -o pl.sym pl
t gpg-sym-dec gpg --batch --pinentry-mode loopback --passphrase 'sym' -o pl.sd -d pl.sym
t gpg-export gpg --armor --export -o pub.asc $FPR; m gpg-export-armor 'BEGIN PGP PUBLIC' cat pub.asc
export GNUPGHOME=$GH/b; mkdir -m700 $GNUPGHOME; t gpg-import gpg --import $GH/pub.asc; m gpg-import-list "$FPR" gpg --list-keys --with-colons
export GNUPGHOME=$GH/a
t gpg-agent gpgconf --launch gpg-agent; m gpgconf 'gpg-agent' gpgconf --list-components; gpgconf --kill gpg-agent 2>/dev/null
echo "-- pacman-key / repo"
m pacman-key-list 'hardarch|Repo|Signing|pub' pacman-key --list-keys
m pacman-conf-sig 'DatabaseRequired' pacman-conf SigLevel; nf pacman-no-optional-sig sh -c 'pacman-conf SigLevel | grep -E "Optional|TrustAll"'
DB=$(ls /var/lib/pacman/sync/*.db 2>/dev/null | head -1); [ -n "$DB" ] && { [ -f $DB.sig ] && t pacman-db-sig gpgv --keyring /usr/share/pacman/keyrings/hardarch.gpg $DB.sig $DB || skip pacman-db-sig "no .sig stored locally (sync db: check pacman -Sy)"; } || skip pacman-db-sig "no sync db"
PK=$(ls /var/cache/pacman/pkg/*.sig 2>/dev/null | head -1); [ -n "$PK" ] && t pacman-pkg-sig pacman-key --verify $PK || skip pacman-pkg-sig "no cached pkg sig"
ls /usr/share/pacman/keyrings/ | head -3
echo "-- hashes"
printf abc > h; e sha3 '3a985da74fe225b2045c172d6bd390bd855f086e3e9d525b46bfe24511431532' sh -c 'openssl dgst -sha3-256 h | sed "s/.*= //"'
e b2sum-vs-openssl "$(b2sum h | cut -d' ' -f1)" sh -c 'openssl dgst -blake2b512 h | sed "s/.*= //"'
echo "-- ssh-agent / age / cryptenroll"
have age && { age-keygen -o ak.txt 2>/dev/null; R=$(age-keygen -y ak.txt); echo hi | age -r $R -o hi.age; e age-roundtrip hi age -d -i ak.txt hi.age; } || skip age "not installed"
have systemd-cryptenroll && { [ -e /dev/tpm0 ] || [ -e /dev/tpmrm0 ] && m cryptenroll-tpm2 '.' systemd-cryptenroll --tpm2-device=list || skip cryptenroll "no TPM in VM"; } || skip cryptenroll absent
echo "-- openssl enc/dgst/req/x509/verify"
echo 'secret text' > pt
t enc-aes openssl enc -aes-256-cbc -pbkdf2 -pass pass:x -in pt -out pt.enc; e enc-dec 'secret text' openssl enc -d -aes-256-cbc -pbkdf2 -pass pass:x -in pt.enc
t enc-chacha openssl enc -chacha20 -pbkdf2 -pass pass:x -in pt -out pt.cc
e dgst-sha256 "$(sha256sum pt | cut -d' ' -f1)" sh -c 'openssl dgst -sha256 pt | sed "s/.*= //"'
t genpkey-ed25519 openssl genpkey -algorithm ed25519 -out ed.key; t genpkey-ec openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ec.key
t pkeyutl-sign openssl pkeyutl -sign -inkey ed.key -rawin -in pt -out pt.sig; t pkeyutl-verify openssl pkeyutl -verify -inkey ed.key -rawin -in pt -sigfile pt.sig
t rsa-gen openssl genrsa -out rsa.key 3072
# CA chain
t ca-key openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out ca.key
t ca-cert openssl req -x509 -new -key ca.key -subj "/CN=FC Root" -days 2 -out ca.pem -addext basicConstraints=critical,CA:TRUE -addext keyUsage=critical,keyCertSign,cRLSign
t leaf-csr sh -c 'openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out leaf.key && openssl req -new -key leaf.key -subj "/CN=leaf.test" -out leaf.csr'
printf 'subjectAltName=DNS:leaf.test\nbasicConstraints=CA:FALSE\n' > ext.cnf
t leaf-sign openssl x509 -req -in leaf.csr -CA ca.pem -CAkey ca.key -CAcreateserial -days 1 -extfile ext.cnf -out leaf.pem
m verify-chain 'OK' openssl verify -CAfile ca.pem leaf.pem
openssl req -x509 -newkey ed25519 -nodes -keyout o.key -out other.pem -subj /CN=other -days 1 >/dev/null 2>&1; nf verify-wrong-ca openssl verify -CAfile other.pem leaf.pem
m x509-text 'DNS:leaf.test' openssl x509 -in leaf.pem -noout -text
m openssl-providers 'default' openssl list -providers
m openssl-speed-fast 'sha256' sh -c 'openssl speed -seconds 1 sha256 2>&1 | tail -3'
m openssl-rand '^[0-9a-f]{32}$' openssl rand -hex 16
gpgconf --kill gpg-agent 2>/dev/null; cd /; rm -rf /root/fc-gnupg
fin
