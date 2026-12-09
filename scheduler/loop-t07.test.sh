#!/bin/bash
# T07-AC-3, T07-AC-4, T07-AC-5: under a soft throttle hold a node of a plain noodlebot-priority issue waits (one status line naming
# the window) and no longer starts (T07 change 3); a node of a noodlebot-priority-no-throttle issue starts despite a soft hold, with
# a "no-throttle start despite" line, but not while the 5-hour window is rejected, and starts within 2 ticks once the reading is not
# rejected (T07 change 4). Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh, as it is). Four
# loops at once, each over its own repository o/<tag>:
#   w5: 5-hour projection holds, #11 priority    w7: 7-day pace holds, #11 priority
#   n5: 5-hour projection holds, #11 no-throttle (and #12 priority)    nh: the 5-hour window is rejected, #11 no-throttle
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

# t7nt <tag> <n> [<marked_at>]: open issue n labelled noodlebot-priority-no-throttle by the owner (t5issue writes no event for that label)
t7nt() {
	t5issue "$1" "$2" noodlebot-priority-no-throttle
	python3 -I -c '
import json, sys
f, n, at = sys.argv[1], sys.argv[2], sys.argv[3]
ev = json.load(open(f + "/events.json"))
ev[n] = [{"event": "labeled", "label": {"name": "noodlebot-priority-no-throttle"}, "actor": {"login": "o"}, "created_at": at}]
json.dump(ev, open(f + "/events.json", "w"))' "$T5/$1/forge" "$2" "${3:-2026-11-30T09:00:00Z}"
}
# t7waits <tag> <ID> <regex>: how many of the unit's own status lines match the regex
t7lines() { t5own "$1" "$2" | grep -cE "$3"; }
t7has() { [ "$(t7lines "$@")" -ge 1 ]; }

for t in w5 w7; do
	t5new $t "N01:20 P01:11"
	t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z
	t5issue $t 20 ""
done
t5new n5 "N01:20 P01:11 P02:12"
t7nt n5 11
t5issue n5 12 noodlebot-priority 2026-11-30T08:30:00Z
t5issue n5 20 ""
t5new nh "N01:20 P01:11"
t7nt nh 11
t5issue nh 20 ""
t5soft5 w5; t5soft7 w7; t5soft5 n5; t5rej nh
for t in w5 w7 n5 nh; do t5loop $t; done

# T07-AC-3: the 5-hour projection holds
t5ok w5 "T07-AC-3 setup: the throttle engages for the 5-hour projection" wait_until 15 grep -q 'throttle engaged.*5-hour window projected' "$(t5log w5)"
t5ok w5 "T07-AC-3 setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has w5 '"number": 11'
wait_ticks 3 "$(t5state w5)"
t5ok w5 "T07-AC-3: the ready node of the noodlebot-priority issue does not start within 3 ticks (no session of P01)" t5notran w5 P01
t5ok w5 "T07-AC-3: nor is it logged as started" test -z "$(t5sline w5 P01)"
t5ok w5 "T07-AC-3: the status log has exactly one 'P01: priority start waits: the throttle holds (5-hour window ...' line" test "$(t7lines w5 P01 '^P01: priority start waits: the throttle holds \(5-hour window')" = 1
t5ok w5 "T07-AC-3: the plain node does not start either" t5notran w5 N01

# T07-AC-4: only the 7-day pace holds
t5ok w7 "T07-AC-4 setup: the throttle engages for the 7-day window" wait_until 15 grep -q 'throttle engaged.*7-day window' "$(t5log w7)"
t5ok w7 "T07-AC-4 setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has w7 '"number": 11'
wait_ticks 3 "$(t5state w7)"
t5ok w7 "T07-AC-4: the ready node of the noodlebot-priority issue does not start within 3 ticks (no session of P01)" t5notran w7 P01
t5ok w7 "T07-AC-4: nor is it logged as started" test -z "$(t5sline w7 P01)"
t5ok w7 "T07-AC-4: its one waiting line names the 7-day window" test "$(t7lines w7 P01 '^P01: priority start waits: the throttle holds \(7-day window')" = 1
t5ok w7 "T07-AC-4: it has no other waiting line (exactly one over those ticks)" test "$(t7lines w7 P01 'priority start waits')" = 1

# T07-AC-5: a no-throttle node starts despite a soft hold, a priority node and a plain node do not
t5ok n5 "T07-AC-5 setup: the throttle engages for the 5-hour projection" wait_until 15 grep -q 'throttle engaged.*5-hour window projected' "$(t5log n5)"
t5ok n5 "T07-AC-5: the ready node of the no-throttle issue starts (a session of P01)" wait_until 15 t5ran n5 P01
t5ok n5 "T07-AC-5: its start is in the status log" wait_until 15 t5began n5 P01
t5ok n5 "T07-AC-5: the status log has 'P01: no-throttle start despite 5-hour window ...'" wait_until 5 t7has n5 P01 '^P01: no-throttle start despite 5-hour window'
t5ok n5 "T07-AC-5, in ticks: P01 starts in tick 1, the tick whose reading first holds (started in tick $(t5startick n5 P01))" t5tick_le n5 P01 1
wait_ticks 3 "$(t5state n5)"
t5ok n5 "T07-AC-5: the node of a plain noodlebot-priority issue does not start within 3 ticks (no session of P02)" t5notran n5 P02
t5ok n5 "T07-AC-5: the plain node does not start (no session of N01)" t5notran n5 N01

# T07-AC-5: a rejected 5-hour window holds the no-throttle node too
t5ok nh "T07-AC-5 (rejected) setup: the throttle engages for the rejected window" wait_until 15 grep -q 'throttle engaged.*five-hour window rejected' "$(t5log nh)"
t5ok nh "T07-AC-5 (rejected) setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has nh '"number": 11'
wait_ticks 3 "$(t5state nh)"
t5ok nh "T07-AC-5 (rejected): the no-throttle node does not start within 3 ticks (no session of P01)" t5notran nh P01
t5ok nh "T07-AC-5 (rejected): nor is it logged as started" test -z "$(t5sline nh P01)"
t5ok nh "T07-AC-5 (rejected): the status log has no 'start despite' line" test "$(grep -c 'start despite' "$(t5log nh)")" = 0
t5soft5 nh   # the reading is no longer rejected: the 5-hour projection holds (soft)
t5sw=$(t5ticks nh)
t5ok nh "T07-AC-5 (not rejected) setup: the loop sees the soft 5-hour hold" wait_until 15 grep -q 'throttle engaged.*5-hour window projected' "$(t5log nh)"
t5ok nh "T07-AC-5 (not rejected): the no-throttle node starts (a session of P01)" wait_until 15 t5ran nh P01
t5ok nh "T07-AC-5 (not rejected): its start is in the status log" wait_until 15 t5began nh P01
t5ok nh "T07-AC-5 (not rejected), in ticks: P01 starts within 2 ticks after the switch (tick $((t5sw + 2)) at the latest; started in tick $(t5startick nh P01))" t5tick_le nh P01 $((t5sw + 2))
t5ok nh "T07-AC-5 (not rejected): the status log has 'P01: no-throttle start despite 5-hour window ...'" wait_until 5 t7has nh P01 '^P01: no-throttle start despite 5-hour window'

loop_end
