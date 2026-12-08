#!/bin/bash
# T05-AC-5 (feedback): while the throttle holds for a soft reason, a feedback session of a node PR whose node resolves a priority issue starts; the same unit with no priority does not.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. Two loops at once, each over its own repository o/<tag>; <tag>a has the priority label on the unit's home issue, <tag>b does not.
#   fb*:  node F01 resolves #11, its PR #50 is open with a pending FEEDBACK.md
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in fba fbb; do
	t5new $t "F01:11"
	[ $t = fba ] && t5issue $t 11 noodlebot-priority-no-throttle || t5issue $t 11 ""
	t5branch $t F01
	t5file $t node/F01/FEEDBACK.md "PR: 50"
	printf '50 node/F01-u-F01 oid50 true MERGEABLE\n' >"$T5/$t/forge/open.tsv"
	t5soft7 $t
done
for t in fba fbb; do t5loop $t; done

# a priority start line of the unit, whatever it calls the unit
t5anyprio() { grep -q 'no-throttle start despite' "$(t5log "$1")" 2>/dev/null; }

for t in fba fbb; do
	t5ok $t "T05-AC-5 setup ($t): the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"
done

t5ok fba "T05-AC-5: a feedback session of a node PR whose node resolves a priority issue starts while the throttle holds (fb50)" wait_until 15 t5ran fba fb50
t5ok fba "T05-AC-5: its start is in the status log with a no-throttle start line" wait_until 15 t5anyprio fba

for t in fbb fba; do wait_ticks 3 "$(t5state $t)"; done
t5ok fbb "T05-AC-5: the same feedback session with no priority does not start within 3 ticks" t5notran fbb fb50
t5ok fbb "T05-AC-5: and the status log has no priority start line" t5noprio fbb
t5ok fba "T05-AC-5: the priority feedback session started once" test "$(t5nruns fba fb50)" = 1

loop_end
