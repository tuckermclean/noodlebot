#!/bin/bash
# T05 change 4 (review of slice 2, second round, finding 1): the priority sync runs after the tick's starts, with a timeout of at
# most 30 s, so a slow forge (every priority issue list takes T5_SLOW = 3 s) does not age the heartbeat before turn.py ask (live
# only while the heartbeat is under 3 x SCHED_TICK = 3 s old) and so does not keep the tick's units from starting.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Two loops at once, SCHED_TICK=1,
# T5_SLOW=3; graph N01 (resolves #20, not priority) and P01 (resolves #11, priority):
#   slo: nothing holds: N01 and P01 both start within 15 s     slh: the 7-day pace holds (soft): P01 starts within 15 s
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in slo slh; do
	t5new $t "N01:20 P01:11"
	l=noodlebot-priority; [ $t = slh ] && l=noodlebot-priority-no-throttle   # the soft-hold loop needs the start: no-throttle; the open one keeps plain priority
	t5issue $t 11 $l 2026-11-30T09:00:00Z
	t5issue $t 20 ""
done
t5open slo; t5soft7 slh
t5loop slo T5_SLOW=3; t5loop slh T5_SLOW=3

t5ok slo "T05-AC-7 (slow sync, throttle open) setup: the loop ticks" wait_until 15 t5ticking slo
t5bo() { t5ran slo N01 && t5ran slo P01; }
wait_until 15 t5bo   # one bound of 15 s for both starts
t5ok slo "T05-AC-7 (slow sync, throttle open): N01, not priority, starts within 15 s" t5ran slo N01
t5ok slo "T05-AC-7 (slow sync, throttle open): P01, priority, starts within 15 s" t5ran slo P01
t5ok slh "T05-AC-4 (slow sync, soft hold) setup: the throttle engages" wait_until 15 grep -q 'throttle engaged' "$(t5log slh)"
t5ok slh "T05-AC-4 (slow sync, soft hold): P01, priority, starts within 15 s" wait_until 15 t5ran slh P01

loop_end
