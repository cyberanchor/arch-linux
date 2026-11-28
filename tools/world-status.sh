#!/bin/bash
# Short status of the world rebuild.
W=${W:-/srv/hardarch/world}
total=$(wc -l < "$W/bases.txt")
cnt() { cat "$W"/status/* 2>/dev/null | awk -v s="$1" '$1==s' | wc -l; }
ok=$(cnt ok); fb=$(cnt fallback); fail=$(cnt fail); wait=$(cnt waiting-patch); bld=$(cnt building); rq=$(cnt requeued-heavy); nf=$(cnt nofetch)
pend=$((total-ok-fb-fail-wait-bld-rq-nf))
echo "snapshot $(cat $W/SNAPSHOT 2>/dev/null)  total=$total  ok=$ok fallback=$fb fail=$fail building=$bld waiting-patch=$wait requeued=$rq nofetch=$nf pending=$pend"
now=$(date +%s); st=$(cat "$W/run.start" 2>/dev/null || echo $now); done_n=$((ok+fb+fail))
if [ $done_n -gt 0 ]; then
  el=$((now-st)); left=$((pend+bld+rq)); echo "elapsed $((el/60)) min; rough ETA $(( el*left/done_n/60 )) min (naive: elapsed/done * left; heavy builds skew it)"; fi
echo "heavy queue: $(wc -l < $W/q/heavy.q 2>/dev/null) +defer $(wc -l < $W/q/defer.q 2>/dev/null); light queue: $(wc -l < $W/q/light.q 2>/dev/null)"
echo "building now:"; for f in "$W"/status/*; do [ -f "$f" ] || continue; read -r s a b v lane t0 < "$f"; [ "$s" = building ] && echo "  $(basename $f) $v [$lane] $(( (now-t0)/60 )) min"; done
echo "fallbacks:   $(for f in "$W"/status/*; do grep -q '^fallback' "$f" 2>/dev/null && printf '%s ' "$(basename $f)"; done)"
echo "last failures:"; ls -t "$W"/status/ 2>/dev/null | while read -r b; do grep -q '^fail' "$W/status/$b" && echo "  $b: $(cat $W/status/$b)  | $(grep -m1 -E 'ERROR|error:' $W/reasons/$b.txt 2>/dev/null | cut -c1-100)"; done | head -8
nu=$(cat "$W"/shstk/*.unmarked 2>/dev/null | wc -l); np=$(for f in "$W"/shstk/*.unmarked; do [ -s "$f" ] && echo x; done 2>/dev/null | wc -l)
echo "SHSTK: $nu unmarked ELF files in $np pkgbases (lists: $W/shstk/<pkgbase>.unmarked)"
