#!/bin/bash
# T05-AC-5: while the throttle holds for a soft reason, a priority issue's triage, an adoption step whose adoption issue is
# priority, and a feedback session of a node PR whose node resolves a priority issue each start; the same units with no
# priority do not. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Six loops at once,
# each over its own repository o/<tag>; <x>a has the priority label on the unit's home issue, <x>b does not.
#   tri*: issue #31 labelled noodlebot (the owner's), its triage     ado*: no graph on main, the adoption's issue #41
#   fb*:  node F01 resolves #11, its PR #50 is open with a pending FEEDBACK.md
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in tria trib; do
	t5new $t "N01:0"
	[ $t = tria ] && t5issue $t 31 noodlebot,noodlebot-priority || t5issue $t 31 noodlebot
	t5soft7 $t
done
for t in adoa adob; do
	t5new $t "N01:0" nograph
	[ $t = adoa ] && t5issue $t 41 noodlebot-priority || t5issue $t 41 ""
	t5file $t adopt/scaffold/issue 41   # as report.py records the adoption's issue in each of its units' folders
	t5soft5 $t
done
for t in fba fbb; do
	t5new $t "F01:11"
	[ $t = fba ] && t5issue $t 11 noodlebot-priority || t5issue $t 11 ""
	t5branch $t F01
	t5file $t node/F01/FEEDBACK.md "PR: 50"
	printf '50 node/F01-u-F01 oid50 true MERGEABLE\n' >"$T5/$t/forge/open.tsv"
	t5soft7 $t
done
for t in tria trib adoa adob fba fbb; do t5loop $t; done

# a priority start line of the unit, whatever it calls the unit
t5anyprio() { grep -q 'priority start despite' "$(t5log "$1")" 2>/dev/null; }
# the first thing every loop says: the throttle holds
for t in tria trib adoa adob fba fbb; do
	t5ok $t "T05-AC-5 setup ($t): the throttle engages" wait_until 8 grep -q "throttle engaged" "$(t5log $t)"
done

t5ok tria "T05-AC-5: a priority issue's triage starts while the throttle holds (a session of t31)" wait_until 15 t5ran tria t31
t5ok tria "T05-AC-5: its start is in the status log with a priority start line" wait_until 3 t5anyprio tria
t5ok adoa "T05-AC-5: an adoption step whose adoption issue is priority starts while the throttle holds (an adopt session)" wait_until 6 t5ran adoa adopt
t5ok adoa "T05-AC-5: its start is in the status log with a priority start line" wait_until 3 t5anyprio adoa
t5ok fba "T05-AC-5: a feedback session of a node PR whose node resolves a priority issue starts while the throttle holds (fb50)" wait_until 6 t5ran fba fb50
t5ok fba "T05-AC-5: its start is in the status log with a priority start line" wait_until 3 t5anyprio fba

for t in trib adoa adob fba fbb tria; do wait_ticks 3 "$(t5state $t)"; done
t5ok trib "T05-AC-5: the same triage with no priority does not start within 3 ticks" t5notran trib t31
t5ok trib "T05-AC-5: and no node starts for it either (no priority start line)" t5noprio trib
t5ok adob "T05-AC-5: the same adoption step with no priority does not start within 3 ticks" t5notran adob adopt
t5ok adob "T05-AC-5: and the status log has no priority start line" t5noprio adob
t5ok fbb "T05-AC-5: the same feedback session with no priority does not start within 3 ticks" t5notran fbb fb50
t5ok fbb "T05-AC-5: and the status log has no priority start line" t5noprio fbb
t5ok tria "T05-AC-5: the priority triage started once, and no node of that repository (N01, no issue) started" sh -c "[ \"\$(grep -c ' t31\$' '$T5/tria/starts.log')\" = 1 ] && ! grep -q ' N01\$' '$T5/tria/starts.log'"
t5ok adoa "T05-AC-5: the priority adoption started once" test "$(t5nruns adoa adopt)" = 1
t5ok fba "T05-AC-5: the priority feedback session started once" test "$(t5nruns fba fb50)" = 1

loop_end
