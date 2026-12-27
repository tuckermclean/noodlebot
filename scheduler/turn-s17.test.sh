#!/bin/sh
# Tests scheduler/turn.py (S17, review-loop): the unit kind review in the start queue.
#   sh scheduler/turn-s17.test.sh   (make test)
# Interface of turn.py fixed by this test (S17-AC-2):
#   list   accepts kind review; the unit review/<N> maps to state/<repo>/review/<N>/
#   order  a review unit is in the group with triage/update/followup/resumed/adopt (after them when they waited
#          longer, before a fresh node however long the fresh node waited); the starvation limit applies to it
#   budget SCHED_MACHINE_MAX counts a live session under state/*/review/<N>/session.pid; ask gives no turn at the
#          budget and count prints "1 of 1 sessions running on the machine".
# The helpers are in testdata/lib/turn-common.sh; the live "session" is a scratch process of $tmp/S17/run-session.sh.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
. "$src/testdata/lib/kill-own.sh"
mkdir -p "$tmp/S17"
cleanup() { kill_own "$tmp/S17" "$tmp"/S17/pid.*; rm -rf "$tmp"; }
trap cleanup EXIT
fails=0
. "$src/testdata/lib/turn-common.sh"
unset SCHED_MACHINE_MAX SCHED_START_GAP SCHED_STARVE
d=$tmp/S17/d
pidfile() { mkdir -p "$d/state/$1/$2/$3"; echo "$4" >"$d/state/$1/$2/$3/session.pid"; }

# a live process whose command line names run-session.sh (what turn.py counts as a session)
printf 'while :; do sleep 1; done\n' >"$tmp/S17/run-session.sh"
sh "$tmp/S17/run-session.sh" &
sp=$!
echo "$sp" >"$tmp/S17/pid.$sp"
i=0
while [ $i -lt 100 ]; do
	grep -qF "run-session.sh" "/proc/$sp/cmdline" 2>/dev/null && break
	sleep 0.05; i=$((i + 1))
done

reset
hb a "$base"
out=$(printf 'review/7 review - %s\n' "$(w 10)" | T list --root "$d" --repo a --tick 10 --now "$base" 2>&1); rc=$?
if [ $rc = 0 ] && sj "$d/state/a/waiting.json" "[(u['key'], u['kind']) for u in d['units']]" | grep -qF "'review/7', 'review'"; then
	pass "S17-AC-2: turn.py list accepts the kind review and stores the unit review/7"
else
	fail "S17-AC-2: turn.py list accepts the kind review (rc=$rc out=$out)"
fi

# order: triage, update, followup, resumed and adopt waited longer than review, and a fresh node waited longest:
# the review unit comes after the five and before the fresh node.
reset
hb a "$base"
{
	echo "N1 fresh M $(w 900)"
	echo "RV1 review - $(w 100)"
	echo "AD1 adopt - $(w 200)"
	echo "R1 resumed - $(w 300)"
	echo "F1 followup - $(w 400)"
	echo "U1 update - $(w 500)"
	echo "T1 triage - $(w 600)"
} >"$tmp/u.a"
drain 1000 a
if [ "$seq" = "a/T1 a/U1 a/F1 a/R1 a/AD1 a/RV1 a/N1" ]; then
	pass "S17-AC-2: a review unit is ordered after triage, update, followup, resumed and adopt units and before fresh nodes"
else
	fail "S17-AC-2: review order in the start queue: $seq"
fi

# starvation limit applies to a review unit as to any unit: an old review goes first
reset
hb a "$base"
{
	echo "N1 fresh S $(w 500)"
	echo "RV1 review - $(w 2000)"
	echo "T1 triage - $(w 600)"
} | list a 10
ask a "$base" --gap 10 --starve 1000
if [ "$rc" = 0 ] && [ "$key" = "RV1" ] && printf '%s' "$out" | grep -qE '^RV1	turn: review, .*first by the starvation limit'; then
	pass "S17-AC-2: the starvation limit applies to a review unit (an old review unit goes first)"
else
	fail "S17-AC-2: starvation limit on a review unit (rc=$rc key=$key out=$out)"
fi

# machine budget: a live session under review/<N>/session.pid counts; with SCHED_MACHINE_MAX=1 ask gives no turn
reset
hb a "$base"
pidfile a review 7 "$sp"
printf 'RV1 review - %s\n' "$(w 10)" | list a 10
export SCHED_MACHINE_MAX=1
out=$(T ask --root "$d" --repo a --now "$base" --gap 10 --starve 100000 2>&1); rc=$?
if [ "$rc" = 0 ] && [ -z "$out" ] && [ ! -e "$d/state/starts.json" ]; then
	pass "S17-AC-2: with SCHED_MACHINE_MAX=1 and a live review/<N> session ask prints nothing, exit 0"
else
	fail "S17-AC-2: budget full ask with a live review session (rc=$rc out=$out)"
fi
out=$(T count --root "$d" --repo a 2>&1); rc=$?
if [ "$rc" = 0 ] && [ "$out" = "1 of 1 sessions running on the machine" ]; then
	pass "S17-AC-2: count prints '1 of 1 sessions running on the machine' with a live review/<N> session"
else
	fail "S17-AC-2: count with a live review session (rc=$rc out=$out)"
fi
unset SCHED_MACHINE_MAX

[ "$fails" = 0 ] || { echo "$fails failure(s)"; exit 1; }
echo "all passed"
