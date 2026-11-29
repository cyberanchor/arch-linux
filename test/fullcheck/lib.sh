# fullcheck common library. Source it; every check prints PASS/FAIL/SKIP <name>[: reason].
FC_T=${FC_T:-/var/tmp/fc-work}; mkdir -p "$FC_T"; W=$(mktemp -d "$FC_T/w.XXXXXX"); cd "$W" || exit 1
P=0; F=0; S=0
pass(){ echo "PASS $1"; P=$((P+1)); }
fail(){ echo "FAIL $1: ${2:-}" | head -c 600; echo; F=$((F+1)); }
skip(){ echo "SKIP $1: ${2:-}"; S=$((S+1)); }
have(){ command -v "$1" >/dev/null 2>&1; }
# t NAME CMD... : pass when rc==0
t(){ local n=$1; shift; local o; o=$(timeout ${TMO:-60} "$@" 2>&1); local r=$?; [ $r = 0 ] && pass "$n" || fail "$n" "rc=$r $(echo "$o" | tail -3 | tr '\n' '|')"; }
# e NAME EXPECTED CMD... : stdout (trimmed) must equal EXPECTED
e(){ local n=$1 x=$2; shift 2; local o; o=$(timeout ${TMO:-60} "$@" 2>&1); [ "$o" = "$x" ] && pass "$n" || fail "$n" "expected [$x] got [$(echo "$o" | head -c 200 | tr '\n' '|')]"; }
# m NAME REGEX CMD... : output must match ERE
m(){ local n=$1 x=$2; shift 2; local o; o=$(timeout ${TMO:-60} "$@" 2>&1); echo "$o" | grep -Eq -- "$x" && pass "$n" || fail "$n" "no match /$x/ in [$(echo "$o" | head -c 200 | tr '\n' '|')]"; }
# nf NAME CMD... : must FAIL (expected denial)
nf(){ local n=$1; shift; timeout ${TMO:-60} "$@" >/dev/null 2>&1 && fail "$n" "unexpectedly succeeded" || pass "$n"; }
# s NAME SHELLSTRING : run via bash -c, pass if rc 0
s(){ local n=$1; shift; local o; o=$(timeout ${TMO:-60} bash -c "$*" 2>&1); local r=$?; [ $r = 0 ] && pass "$n" || fail "$n" "rc=$r $(echo "$o" | tail -3 | tr '\n' '|')"; }
need(){ for c in "$@"; do have "$c" || return 1; done; }
fin(){ echo "SUMMARY $(basename "$0" .sh) PASS=$P FAIL=$F SKIP=$S"; cd /; rm -rf "$W"; }
