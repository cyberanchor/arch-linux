#!/bin/bash
# guest, as the unprivileged user: seeds + fuzz run.  usage: run-fuzz.sh SECONDS_PER_TARGET [only-list]
SEC=${1:-120}; ONLY=${2:-}
H=${H:-$HOME/st}; O=$HOME/fuzzout; rm -rf $O $HOME/seeds; mkdir -p $O /tmp/fz-gnupg; chmod 700 /tmp/fz-gnupg
[ -d $HOME/seeds ] || bash $H/mkseeds.sh $HOME/seeds > $O/seeds.log 2>&1
cat $O/seeds.log | tail -3
python3 -I $H/fuzz.py --targets $H/targets.json --seeds $HOME/seeds --out $O --seconds $SEC --work $HOME/fzwork --jobs 4 --timeout 10 ${ONLY:+--only $ONLY} 2>&1 | tee -a $O/fuzz.log
