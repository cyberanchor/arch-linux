#!/bin/bash
# Performance suite (guest, root). Same script in the hardarch VM and the stock-Arch VM.
# usage: perf.sh OUTFILE [REPS] [only-group,...]   -> TSV: group<TAB>bench<TAB>rep<TAB>value<TAB>unit
OUT=${1:-/mnt/s/res/perf.tsv}; REPS=${2:-2}; ONLY=${3:-all}
export LC_ALL=C; mkdir -p "$(dirname "$OUT")"; : > "$OUT"
rec() { printf '%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$5" >> "$OUT"; }
want() { [ "$ONLY" = all ] && return 0; case ",$ONLY," in *",$1,"*) return 0;; esac; return 1; }
T=/var/tmp/perf; mkdir -p $T
NCPU=$(nproc)
echo "# kernel $(uname -r) userland=$(grep -m1 ^NAME /etc/os-release) cpus=$NCPU $(date -u +%FT%TZ)" | tee -a $OUT.log
# ---- sysbench
if want sysbench; then
 for r in $(seq $REPS); do
  for th in 1 $NCPU; do
   v=$(sysbench cpu --cpu-max-prime=20000 --threads=$th --time=15 run 2>&1 | awk '/events per second/{print $4}'); rec sysbench cpu-t$th $r "$v" events/s
   v=$(sysbench memory --memory-block-size=1M --memory-total-size=20G --threads=$th --memory-oper=write run 2>&1 | sed -n 's/.*(\([0-9.]*\) MiB\/sec).*/\1/p'); rec sysbench memwrite-t$th $r "$v" MiB/s
   v=$(sysbench memory --memory-block-size=4K --memory-total-size=8G --threads=$th --memory-access-mode=rnd run 2>&1 | sed -n 's/.*(\([0-9.]*\) MiB\/sec).*/\1/p'); rec sysbench memrnd4k-t$th $r "$v" MiB/s
  done
  v=$(sysbench threads --threads=64 --thread-yields=100 --thread-locks=2 --time=15 run 2>&1 | awk '/total number of events/{printf "%.1f", $5/15}'); rec sysbench threads64 $r "$v" events/s
  v=$(sysbench mutex --threads=$NCPU --mutex-num=1024 --mutex-locks=50000 --mutex-loops=10000 run 2>&1 | awk '/total time:/{print $3}'); rec sysbench mutex $r "${v%s}" s
 done
fi
# ---- fio on LUKS ext4 (dedicated NVMe disk) and tmpfs
setup_luks() {
  B=$(ls /dev/disk/by-id/nvme-*_bench 2>/dev/null | head -1); [ -n "$B" ] || B=/dev/nvme1n1
  echo -n benchpw > $T/key; { cryptsetup -q luksFormat --type luks2 --pbkdf pbkdf2 --pbkdf-force-iterations 1000 --key-file $T/key $B && cryptsetup open --key-file $T/key $B benchluks; } 2>&1 | tee -a $OUT.log; [ -e /dev/mapper/benchluks ] || return 1
  mkfs.ext4 -q -F /dev/mapper/benchluks; mkdir -p /mnt/lbench; mount -o noatime /dev/mapper/benchluks /mnt/lbench
}
if want fio || want fileio; then
 setup_luks || echo "LUKS bench setup failed" | tee -a $OUT.log
 mkdir -p /mnt/tbench; mountpoint -q /mnt/tbench || mount -t tmpfs -o size=2g tmpfs /mnt/tbench
