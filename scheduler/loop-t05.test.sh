#!/bin/bash
# T05: a ready node whose spec resolves a priority issue starts while the throttle holds for a soft reason (the 7-day pace,
# the 5-hour projection), a ready node whose issue is not priority does not (T05-AC-4); nothing starts for priority while a
# window is rejected (T05-AC-6). Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh).
# Three loops at once, each over its own repository o/<tag>: graph N01 (resolves #20, not priority), P01 (resolves #11, an open
# issue the owner labelled noodlebot-priority); another repository's session log holds the reading.
#   h7: the 7-day pace holds      h5: the 5-hour projection holds      rj: the 5-hour window is rejected (hard)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in h7 h5 rj; do
	t5new $t "N01:20 P01:11"
	t5issue $t 11 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
	t5issue $t 20 ""
done
t5soft7 h7; t5soft5 h5; t5rej rj
for t in h7 h5 rj; do t5loop $t; done

# T05-AC-4: the 7-day pace holds
t5ok h7 "T05-AC-4 setup (7-day pace): the throttle engages for the 7-day window" wait_until 15 grep -q 'throttle engaged.*7-day window' "$(t5log h7)"
t5ok h7 "T05-AC-4 (7-day pace): the ready node whose issue is priority starts (a session of P01)" wait_until 15 t5ran h7 P01
t5ok h7 "T05-AC-4 (7-day pace): its start is in the status log" wait_until 15 t5began h7 P01
t5ok h7 "T05-AC-4 (7-day pace): the status log has 'P01: no-throttle start despite 7-day window ...'" wait_until 15 t5nt_has h7 P01 '7-day window'
t5ok h7 "T05-AC-4 (7-day pace), in ticks: P01 starts in tick 1, the tick whose reading first holds (started in tick $(t5startick h7 P01))" t5tick_le h7 P01 1
wait_ticks 3 "$(t5state h7)"
t5ok h7 "T05-AC-4 (7-day pace): the ready node whose issue is not priority does not start within 3 ticks (no session of N01)" t5notran h7 N01
t5ok h7 "T05-AC-4 (7-day pace): nor is it logged as started" test -z "$(t5sline h7 N01)"
t5ok h7 "T05-AC-4 (7-day pace): the priority node started once (one session)" test "$(t5nruns h7 P01)" = 1

# T05-AC-4: the 5-hour projection holds
t5ok h5 "T05-AC-4 setup (5-hour projection): the throttle engages for the 5-hour projection" wait_until 15 grep -q 'throttle engaged.*5-hour window projected' "$(t5log h5)"
t5ok h5 "T05-AC-4 (5-hour projection): the ready node whose issue is priority starts (a session of P01)" wait_until 15 t5ran h5 P01
t5ok h5 "T05-AC-4 (5-hour projection): its start is in the status log" wait_until 15 t5began h5 P01
t5ok h5 "T05-AC-4 (5-hour projection): the status log has 'P01: no-throttle start despite 5-hour window ...'" wait_until 15 t5nt_has h5 P01 '5-hour window'
t5ok h5 "T05-AC-4 (5-hour projection), in ticks: P01 starts in tick 1, the tick whose reading first holds (started in tick $(t5startick h5 P01))" t5tick_le h5 P01 1
wait_ticks 3 "$(t5state h5)"
t5ok h5 "T05-AC-4 (5-hour projection): the ready node whose issue is not priority does not start within 3 ticks" t5notran h5 N01
t5ok h5 "T05-AC-4 (5-hour projection): nor is it logged as started" test -z "$(t5sline h5 N01)"

# T05-AC-6: a rejected 5-hour window (hard): the priority node does not start
t5ok rj "T05-AC-6 setup: the throttle engages for the rejected window" wait_until 15 grep -q 'throttle engaged.*five-hour window rejected' "$(t5log rj)"
t5ok rj "T05-AC-6 setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has rj '"number": 11'
wait_ticks 3 "$(t5state rj)"
t5ok rj "T05-AC-6: the priority node does not start within 3 ticks (no session of P01)" t5notran rj P01
t5ok rj "T05-AC-6: nor is it logged as started" test -z "$(t5sline rj P01)"
t5ok rj "T05-AC-6: the node whose issue is not priority does not start either" t5notran rj N01
t5ok rj "T05-AC-6: the status log has no priority start line" t5noprio rj

loop_end
