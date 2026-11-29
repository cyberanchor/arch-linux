#!/bin/bash
# Group 6: processes / monitoring / debug tools
. "$(dirname "$0")/lib.sh"
echo "== g06 process"
sleep 300 & SP=$!; sleep 0.3
m ps-own "sleep" ps -p $SP -o comm=; m ps-aux 'systemd' ps aux; t ps-forest ps axjf
t top-b top -b -n1 -w 200; have htop && { m htop-C 'htop|[0-9]' sh -c 'TERM=xterm htop -C --version'; } || skip htop absent
e pgrep $SP pgrep -x -n sleep
t pgrep-f pgrep -f 'sleep 300'
t renice renice -n 5 -p $SP >/dev/null; e nice-val 5 sh -c "ps -o ni= -p $SP | tr -d ' '"
e nice-cmd 10 sh -c 'nice -n 10 sh -c "ps -o ni= -p \$\$" | tr -d " "'
have ionice && t ionice ionice -c3 -p $SP && m ionice-get 'idle' ionice -p $SP
have taskset && { t taskset taskset -cp 0 $SP; m taskset-get 'affinity' taskset -p $SP; }
t kill-stop kill -STOP $SP; m state-T 'T' ps -o stat= -p $SP; t kill-cont kill -CONT $SP
t kill-term kill -TERM $SP; sleep 0.3; kill -0 $SP 2>/dev/null && fail kill-term-effect || pass kill-term-effect
sleep 300 & SP=$!; t pkill-x pkill -x -n sleep; sleep .3; kill -0 $SP 2>/dev/null && { kill -9 $SP; fail pkill-effect; } || pass pkill-effect
m free 'Mem:' free -m; t vmstat vmstat 1 2; t uptime uptime; t w w -h; t who who; t last sh -c 'last -n3 || true'; m loadavg '^[0-9.]+ ' cat /proc/loadavg
have lsof && { m lsof-self "$$" sh -c "lsof -p $$ | head -3"; } || skip lsof absent
have pidstat && t pidstat pidstat 1 1; have iostat && t iostat iostat 1 1; have mpstat && t mpstat mpstat 1 1; have sar && skip sar "n/a"
have pstree && m pstree 'systemd' pstree; have fuser && t fuser sh -c 'fuser / >/dev/null 2>&1 || true'
echo "-- yama / ptrace"
echo "INFO ptrace_scope=$(sysctl -n kernel.yama.ptrace_scope)"
cat > hello.c <<'C'
#include <stdio.h>
#include <unistd.h>
int main(){ puts("hello"); return getpid()>0?0:1; }
C
BIN=""; mkdir -p /root/fc-build
if have gcc && gcc -O2 -o /root/fc-build/hello hello.c 2>/dev/null; then BIN=/root/fc-build/hello; else BIN=/usr/bin/true; echo 'INFO gcc compile failed, using /usr/bin/true'; fi
if have strace; then m strace-f 'execve|write' strace -f -e trace=execve,write -o st.out $BIN; m strace-out 'execve' cat st.out; m strace-sh 'clone|vfork|fork' sh -c 'strace -f -e trace=process -o st2.out sh -c "true; ls >/dev/null" ; cat st2.out'; else skip strace absent; fi
have ltrace && m ltrace 'puts|write' sh -c "ltrace $BIN 2>&1" || skip ltrace absent
if have perf; then m perf-stat 'task-clock|cycles' sh -c 'perf stat -e task-clock true 2>&1'; m perf-list 'software|Tracepoint|List' sh -c 'perf list sw 2>&1 | head'; else skip perf absent; fi
echo "-- bpf tooling"
if have bpftrace; then TMO=60 m bpftrace-begin '^ok' bpftrace -e 'BEGIN{printf("ok\n"); exit()}'; TMO=60 m bpftrace-tp 'hit' sh -c 'bpftrace -e "tracepoint:syscalls:sys_enter_getpid{printf(\"hit\\n\"); exit()}" & sleep 3; for i in 1 2 3; do cat /proc/self/stat >/dev/null; done; /usr/bin/true; wait'; else skip bpftrace absent; fi
EX=$(ls /usr/share/bcc/tools/execsnoop /usr/bin/execsnoop /usr/bin/execsnoop-bpfcc 2>/dev/null | head -1)
if [ -n "$EX" ]; then (sleep 1; /usr/bin/true; /usr/bin/ls >/dev/null) & TMO=40 m bcc-execsnoop 'true|ls' timeout 6 $EX; else skip bcc-execsnoop "bcc tools not installed"; fi
echo "-- gdb"
if have gdb; then [ "$BIN" != /usr/bin/true ] && m gdb-batch 'Breakpoint|hello|exited' gdb -batch -ex 'break main' -ex run -ex bt -ex continue $BIN || skip gdb-batch "no compiled test bin"; else skip gdb absent; fi
echo "-- core: ulimit/coredump"
m ulimit-core '.' sh -c 'ulimit -c'
rm -rf /root/fc-build
fin
