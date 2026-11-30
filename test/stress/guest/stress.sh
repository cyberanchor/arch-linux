#!/bin/bash
# OS load suite (guest, root / sysadm_t). usage: stress.sh OUTDIR [SECONDS_PER_STRESSOR] [groups]
# groups: single,classes,forkbomb,oom,soak (default: single,classes,forkbomb,oom). SOAK_MIN=60 env for the soak.
O=${1:-/mnt/s/res/stress}; D=${2:-30}; G=${3:-single,classes,forkbomb,oom}; mkdir -p $O; export LC_ALL=C
NCPU=$(nproc); want() { case ",$G," in *",$1,"*) return 0;; esac; return 1; }
probe_start() { ( while :; do a=$(date +%s%N); sleep 0.5; b=$(date +%s%N); echo "$(( (b-a)/1000000 - 500 ))" >> $O/latency.log; done ) & PROBE=$!; }
probe_stop() { kill $PROBE 2>/dev/null; wait $PROBE 2>/dev/null; }
latsum() { [ -s $O/latency.log ] && sort -n $O/latency.log | awk '{a[NR]=$1} END{printf "latency probe (ms over 500): n=%d p50=%d p99=%d max=%d\n",NR,a[int(NR*.5)+1],a[int(NR*.99)+1],a[NR]}'; : > $O/latency.log; }
snap() { echo "== $1: $(date -u +%T) load=$(cut -d' ' -f1-3 /proc/loadavg) mem_avail=$(awk '/MemAvailable/{print int($2/1024)}' /proc/meminfo)MB dmesg_lines=$(dmesg | wc -l)" >> $O/timeline.log; }
: > $O/latency.log; : > $O/timeline.log; : > $O/summary.tsv
runst() { # name args...
  n=$1; shift; snap "start $n"
  timeout $((D+120)) stress-ng "$@" --timeout ${D}s --metrics-brief --times > $O/st-$n.log 2>&1; rc=$?
  bogo=$(awk '$2=="metrc:" && $5 ~ /^[0-9]+$/ {print $9; exit}' $O/st-$n.log)
  why=$(grep -E 'not implemented|Operation not permitted|Permission denied|skipped|failed|Cannot allocate|No space|Function not implemented' $O/st-$n.log | head -2 | sed 's/^stress-ng: [a-z]*: \[[0-9]*\] //' | tr '\n' '|' | cut -c1-200)
  printf '%s\t%s\t%s\t%s\n' "$n" "$rc" "${bogo:--}" "$why" >> $O/summary.tsv; snap "end $n rc=$rc"
}
probe_start
if want single; then
 for s in cpu matrix vm malloc fork clone switch futex sem mq pipe sock udp epoll mmap madvise fault cache hdd io sync-file inode-flags dentry signal timer; do
   case $s in vm) runst $s --vm $NCPU --vm-bytes 60% ;; hdd|io|sync-file) runst $s --$s $NCPU --temp-path /var/tmp ;; inode-flags|dentry) runst $s --$s $NCPU --temp-path /var/tmp ;; *) runst $s --$s $NCPU ;; esac
 done
 runst pthread-2000 --pthread 4 --pthread-max 500
 runst uring --io-uring 2; runst userfaultfd --userfaultfd 2; runst kcmp --kcmp 1; runst module --module 1; runst ptrace --ptrace 2
 latsum | tee -a $O/timeline.log
fi
if want usr; then
 for s in exec spawn sock udp; do
   snap "start usr-$s"; timeout $((D+60)) setpriv --reuid=1000 --regid=1000 --clear-groups stress-ng --$s 2 --timeout ${D}s --metrics-brief > $O/usr-$s.log 2>&1; rc=$?
   printf 'usr:%s\t%s\t%s\t%s\n' $s $rc "$(awk '$2=="metrc:" && $5 ~ /^[0-9]+$/ {print $9; exit}' $O/usr-$s.log)" "$(grep -E 'skipped|failed|denied|Permission|must not' $O/usr-$s.log | head -2 | sed 's/^stress-ng: [a-z]*: \[[0-9]*\] //' | tr '\n' '|' | cut -c1-160)" >> $O/summary.tsv
 done; latsum | tee -a $O/timeline.log
fi
if want classes; then
 for c in os interrupt; do
   snap "start class $c"; timeout 1500 stress-ng --class $c --sequential 1 --timeout 5s --metrics-brief --times --temp-path /var/tmp > $O/class-$c.log 2>&1; rc=$?
   printf 'class:%s\t%s\t-\t%s\n' $c $rc "$(grep -cE 'skipped|not implemented' $O/class-$c.log) skipped/unimpl, $(grep -cE 'info:.*failed' $O/class-$c.log) failed" >> $O/summary.tsv; snap "end class $c rc=$rc"
 done; latsum | tee -a $O/timeline.log
fi
if want forkbomb; then
 snap "forkbomb start"; su_out=$(sudo -u tester true 2>&1 | head -1)
 cat /sys/fs/cgroup/user.slice/user-1000.slice/pids.max 2>/dev/null | sed 's/^/user-1000.slice pids.max: /' | tee -a $O/timeline.log
 systemctl show user-1000.slice -p TasksMax -p MemoryMax 2>&1 | tee -a $O/timeline.log
 [ -f ${H:-/mnt/s/scripts}/forkbomb.py ] && timeout 180 python3 -u -I ${H:-/mnt/s/scripts}/forkbomb.py 2>&1 | tee $O/forkbomb.log
 snap "forkbomb end"; latsum | tee -a $O/timeline.log
fi
if want oom; then
 snap "oom start"; sysctl vm.panic_on_oom vm.overcommit_memory kernel.panic_on_oops 2>&1 | tee -a $O/timeline.log
 # cgroup-limited hog (must be killed alone) then a global hog (zram swap, global OOM killer)
 systemd-run --scope -q -p MemoryMax=512M -p MemorySwapMax=0 stress-ng --vm 1 --vm-bytes 2G --vm-keep --timeout 30s > $O/oom-cgroup.log 2>&1; echo "cgroup-limited hog rc=$?" | tee -a $O/timeline.log
 grep -iE 'oom|killed' $O/oom-cgroup.log | head -3
 sync; timeout 150 stress-ng --vm 2 --vm-bytes 150% --vm-keep --oomable --timeout 60s > $O/oom-global.log 2>&1; echo "global hog rc=$? (VM alive)" | tee -a $O/timeline.log
 dmesg | grep -iE 'out of memory|oom-kill|Killed process' | tail -5 | tee -a $O/timeline.log; snap "oom end"; latsum | tee -a $O/timeline.log
fi
if want soak; then
 M=${SOAK_MIN:-60}; snap "soak start ${M}min"
 timeout $((M*60+240)) stress-ng --cpu $NCPU --cpu-load 90 --vm 2 --vm-bytes 40% --hdd 2 --fork 2 --pipe 2 --switch 2 --temp-path /var/tmp --timeout ${M}m --metrics-brief --times > $O/soak.log 2>&1 &
 SP=$!; while kill -0 $SP 2>/dev/null; do sleep 120; snap "soak tick"; latsum >> $O/timeline.log; tail -n1 $O/timeline.log; done; wait $SP; echo "soak rc=$?" | tee -a $O/timeline.log; snap "soak end"
fi
probe_stop
echo "stress done $(date -u +%T)" | tee -a $O/timeline.log
