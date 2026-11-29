#!/bin/bash
echo "== pacman.conf (non-comment lines)"; grep -vE '^(#|$)' /etc/pacman.conf
echo "== sync dbs configured:"; grep -c '^\[' /etc/pacman.conf; grep -E '^\[' /etc/pacman.conf
echo "== keyring"; pacman-key --list-keys 2>&1 | grep -E '^(pub|uid)|^ +[0-9A-F]{40}' 
echo "== repo disk"; lsblk -o NAME,LABEL,SIZE | grep -i rcrepo; mkdir -p /mnt/rc && mount -o ro LABEL=rcrepo /mnt/rc && ls /mnt/rc /mnt/rc/x86_64 | head -5
echo "== NEGATIVE: tampered database must be refused"
rm -rf /tmp/bad; mkdir -p /tmp/bad/x86_64; cp -L /mnt/rc/x86_64/hardarch.db* /tmp/bad/x86_64/ ; printf 'X' | dd of=/tmp/bad/x86_64/hardarch.db.tar.zst bs=1 seek=100 conv=notrunc 2>/dev/null
hardarch-update /tmp/bad 2>&1 | tail -3; echo "negative rc=${PIPESTATUS[0]}"
echo "== hardarch-update against the repo copy (expect: db signature OK, nothing to do)"
hardarch-update /mnt/rc 2>&1 | tail -15; echo "update rc=${PIPESTATUS[0]}"
echo "== pacman -Qu (expect empty)"; pacman -Qu 2>&1 | head
umount /mnt/rc
