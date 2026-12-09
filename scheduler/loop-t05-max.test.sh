#!/bin/bash
# T05-AC-7 (SCHED_MAX, throttle holding): a priority unit counts toward SCHED_MAX and is refused by a full machine budget: with either full it does not start,
# the status log says it waits once, and it starts at the first tick after a slot frees, ahead of non-priority waiting units.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. One loop over its own repository o/caph: graph N01 (resolves #20, not priority), P01 (#11, labelled at 09:00), P02 (#12, labelled at 10:00).
#   caph: SCHED_MAX=1, the 7-day pace holds
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in caph; do
	t5new $t "N01:20 P01:11 P02:12"
	t5issue $t 11 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
	t5issue $t 12 noodlebot-priority-no-throttle 2026-11-30T10:00:00Z
	t5issue $t 20 ""
done
t5soft7 caph
t5loop caph SCHED_MAX=1

# t5waits <tag> <ID>: how many status lines of the unit (its own text) say, naming priority, that it waits (not that it started)
t5waits() { t5own "$1" "$2" | grep -i 'priority' | grep -iE 'wait|SCHED_MAX|machine budget|not started' | grep -vic 'start despite'; }
t5waits_ge1() { [ "$(t5waits "$@")" -ge 1 ]; }
t5ended() { grep -q "session $2 ended" "$(t5log "$1")" 2>/dev/null; }
# SCHED_MAX, the throttle holding (soft)
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: the first priority node starts (P01)" wait_until 15 t5ran caph P01
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: its start is a no-throttle start" wait_until 15 t5nt_has caph P01 '7-day window'
wait_ticks 3 "$(t5state caph)"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the second priority node does not start with SCHED_MAX 1 full (no session of P02)" t5notran caph P02
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): nor does the node whose issue is not priority" t5notran caph N01
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the status log says P02 waits, once, over those ticks" test "$(t5waits caph P02)" = 1
touch "$T5/caph/end.P01"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: P01's session ends and the loop sees it" wait_until 15 t5ended caph P01
t5freed=$(t5ticks caph)   # ticks begun when the loop has seen the session end (the slot is free); the first tick after it is tick t5freed+1
wait_ticks 2 "$(t5state caph)"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): at the first tick after the slot frees, P02 starts" t5ran caph P02
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): its start is a no-throttle start" t5nt_has caph P02 '7-day window'
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the node whose issue is not priority still has not started" t5notran caph N01

t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding), in ticks: P02 starts no later than the first tick after the slot frees (tick $((t5freed + 1)); started in tick $(t5startick caph P02))" t5tick_le caph P02 $((t5freed + 1))

# the anchor from P01's end itself (the mtime of its session.rc, written when the session exits; S15 reaps it at the next tick), not from the poll that saw it
t5endtick=$(t5tickof caph "$(stat -c %.9Y "$(t5state caph)/node/P01/session.rc")")
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding), in ticks from P01's session.rc: P02 starts no later than the tick after P01 ended (tick $((t5endtick + 1)); started in tick $(t5startick caph P02))" t5tick_le caph P02 $((t5endtick + 1))

loop_end
