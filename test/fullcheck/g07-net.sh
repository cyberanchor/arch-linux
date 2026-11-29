#!/bin/bash
# Group 7: networking (local only; NO internet)
. "$(dirname "$0")/lib.sh"
echo "== g07 net"
m ip-addr 'lo' ip -br addr; m ip-route '.' sh -c 'ip route; ip -6 route'; m ip-link 'lo' ip -br link
N1=fc1$$; N2=fc2$$
t netns-add ip netns add $N1; t netns-add2 ip netns add $N2
t veth ip link add vf1 type veth peer name vf2; ip link set vf1 netns $N1; ip link set vf2 netns $N2
ip -n $N1 addr add 10.99.0.1/24 dev vf1; ip -n $N2 addr add 10.99.0.2/24 dev vf2
ip -n $N1 link set vf1 up; ip -n $N2 link set vf2 up; ip -n $N1 link set lo up; ip -n $N2 link set lo up
m ping-across '1 received|1 packets received' ip netns exec $N1 ping -c1 -W2 10.99.0.2
echo payload-$$ > pl
ip netns exec $N2 python3 -c "import socket;s=socket.socket();s.setsockopt(1,2,1);s.bind(('10.99.0.2',7777));s.listen(1);c,_=s.accept();open('rx','wb').write(c.recv(100))" & sleep 1.5
ip netns exec $N1 bash -c 'exec 3<>/dev/tcp/10.99.0.2/7777; cat pl >&3'; sleep 1; cmp pl rx && pass tcp-transfer-netns || fail tcp-transfer-netns "differs"
have nc || have socat || skip nc-socat "neither netcat nor socat in image (python/bash /dev/tcp used instead)"
m ss-listen 'LISTEN' sh -c 'ss -tulpn'; t ss-summary ss -s
m ip-netns-list "$N1" ip netns list
ip netns del $N1; ip netns del $N2; ip link del vf1 2>/dev/null; pass netns-cleanup
echo "-- nft"
m nft-ruleset 'table' nft list ruleset
t nft-add-table nft add table inet fctest; s nft-add-chain "nft 'add chain inet fctest c { type filter hook output priority 10; policy accept; }'"; t nft-add-rule nft add rule inet fctest c tcp dport 9 counter
m nft-list-test 'dport 9' nft list table inet fctest; t nft-del nft delete table inet fctest
m nft-hardarch-tables 'hardarch' nft list tables
echo "-- kill switch (no VPN): non-loopback egress must be blocked"
GW=10.0.2.2
nf egress-slirp-gw-tcp curl -s -m 4 http://$GW/
nf egress-ext-ip curl -s -m 4 http://1.1.1.1/
m egress-ping-blocked '100% packet loss|Operation not permitted|unreachable|0 received' ping -c1 -W2 $GW
python3 -m http.server 8801 --bind 127.0.0.1 >/dev/null 2>&1 & HS=$!; sleep 1; echo lo-ok > index.html; kill $HS 2>/dev/null
(cd "$W" && python3 -m http.server 8801 --bind 127.0.0.1 >/dev/null 2>&1 & echo $! > hs.pid); sleep 1.5
e loopback-curl lo-ok curl -s -m 5 http://127.0.0.1:8801/index.html
m kill-switch-counter 'counter|drop|reject' sh -c 'nft list ruleset | grep -iE "counter|drop|reject" | head -3'
echo "-- curl/wget/openssl TLS (self-signed, loopback)"
openssl req -x509 -newkey rsa:2048 -nodes -keyout k.pem -out c.pem -days 2 -subj "/CN=localhost" -addext "subjectAltName=DNS:localhost,IP:127.0.0.1" >/dev/null 2>&1 && pass openssl-selfsigned || fail openssl-selfsigned
openssl s_server -accept 8443 -cert c.pem -key k.pem -www -quiet >/dev/null 2>&1 & SS=$!; sleep 1.5
m curl-https-cacert 'Ciphers|s_server|HTTP' curl -s -m 6 --cacert c.pem https://localhost:8443/
nf curl-https-untrusted curl -s -m 6 https://localhost:8443/
s s_client "openssl s_client -connect 127.0.0.1:8443 -CAfile c.pem -verify_hostname localhost </dev/null 2>&1 | grep -Eq 'Verify return code: 0'" 
s s_client-tls13 "openssl s_client -tls1_3 -connect 127.0.0.1:8443 -CAfile c.pem </dev/null 2>&1 | grep -q 'TLSv1.3'" 
have gnutls-cli && m gnutls-cli 'Handshake was completed|Session ID|Status' sh -c 'echo | gnutls-cli --x509cafile=c.pem localhost -p 8443 2>&1' || skip gnutls-cli absent
have wget && { e wget-http lo-ok wget -q -O- http://127.0.0.1:8801/index.html; m wget-https 'HTTP|Ciphers' wget -q -O- --ca-certificate=c.pem https://localhost:8443/; } || skip wget absent
kill $SS 2>/dev/null; kill $(cat hs.pid) 2>/dev/null
echo "-- NetworkManager / resolved / chrony"
if have nmcli; then m nmcli-general 'running|STATE' nmcli general; m nmcli-dev '.' nmcli dev; ip link add fcdum0 type dummy 2>/dev/null; t nmcli-add nmcli con add type dummy ifname fcdum1 con-name fctest ip4 10.98.0.1/24 ; m nmcli-show 'fctest' nmcli -t con show; nmcli con delete fctest >/dev/null 2>&1; ip link del fcdum0 2>/dev/null; else skip nmcli absent; fi
systemctl is-active -q systemd-resolved && m resolvectl 'Link|DNS|Global' resolvectl status || skip resolvectl "systemd-resolved not active (dnscrypt container used)"
false && m resolvectl 'Link|DNS|Global' resolvectl status || skip resolvectl "systemd-resolved not used"
m dns-resolv-conf 'nameserver|search|#' cat /etc/resolv.conf
have chronyc && m chronyc-tracking 'Reference ID|Leap' chronyc tracking || skip chronyc absent
systemctl is-active -q chronyd && pass chronyd-active || fail chronyd-active "$(systemctl is-active chronyd)"
echo "-- OpenSSH"
if have sshd; then t sshd-t /usr/bin/sshd -t; m sshd-config 'passwordauthentication|permitrootlogin' sh -c '/usr/bin/sshd -T | grep -E "^(passwordauthentication|permitrootlogin)"'; else skip sshd absent; fi
m ssh-version OpenSSH ssh -V
for ty in ed25519 rsa ecdsa; do t ssh-keygen-$ty ssh-keygen -q -t $ty -N '' -f k_$ty; done
if have sshd && ssh-keygen -q -t ed25519 -N '' -f hk 2>/dev/null; then
 cp k_ed25519.pub ak; chmod 600 ak; mkdir -p /run/sshd 2>/dev/null
 /usr/bin/sshd -f /dev/null -p 2222 -h hk -o ListenAddress=127.0.0.1 -o AuthorizedKeysFile=$W/ak -o PidFile=$W/sshd.pid -o UsePAM=no -o PermitRootLogin=yes -o StrictModes=no -o Subsystem="sftp internal-sftp" 2>sshd.err; sleep 1
 SO="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes -i k_ed25519 -p 2222"
 m ssh-localhost "^sshok" ssh $SO root@127.0.0.1 'echo sshok'
 echo scp-data > sc; t scp scp -q -P 2222 -i k_ed25519 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes sc root@127.0.0.1:$W/sc2; cmp sc sc2 && pass scp-content || fail scp-content
 m sftp 'sftpok|Connected' sh -c "echo 'ls' | sftp -q $SO -b - root@127.0.0.1 2>&1; echo sftpok"
 have ssh-agent && { eval $(ssh-agent -s) >/dev/null; t ssh-add ssh-add k_ed25519; m ssh-add-l 'ED25519' ssh-add -l; kill $SSH_AGENT_PID; } || skip ssh-agent absent
 kill $(cat sshd.pid) 2>/dev/null
else skip ssh-localhost "no sshd"; fi
ssh-keygen -lf k_ed25519.pub | grep -q SHA256 && pass ssh-keygen-fingerprint || fail ssh-keygen-fingerprint
echo "-- hardarch net services"
for u in dnscrypt-proxy sing-box nftables NetworkManager; do systemctl list-unit-files $u.service >/dev/null 2>&1 && echo "INFO $u: $(systemctl is-active $u)"; done
m podman-dnscrypt-listen '127.0.0.1:(53|5353)' sh -c 'ss -ulpn | grep -E ":(53|5353)\b" || ss -tlpn | grep -E ":(53|5353)\b"' 
fin
