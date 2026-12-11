#!/bin/bash
# T09 Change 2 (as amended by spec PR #379): only a no-throttle NODE pauses a session. A triage, PR update or feedback unit of a no-throttle issue never
# leads to a pause: it keeps T07's behaviour, unchanged (it waits when SCHED_MAX or the machine budget is full). The unit here is a triage (issue 51,
# owner-labelled noodlebot and noodlebot-priority-no-throttle, resolved by no node) under a soft throttle hold (t5soft5). This file is the machine-budget
# half (the SCHED_MAX half is loop-t09-kinds.test.sh; two files keep each under the file budget); its repository is o/t9m:
#   t9m (C01, D01; SCHED_MACHINE_MAX=2, no SCHED_MAX): plain nodes fill the machine budget; the triage waits with a "(machine budget)" line (turn.py
#       took exit 3) and pauses nothing.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh and loop-t09.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX SCHED_PROFILE SCHED_PROFILES
. "$src/testdata/lib/loop-t09.sh"

b=t9m
t5new $b "C01:0 D01:0"
for t in $b; do t5open $t; t9claude $t; done
t5loop $b SCHED_MACHINE_MAX=2
sb=$(t5state $b)

t5ok $b "T09 setup (t9m): the sessions of C01 and D01 run" wait_until 20 sh -c "[ -e '$T9/up.C01' ] && [ -e '$T9/up.D01' ] && [ -e '$sb/node/C01/session.pid' ] && [ -e '$sb/node/D01/session.pid' ]"
# now the throttle holds for a soft reason
for t in $b; do t5soft5 $t; done
for t in $b; do t5ok $t "T09 setup ($t): the throttle engages (soft hold)" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"; done
wait_ticks 2 "$sb"
# the owner's mark: t9m #51
t5issue $b 51 noodlebot,noodlebot-priority-no-throttle
for t in $b; do
	t5ok $t "T09 setup ($t): the loop reads the mark (priority.json lists #51)" wait_until 15 sh -c "grep -q '\"number\": 51' '$(t5state $t)/priority.json'"
done
n1=$(t5ticks $b)
wait_until 25 sh -c "[ \"\$(wc -l <'$T5/$b/forge/ticks')\" -ge $((n1 + 3)) ]"

for p in "$b C01 D01"; do
	set -- $p; t=$1; sd=$(t5state $t)
	t5ok $t "T09-AC-4 ($t): the triage of the no-throttle issue is wanted and held: a 'priority start waits' line" grep -q 'priority start waits' "$(t5log $t)"
	t5ok $t "T09-AC-4 ($t): the triage starts no session (only $2 and $3 ever started, no session.pid of an issue)" sh -c "[ \"\$(wc -l <'$T5/$t/starts.log')\" = 2 ] && ! ls '$sd'/issue/*/session.pid >/dev/null 2>&1"
	t5ok $t "T09-AC-4 ($t): no 'paused for' line anywhere in the status log" test "$(grep -c 'paused for' "$(t5log $t)")" = 0
	t5ok $t "T09-AC-4 ($t): no stopped, paused or paused.last record under any node/ folder" sh -c "! ls '$sd'/node/*/stopped '$sd'/node/*/paused '$sd'/node/*/paused.last >/dev/null 2>&1"
	t5ok $t "T09-AC-4 ($t): $2's and $3's sessions are still running (session.pid, no session.rc)" sh -c "[ -e '$sd/node/$2/session.pid' ] && [ -e '$sd/node/$3/session.pid' ] && [ ! -e '$sd/node/$2/session.rc' ] && [ ! -e '$sd/node/$3/session.rc' ]"
	t5ok $t "T09-AC-4 ($t): and their process groups are alive" sh -c "kill -0 \"-\$(cat '$T9/pg.$2')\" && kill -0 \"-\$(cat '$T9/pg.$3')\""
done
t5ok $b "T09-AC-4: the status log has a 'priority start waits: ... (machine budget)' line once" test "$(t9lines $b 'priority start waits: .*\(machine budget\)')" = 1

loop_end
