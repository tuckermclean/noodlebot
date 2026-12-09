#!/bin/bash
# T05-AC-8: two priority issues' ready nodes start in the order the owner labelled the issues, with the throttle holding and with
# it open. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Two loops at once over their
# own repositories o/ordh (the 7-day pace holds) and o/ordo (nothing holds). Graph: N01 (resolves #20, not priority), P01
# (resolves #11, labelled at 10:00), P02 (resolves #12, labelled at 09:00): the owner's order (P02, P01) is neither the
# graph's order nor the issue numbers' nor the IDs'.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in ordh ordo; do
	t5new $t "N01:20 P01:11 P02:12"
	l=noodlebot-priority; [ $t = ordh ] && l=noodlebot-priority-no-throttle   # the soft-hold loop needs the starts: no-throttle; the open one keeps plain priority
	t5issue $t 11 $l 2026-11-30T10:00:00Z
	t5issue $t 12 $l 2026-11-30T09:00:00Z
	t5issue $t 20 ""
done
t5soft7 ordh; t5open ordo
t5loop ordh; t5loop ordo
# t5before <tag> <ID> <ID>: the first one's start event comes before the second's
t5before() { local a b; a=$(t5sline "$1" "$2"); b=$(t5sline "$1" "$3"); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
t5first() { local a b; a=$(grep -n "$2" "$T5/$1/starts.log" | head -n1 | cut -d: -f1); b=$(grep -n "$3" "$T5/$1/starts.log" | head -n1 | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
# t5first_wait: t5first once both sessions are in starts.log (the fake claude writes it a moment after the start event)
t5first_wait() { export T5; wait_until 15 sh -c 'grep -q "$2" "$T5/$1/starts.log" && grep -q "$3" "$T5/$1/starts.log"' _ "$@" && t5first "$@"; }
t5both() { t5began "$1" P01 && t5began "$1" P02; }
t5all() { t5began "$1" P01 && t5began "$1" P02 && t5began "$1" N01; }

t5ok ordh "T05-AC-8 (throttle holding) setup: the throttle engages" wait_until 15 grep -q 'throttle engaged' "$(t5log ordh)"
t5ok ordh "T05-AC-8 (throttle holding): both priority nodes start" wait_until 15 t5both ordh
t5ok ordh "T05-AC-8 (throttle holding): P02, whose issue the owner labelled first, starts before P01" t5before ordh P02 P01
t5ok ordh "T05-AC-8 (throttle holding): and its session started before P01's" t5first_wait ordh ' P02$' ' P01$'
t5ok ordh "T05-AC-8 (throttle holding): both have a no-throttle start line" sh -c "grep -q 'P02: no-throttle start despite' '$(t5log ordh)' && grep -q 'P01: no-throttle start despite' '$(t5log ordh)'"
wait_ticks 3 "$(t5state ordh)"
t5ok ordh "T05-AC-8 (throttle holding): the node whose issue is not priority does not start within 3 ticks" t5notran ordh N01

t5ok ordo "T05-AC-8 (throttle open): the loop starts the nodes (all three)" wait_until 25 t5all ordo
t5ok ordo "T05-AC-8 (throttle open): P02, whose issue the owner labelled first, starts before P01" t5before ordo P02 P01
t5ok ordo "T05-AC-8 (throttle open): both priority nodes start before N01, which comes first in the graph" sh -c "$(declare -f t5before t5sline t5log); T5='$T5'; t5before ordo P01 N01 && t5before ordo P02 N01"
wait_until 15 sh -c "[ \"\$(wc -l < '$T5/ordo/starts.log' 2>/dev/null)\" -ge 3 ]"
t5ok ordo "T05-AC-8 (throttle open): the sessions started in the same order (P02, P01, N01)" sh -c "[ \"\$(awk '{ printf \"%s \", \$2 }' '$T5/ordo/starts.log' | sed 's/ \$//')\" = 'P02 P01 N01' ]"

loop_end
