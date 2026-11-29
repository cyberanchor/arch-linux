#!/bin/bash
# (Re)create the per-VM data disk (ext4, label STRESS): test packages, scripts, seeds, corpus; results are written back there.
#   mkdata.sh hard|stock [--keep]   (--keep: only refresh /scripts and /pkgs, keep results)
set -euo pipefail
D=${D:-/srv/hardarch/vm/st}; S=${S:-/srv/hardarch/stress}; WT=${WT:-/opt/arch-linux-wt/stress}
kind=$1; IMG=$D/data-$kind.img; M=$D/mnt-data-$kind
mkdir -p $M; mountpoint -q $M && umount $M
if [ "${2:-}" != --keep ] || [ ! -f $IMG ]; then rm -f $IMG; truncate -s 6G $IMG; mkfs.ext4 -q -F -L STRESS $IMG; fi
mount -o loop $IMG $M; trap 'umount $M' EXIT
mkdir -p $M/pkgs $M/scripts $M/src $M/res; chmod 777 $M/res
# test packages (built from source with the hardarch flags; stock VM: the stock Arch binaries of the same versions)
rm -f $M/pkgs/*
if [ $kind = hard ]; then cp $S/w/out/*/*.pkg.tar.zst $M/pkgs/; else
  :; fi
cp /srv/hardarch/repo/hardarch/x86_64/squashfs-tools-*.pkg.tar.zst $M/pkgs/ 2>/dev/null || true
rm -rf $M/scripts/*; cp -a $WT/test/stress/guest/. $M/scripts/ 2>/dev/null || true; cp $WT/test/fuzz/*.py $WT/test/fuzz/*.json $M/scripts/ 2>/dev/null || true
if [ ! -f $M/src/corpus.tar ]; then   # fixed benchmark corpus: zstd sources + binaries of the test packages (identical bytes in both VMs)
  C=$(mktemp -d); mkdir -p $C/zstd $C/bin; tar -C $C/zstd -xf /srv/hardarch/world/srcdest/zstd-1.6.0.tar.zst --strip-components=1
  for p in 7zip stress-ng fio sysbench; do bsdtar -xf $S/w/out/$p/*.pkg.tar.zst -C $C/bin usr/bin 2>/dev/null; done
  tar -C $C -cf $M/src/corpus.tar . ; rm -rf $C
fi
[ -f $M/src/zstd-1.6.0.tar.zst ] || cp /srv/hardarch/world/srcdest/zstd-1.6.0.tar.zst $M/src/
# SELinux: files without a label are unlabeled_t and unreadable even for sysadm_t in the guest
python3 -I - "$M" <<'PYX'
import os,sys
r=sys.argv[1]; L=b"system_u:object_r:user_home_t:s0"
for d,ds,fs in os.walk(r):
    if d==r+"/lost+found": continue
    for n in ds+fs+["."]:
        try: os.setxattr(os.path.join(d,n),"security.selinux",L,follow_symlinks=False)
        except OSError as e: pass
os.setxattr(r,"security.selinux",L)
PYX
sync; echo "data disk $kind ready: $(du -sh $M | cut -f1)"
