#!/bin/bash
# Extra lane for MEDIUM packages sitting in the main run's heavy/defer queues: takes only pkgbases listed in ONLY
# (first match in queue order) under the same flock as world-run.sh, builds each via world-run.sh in its own queue dir.
# usage (tmux): ONLY="openssl perl ..." MEM=8g SWAP=12g tools/world-lane3.sh
W=${W:-/srv/hardarch/world}
WT=${WT:-$(cd "$(dirname "$0")/.." && pwd)}
MQ=${MQ:-$W/q}; Q3=${Q3:-$W/q-l3}
MEM=${MEM:-8g}; SWAP=${SWAP:-12g}
ONLY=" ${ONLY:?set ONLY} "
take() { local q=$1 line b; exec 9>"$q.lock"; flock 9
  line=""; while read -r b rest; do case "$ONLY" in *" $b "*) line="$b $rest"; break;; esac; done < "$q"
  [ -n "$line" ] && { b=${line%% *}; sed -i "/^$b /{0,/^$b /d}" "$q"; }
  flock -u 9; exec 9>&-; echo "$line"; }
while :; do
  line=$(take "$MQ/heavy.q"); [ -z "$line" ] && line=$(take "$MQ/defer.q")
  [ -z "$line" ] && break
  read -r b v <<< "$line"; echo "$(date -u +%FT%TZ) [lane3] took $b $v" >> "$W/run.log"
  Q=$Q3 LIGHT_LANES=1 NO_HEAVY=1 LIGHT_MEM=$MEM LIGHT_SWAP=$SWAP HEAVY_MEM=$MEM HEAVY_SWAP=$SWAP WT=$WT "$WT/tools/world-run.sh" "$b"
done
echo "$(date -u +%FT%TZ) [lane3] finished" >> "$W/run.log"
