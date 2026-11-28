#!/bin/bash
# Second heavy lane for a running world-run.sh: optionally builds the given pkgbases first (e.g. llvm with more memory),
# then takes packages from the MAIN run's heavy/defer queues (same flock protocol as world-run.sh's pop(), so the two
# lanes never get the same package) and builds each through world-run.sh with a separate queue dir.
# usage (tmux): tools/world-lane2.sh [first-pkgbase ...]     env: MEM/SWAP (default 11g/16g), FIRST_MEM/FIRST_SWAP (16g/22g)
W=${W:-/srv/hardarch/world}
WT=${WT:-$(cd "$(dirname "$0")/.." && pwd)}
MQ=${MQ:-$W/q}                 # main run's queue dir
Q2=${Q2:-$W/q-h2}
MEM=${MEM:-11g}; SWAP=${SWAP:-16g}
FIRST_MEM=${FIRST_MEM:-16g}; FIRST_SWAP=${FIRST_SWAP:-22g}
pop() { local q=$1 line; exec 9>"$q.lock"; flock 9; line=$(head -n1 "$q"); [ -n "$line" ] && sed -i 1d "$q"; flock -u 9; exec 9>&-; echo "$line"; }
one() { # pkgbase mem swap: one lane (light lane with heavy memory; world-run's last-chance heavy worker covers HEAVY-list names)
  Q=$Q2 LIGHT_LANES=1 NO_HEAVY=1 LIGHT_MEM=$2 LIGHT_SWAP=$3 HEAVY_MEM=$2 HEAVY_SWAP=$3 WT=$WT "$WT/tools/world-run.sh" "$1"
}
for b in "$@"; do rm -f "$W/status/$b"; one "$b" "$FIRST_MEM" "$FIRST_SWAP"; done
while :; do
  line=$(pop "$MQ/heavy.q"); [ -z "$line" ] && line=$(pop "$MQ/defer.q")
  if [ -z "$line" ]; then [ -s "$MQ/light.q" ] && { sleep 60; continue; }; break; fi
  read -r b v <<< "$line"; echo "$(date -u +%FT%TZ) [lane2] took $b $v" >> "$W/run.log"; one "$b" "$MEM" "$SWAP"
done
echo "$(date -u +%FT%TZ) [lane2] finished" >> "$W/run.log"
