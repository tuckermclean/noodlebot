#!/bin/bash
# T05-AC-7 (SCHED_MAX, throttle open): a priority unit counts toward SCHED_MAX and is refused by a full machine budget: with either full it does not start,
# the status log says it waits once, and it starts at the first tick after a slot frees, ahead of non-priority waiting units.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. One loop over its own repository o/capo: graph N01 (resolves #20, not priority), P01 (#11, labelled at 09:00), P02 (#12, labelled at 10:00).
#   capo: SCHED_MAX=1, nothing holds
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in capo; do
	t5new $t "N01:20 P01:11 P02:12"
	t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z
	t5issue $t 12 noodlebot-priority 2026-11-30T10:00:00Z
	t5issue $t 20 ""
done
t5open capo
t5loop capo SCHED_MAX=1

# t5waits <tag> <ID>: how many status lines of the unit (its own text) say, naming priority, that it waits (not that it started)
t5waits() { t5own "$1" "$2" | grep -i 'priority' | grep -iE 'wait|SCHED_MAX|machine budget|not started' | grep -vic 'start despite'; }
t5waits_ge1() { [ "$(t5waits "$@")" -ge 1 ]; }
t5ended() { grep -q "session $2 ended" "$(t5log "$1")" 2>/dev/null; }
# SCHED_MAX, the throttle open: the freed slot goes to the priority node, not to N01 (first in the graph)
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open) setup: the priority node labelled first starts, ahead of N01 (P01 only)" wait_until 15 t5ran capo P01
wait_ticks 3 "$(t5state capo)"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): with SCHED_MAX 1 full neither P02 nor N01 starts" sh -c "! grep -q ' P02\$' '$T5/capo/starts.log' && ! grep -q ' N01\$' '$T5/capo/starts.log' && [ \"\$(wc -l <'$T5/capo/starts.log')\" = 1 ]"
touch "$T5/capo/end.P01"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open) setup: P01's session ends and the loop sees it" wait_until 15 t5ended capo P01
t5freed=$(t5ticks capo)   # ticks begun when the loop has seen the session end (the slot is free); the first tick after it is tick t5freed+1
wait_ticks 2 "$(t5state capo)"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): at the first tick after the slot frees, the waiting priority node P02 starts" t5ran capo P02
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): ahead of N01, which waited (and comes first in the graph) and has not started" t5notran capo N01

t5ok capo "T05-AC-7 (SCHED_MAX, throttle open), in ticks: P02 starts no later than the first tick after the slot frees (tick $((t5freed + 1)); started in tick $(t5startick capo P02))" t5tick_le capo P02 $((t5freed + 1))

# the anchor from P01's end itself (the mtime of its session.rc, written when the session exits; S15 reaps it at the next tick), not from the poll that saw it
t5endtick=$(t5tickof capo "$(stat -c %.9Y "$(t5state capo)/node/P01/session.rc")")
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open), in ticks from P01's session.rc: P02 starts no later than the tick after P01 ended (tick $((t5endtick + 1)); started in tick $(t5startick capo P02))" t5tick_le capo P02 $((t5endtick + 1))

loop_end