fi
if want fio; then
 for r in $(seq $REPS); do
 for fs in luks tmpfs; do
  d=/mnt/lbench; [ $fs = tmpfs ] && d=/mnt/tbench; mountpoint -q $d || continue
  sz=1G; DIO=1; [ $fs = tmpfs ] && { sz=256M; DIO=0; }
  run_fio() { # name args...
    n=$1; shift
    fio --name=$n --directory=$d --size=$sz --runtime=10 --time_based --ioengine=libaio --group_reporting --output-format=json "$@" > $T/fio.json 2>$T/fio.err || { rec fio-$fs $n $r FAIL "$(head -c 100 $T/fio.err)"; return; }
    python3 -I - $T/fio.json $fs $n $r >> $OUT <<'PY'
import json,sys
j=json.load(open(sys.argv[1])); jb=j["jobs"][0]
for k in ("read","write"):
    s=jb[k]
    if s["io_bytes"]>0:
        print("fio-%s\t%s-%s-bw\t%s\t%.1f\tMiB/s"%(sys.argv[2],sys.argv[3],k,sys.argv[4],s["bw"]/1024))
        print("fio-%s\t%s-%s-iops\t%s\t%.0f\tIOPS"%(sys.argv[2],sys.argv[3],k,sys.argv[4],s["iops"]))
        print("fio-%s\t%s-%s-lat_p99\t%s\t%.1f\tus"%(sys.argv[2],sys.argv[3],k,sys.argv[4],s["clat_ns"]["percentile"]["99.000000"]/1000))
PY
  }
  run_fio seqread --rw=read --bs=1M --iodepth=32 --direct=$DIO
  run_fio seqwrite --rw=write --bs=1M --iodepth=32 --direct=$DIO
  run_fio rr4k-qd1 --rw=randread --bs=4k --iodepth=1 --direct=$DIO
  run_fio rr4k-qd32 --rw=randread --bs=4k --iodepth=32 --direct=$DIO
  run_fio rw4k-qd1 --rw=randwrite --bs=4k --iodepth=1 --direct=$DIO
  run_fio rw4k-qd32 --rw=randwrite --bs=4k --iodepth=32 --direct=$DIO
  run_fio fsync4k --rw=randwrite --bs=4k --iodepth=1 --fsync=1 --ioengine=psync
  run_fio mixed70 --rw=randrw --rwmixread=70 --bs=8k --iodepth=16 --direct=$DIO --numjobs=2
  rm -f $d/fio.*
 done; done
fi
# ---- sysbench fileio (LUKS)
if want fileio && mountpoint -q /mnt/lbench; then
 cd /mnt/lbench; sysbench fileio --file-total-size=1G --file-num=8 prepare >/dev/null 2>&1
 for r in $(seq $REPS); do for m in seqrd seqwr rndrd rndwr rndrw; do
   v=$(sysbench fileio --file-total-size=1G --file-num=8 --file-test-mode=$m --time=10 --threads=4 --file-fsync-freq=0 run 2>&1 | awk '/^ *(read|written), MiB\/s/{s+=$3} END{print s}'); rec fileio-luks $m $r "$v" MiB/s; done; done
 sysbench fileio --file-total-size=1G --file-num=8 cleanup >/dev/null 2>&1; cd /
fi
# ---- openssl
if want openssl; then
 for r in $(seq $REPS); do
  for alg in aes-256-gcm chacha20-poly1305 sha256 sha512 rsa2048 ed25519; do
   out=$(openssl speed -seconds 3 -bytes 8192 -evp $alg 2>&1 | tail -3); 
   case $alg in rsa2048|ed25519) out=$(openssl speed -seconds 3 $alg 2>&1 | tail -3);
       v=$(openssl speed -seconds 3 $alg 2>&1 | awk '/sign\/s/{f=1;next} f{print $(NF-1); exit}'); rec openssl $alg-sign $r "$v" ops/s;;
       *) v=$(echo "$out" | awk 'tolower($1) ~ /^(aes|chacha|sha)/ && $NF ~ /k$/ {v=$NF; gsub(/k/,"",v); r=v} END{print r}'); rec openssl $alg-8k $r "$v" kB/s;; esac
  done
  for alg in aes-256-gcm sha256; do v=$(openssl speed -seconds 3 -multi $NCPU -bytes 8192 -evp $alg 2>&1 | tail -1 | awk '{v=$NF; gsub(/k/,"",v); print v}'); rec openssl $alg-8k-multi$NCPU $r "$v" kB/s; done
 done
