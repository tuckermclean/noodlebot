#!/bin/bash
# T05-AC-5 (adopt): while the throttle holds for a soft reason, an adoption step whose adoption issue is priority starts; the same unit with no priority does not.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. Two loops at once, each over its own repository o/<tag>; <tag>a has the priority label on the unit's home issue, <tag>b does not.
#   ado*: no graph on main, the adoption's issue #41
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in adoa adob; do
	t5new $t "N01:0" nograph
	[ $t = adoa ] && t5issue $t 41 noodlebot-priority-no-throttle || t5issue $t 41 ""
	t5file $t adopt/scaffold/issue 41   # as report.py records the adoption's issue in each of its units' folders
	t5soft5 $t
done
for t in adoa adob; do t5loop $t; done

# a priority start line of the unit, whatever it calls the unit
t5anyprio() { grep -q 'no-throttle start despite' "$(t5log "$1")" 2>/dev/null; }

for t in adoa adob; do
	t5ok $t "T05-AC-5 setup ($t): the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"
done

t5ok adoa "T05-AC-5: an adoption step whose adoption issue is priority starts while the throttle holds (an adopt session)" wait_until 15 t5ran adoa adopt
t5ok adoa "T05-AC-5: its start is in the status log with a no-throttle start line" wait_until 15 t5anyprio adoa

for t in adob adoa; do wait_ticks 3 "$(t5state $t)"; done
t5ok adob "T05-AC-5: the same adoption step with no priority does not start within 3 ticks" t5notran adob adopt
t5ok adob "T05-AC-5: and the status log has no priority start line" t5noprio adob
t5ok adoa "T05-AC-5: the priority adoption started once" test "$(t5nruns adoa adopt)" = 1

loop_end
