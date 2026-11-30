#!/bin/bash
# Run one test block in a VM (hard|stock), end to end: boot, log in, mount the data disk, run, collect kernel/AVC evidence, power off,
# copy results out.   usage: block.sh hard|stock fuzz|net|stress|soak|perf [args...]
#   fuzz SECONDS_PER_TARGET [only]   net   stress SECONDS_PER_STRESSOR [groups]   soak MINUTES   perf REPS [groups]
set -u
D=/srv/hardarch/vm/st; ST=/opt/arch-linux-wt/stress/test/stress; R=/srv/hardarch/stress/res; kind=$1; blk=$2; shift 2
OUT=$R/$kind-$blk; mkdir -p $OUT
SD="sd() { echo 'Hq7-Rw2x!m' | sudo -S -p '' -r sysadm_r -t sysadm_t \"\$@\" 2>&1 | grep -v sudo.log; }"
[ $kind = stock ] && SD="sd() { \"\$@\"; }"
$ST/mkdata.sh $kind --keep > $OUT/mkdata.log 2>&1
$ST/vmctl.sh start $kind
for i in $(seq 60); do [ -S $D/$kind.sock ] && break; sleep 5; done
V="python3 -I $ST/vmsh.py $D/$kind.sock --login $kind --boot-wait 900"
case $blk in
 fuzz|fuzz2)   CMD="export GNUPGHOME=\$HOME/gnupg-fz; sd rm -rf \$HOME/st; sd cp -r /mnt/s/scripts \$HOME/st; sd chown -R \$(id -u):\$(id -g) \$HOME/st; sd restorecon -RF \$HOME/st; mkdir -p \$HOME/fzwork; if [ $blk = fuzz2 ]; then cp /usr/bin/true \$HOME/fzwork/t.exe; chmod 755 \$HOME/fzwork/t.exe; \$HOME/fzwork/t.exe; echo exec-home-rc=\$?; ls -Z \$HOME/fzwork/t.exe; sd ausearch -m AVC -ts recent | grep -oE 'denied.*tclass=[a-z_]*' | tail -3; fi; bash \$HOME/st/run-fuzz.sh ${1:-120} ${2:-} 2>&1 | tail -80; sd mkdir -p /mnt/s/res/$blk; sd cp -r \$HOME/fuzzout/. /mnt/s/res/$blk/; echo copied";;
 net)    CMD="sd rm -rf \$HOME/st; sd cp -r /mnt/s/scripts \$HOME/st; sd chown -R \$(id -u):\$(id -g) \$HOME/st; sd restorecon -RF \$HOME/st; H=\$HOME/st bash \$HOME/st/net.sh \$HOME/netout 2>&1 | tail -80; sd mkdir -p /mnt/s/res/net; sd cp -r \$HOME/netout/. /mnt/s/res/net/; echo copied";;
 stress) CMD="sd bash /mnt/s/scripts/stress.sh /mnt/s/res/stress ${1:-30} ${2:-single,classes,forkbomb,oom} 2>&1 | tail -80";;
 soak)   CMD="sd env SOAK_MIN=${1:-60} bash /mnt/s/scripts/stress.sh /mnt/s/res/soak 30 soak 2>&1 | tail -30";;
 final)  CMD="sd rm -rf \$HOME/st; sd cp -r /mnt/s/scripts \$HOME/st; sd chown -R \$(id -u):\$(id -g) \$HOME/st; sd restorecon -RF \$HOME/st; H=/mnt/s/scripts sd env H=/mnt/s/scripts bash /mnt/s/scripts/stress.sh /mnt/s/res/final-stress 15 single,usr,classes 2>&1 | tail -15; echo ==FORKBOMB-AS-TESTER; ( for i in \$(seq 400); do a=\$(date +%s%N); sleep 0.5; b=\$(date +%s%N); echo \$(( (b-a)/1000000 - 500 )); done > \$HOME/fb-lat.txt ) & timeout 200 python3 -u -I \$HOME/st/forkbomb.py 2>&1 | tail -15; sleep 5; sort -n \$HOME/fb-lat.txt | awk '{a[NR]=\$1} END{print \"probe during/after bomb: n=\" NR \" p50=\" a[int(NR*.5)+1] \" p99=\" a[int(NR*.99)+1] \" max=\" a[NR]}'; H=\$HOME/st bash \$HOME/st/net.sh \$HOME/netout 2>&1 | tail -60; sd mkdir -p /mnt/s/res/final-net; sd cp -r \$HOME/netout/. /mnt/s/res/final-net/; sd env SOAK_MIN=\${SOAKMIN:-15} bash /mnt/s/scripts/stress.sh /mnt/s/res/final-soak 30 soak 2>&1 | tail -20; echo final-done";;
 net3)   CMD="sd rm -rf \$HOME/st; sd cp -r /mnt/s/scripts \$HOME/st; sd chown -R \$(id -u):\$(id -g) \$HOME/st; sd restorecon -RF \$HOME/st; bash \$HOME/st/net3.sh \$HOME/net3out 2>&1 | tail -70; sd mkdir -p /mnt/s/res/net3; sd cp -r \$HOME/net3out/. /mnt/s/res/net3/; echo net3-done";;
 perf-quiet) CMD="sd bash /mnt/s/scripts/quiet.sh 2>&1 | tail -8; sd bash /mnt/s/scripts/perf.sh /mnt/s/res/perf-$kind-quiet.tsv ${1:-2} ${2:-all} 2>&1 | tail -30";;
 perf)   CMD="sd bash /mnt/s/scripts/perf.sh /mnt/s/res/perf-$kind.tsv ${1:-2} ${2:-all} 2>&1 | tail -30";;
esac
TO=$(( ${TIMEOUT_S:-7200} ))
# NVMe enumeration order is not stable between boots: find the data disk by its serial ("data")
FIND='for c in /sys/class/nvme/nvme*; do [ "$(tr -d " \\n" < $c/serial)" = data ] && echo /dev/$(basename $c)n1; done'
if [ $kind = hard ]; then PRE="DD=\$($FIND); echo data-disk=\$DD; sd mkdir -p /mnt/s; sd mount -o noatime \$DD /mnt/s; ls /mnt/s | tr '\\n' ' '"; else PRE="mkdir -p /mnt/s; mount -o noatime /dev/disk/by-label/STRESS /mnt/s"; fi
$V --timeout $TO "$SD" "$PRE" "sd bash /mnt/s/scripts/collect.sh /mnt/s/res/$blk-pre | tail -8" "$CMD" "sd bash /mnt/s/scripts/collect.sh /mnt/s/res/$blk-post | tail -12; sync; echo FINISHED" 2>&1 | tee $OUT/console.txt | tail -120
$V --timeout 60 "$SD" "sd systemctl poweroff" >/dev/null 2>&1
for i in $(seq 40); do pgrep -f "qemu-system.*st-$kind" >/dev/null || break; sleep 3; done
$ST/vmctl.sh stop $kind >/dev/null 2>&1
M=$D/mnt-res-$kind; mkdir -p $M; mount -o loop,ro $D/data-$kind.img $M && cp -r $M/res/. $OUT/ ; umount $M
echo "block $kind/$blk finished; results in $OUT"
