#!/bin/bash
# Run every fullcheck group as root on an installed hardarch system (or the QEMU test VM) and print PASS/FAIL/SKIP.
# usage: run-all.sh [group-glob]   e.g. run-all.sh 'g0[1-3]*'     (default: all except g13-gui, which needs the desktop session)
# Needs: root in the real configuration (SELinux Enforcing, sysadm_r). Groups that need extra setup say so in their SKIP lines
# (g09: a disk labelled fcrepo holding a copy of the repo; g13-gui: run from a root shell while the XFCE session of the test user is up).
D=$(cd "$(dirname "$0")" && pwd); G=${1:-g[0-9]*}
mkdir -p /var/tmp/fc-out
for f in $D/$G.sh; do n=$(basename $f .sh); [ "$n" = g13-gui ] && [ -z "$1" ] && continue; echo "######## $n"; bash $f 2>&1 | tee /var/tmp/fc-out/$n.log | grep -vE '^(PASS|INFO)' ; done