fi
# ---- compression on a fixed corpus
if want compress; then
 if [ ! -f $T/corpus.tar ]; then cp /mnt/s/src/corpus.tar $T/corpus.tar 2>/dev/null || echo "no corpus" | tee -a $OUT.log; fi
 CS=$(stat -c %s $T/corpus.tar)
 tm() { local s e; s=$(date +%s.%N); "$@" > /dev/null; e=$(date +%s.%N); echo "$e - $s" | bc -l 2>/dev/null || python3 -I -c "print($e-$s)"; }
 tmp() { python3 -I - "$@" <<'PY'
import subprocess,sys,time
t=time.perf_counter(); subprocess.run(sys.argv[1:],stdout=subprocess.DEVNULL,stdin=open("/var/tmp/perf/corpus.tar","rb") if "<corpus" in sys.argv else None,check=False); print("%.3f"%(time.perf_counter()-t))
PY
 }
 for r in $(seq $REPS); do
  for spec in "xz-6:xz -T1 -6 -c" "xz-9:xz -T1 -9 -c" "zstd-3:zstd -T1 -3 -c" "zstd-19:zstd -T1 -19 -c" "gzip-6:gzip -6 -c" "bzip2-9:bzip2 -9 -c" "lz4-1:lz4 -1 -c" "brotli-5:brotli -5 -c"; do
   n=${spec%%:*}; c=${spec#*:}; command -v ${c%% *} >/dev/null || continue
   s=$(python3 -I - $T $c <<'PY'
import subprocess,sys,time,os
T=sys.argv[1]; cmd=sys.argv[2:]
t=time.perf_counter(); out=subprocess.run(cmd,stdin=open(T+"/corpus.tar","rb"),stdout=open(T+"/c.out","wb")).returncode; dt=time.perf_counter()-t
print("%.3f %d"%(dt,os.path.getsize(T+"/c.out")))
PY
)
   dt=${s% *}; sz=${s#* }; rec compress $n-comp $r "$(python3 -I -c "print(round($CS/1048576/$dt,1))")" MiB/s; rec compress $n-ratio $r "$(python3 -I -c "print(round($CS/$sz,3))")" x
   d=$(python3 -I - $T ${c%% *} <<'PY'
import subprocess,sys,time
T=sys.argv[1]; p=sys.argv[2]
flag={"xz":["xz","-dc"],"zstd":["zstd","-dc"],"gzip":["gzip","-dc"],"bzip2":["bzip2","-dc"],"lz4":["lz4","-dc"],"brotli":["brotli","-dc"]}[p]
t=time.perf_counter(); subprocess.run(flag,stdin=open(T+"/c.out","rb"),stdout=subprocess.DEVNULL); print("%.3f"%(time.perf_counter()-t))
PY
)
   rec compress $n-decomp $r "$(python3 -I -c "print(round($CS/1048576/$d,1))")" MiB/s
  done
 done
fi
# ---- python / sqlite
if want python; then
 for r in $(seq $REPS); do
  v=$(python3 -I /mnt/s/scripts/pybench.py 2>&1); echo "$v" | while read -r k val; do [ -n "$k" ] && rec python $k $r "$val" s; done
  v=$(python3 -I /mnt/s/scripts/sqlbench.py 2>&1); echo "$v" | while read -r k val; do [ -n "$k" ] && rec sqlite $k $r "$val" s; done
  v=$(hyperfine -N --warmup 20 --runs 200 --export-json $T/h.json 'python3 -I -c pass' >/dev/null 2>&1; python3 -I -c "import json;h=json.load(open('$T/h.json'))['results'][0];sm=h['summary'];m=sm.get('time',next(iter(sm.values())))['mean'];print(round(m*1000,2))"); rec python startup-I $r "$v" ms
 done
fi
# ---- process spawn
if want spawn; then
 for r in $(seq $REPS); do
  hyperfine -N --warmup 200 --runs 3000 --export-json $T/h.json /usr/bin/true >/dev/null 2>&1; rec spawn true $r "$(python3 -I -c "import json;h=json.load(open('$T/h.json'))['results'][0];sm=h['summary'];m=sm.get('time',next(iter(sm.values())))['mean'];print(round(m*1e6,1))")" us
  hyperfine --warmup 50 --runs 1000 --export-json $T/h.json 'true' >/dev/null 2>&1; rec spawn sh-c-true $r "$(python3 -I -c "import json;h=json.load(open('$T/h.json'))['results'][0];sm=h['summary'];m=sm.get('time',next(iter(sm.values())))['mean'];print(round(m*1e6,1))")" us
 done
fi
# ---- gcc compile (zstd lib + cli), -j4
if want gcc && command -v gcc >/dev/null; then
 for r in $(seq $REPS); do
  rm -rf $T/zstd; mkdir -p $T/zstd; tar -C $T/zstd -xf /mnt/s/src/zstd-1.6.0.tar.zst --strip-components=1 2>/dev/null; cd $T/zstd
  files=$(ls lib/common/*.c lib/compress/*.c lib/decompress/*.c lib/dictBuilder/*.c programs/*.c 2>/dev/null)
  s=$(date +%s.%N)
  echo $files | tr ' ' '\n' | xargs -P4 -I{} sh -c 'gcc -O2 -w -DZSTD_MULTITHREAD -Ilib -Ilib/common -Iprograms -c {} -o $(echo {} | tr / _).o' 2>$T/gcc.err
  e=$(date +%s.%N); rec gcc zstd-O2-j4 $r "$(python3 -I -c "print(round($e-$s,2))")" s
  cd /; rm -rf $T/zstd
 done
fi
# ---- stress-ng bogo ops (10 s each, metrics)
if want stressng; then
 for r in $(seq $REPS); do
  for st in cpu matrix vm malloc pthread switch pipe fork exec memcpy qsort hash str mmap futex sem; do
   o=$(stress-ng --$st $NCPU --timeout 10s --metrics-brief 2>&1 | awk -v s=$st '$0 ~ ("stress-ng: metrc: .* "s" ") || ($0 ~ /metrc/ && $5==s){print}' | tail -1)
   v=$(echo "$o" | awk '{print $(NF-3)}'); [ -n "$o" ] && rec stressng $st $r "$(echo "$o" | awk '{print $(NF-4)}')" bogo-ops/s-real || rec stressng $st $r FAIL -
  done
 done
fi
# ---- hardened_malloc vs glibc malloc (only where the library exists)
if want malloc; then
 HM=$(ls /usr/lib/libhardened_malloc*.so /usr/lib/libhardened_malloc.so 2>/dev/null | head -1)
 if [ -n "$HM" ]; then
  for r in $(seq $REPS); do
   for mode in glibc hardened; do
    if [ $mode = hardened ]; then export LD_PRELOAD=$HM; else unset LD_PRELOAD; fi
    v=$(python3 -I /mnt/s/scripts/pybench.py 2>&1 | awk '$1=="alloc-dicts"{print $2}'); rec malloc-$mode py-alloc $r "$v" s
    o=$(stress-ng --malloc $NCPU --malloc-bytes 64k --timeout 10s --metrics-brief 2>&1 | awk '/metrc/ && $5=="malloc"{print $(NF-4)}' | tail -1); rec malloc-$mode stressng-malloc $r "$o" bogo-ops/s
    v=$(python3 -I /mnt/s/scripts/sqlbench.py 2>&1 | awk '$1=="insert"{print $2}'); rec malloc-$mode sqlite-insert $r "$v" s
    v=$( { /usr/bin/time -f %e xz -T1 -6 -c $T/corpus.tar > /dev/null; } 2>&1 | tail -1); rec malloc-$mode xz-6 $r "$v" s
    unset LD_PRELOAD
   done
  done
 else echo "no hardened_malloc library found" | tee -a $OUT.log; fi
fi
umount /mnt/lbench 2>/dev/null; cryptsetup close benchluks 2>/dev/null
echo "perf done $(date -u +%FT%TZ)" | tee -a $OUT.log
