#!/bin/bash
# T05-AC-5 (triage): while the throttle holds for a soft reason, a priority issue's triage starts; the same unit with no priority does not.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. Two loops at once, each over its own repository o/<tag>; <tag>a has the priority label on the unit's home issue, <tag>b does not.
#   tri*: issue #31 labelled noodlebot (the owner's), its triage
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in tria trib; do
	t5new $t "N01:0"
	[ $t = tria ] && t5issue $t 31 noodlebot,noodlebot-priority-no-throttle || t5issue $t 31 noodlebot
	t5soft7 $t
done
for t in tria trib; do t5loop $t; done

# a priority start line of the unit, whatever it calls the unit
t5anyprio() { grep -q 'no-throttle start despite' "$(t5log "$1")" 2>/dev/null; }

for t in tria trib; do
	t5ok $t "T05-AC-5 setup ($t): the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"
done

t5ok tria "T05-AC-5: a priority issue's triage starts while the throttle holds (a session of t31)" wait_until 15 t5ran tria t31
t5ok tria "T05-AC-5: its start is in the status log with a no-throttle start line" wait_until 15 t5anyprio tria

for t in trib tria; do wait_ticks 3 "$(t5state $t)"; done
t5ok trib "T05-AC-5: the same triage with no priority does not start within 3 ticks" t5notran trib t31
t5ok trib "T05-AC-5: and no node starts for it either (no priority start line)" t5noprio trib
t5ok tria "T05-AC-5: the priority triage started once, and no node of that repository (N01, no issue) started" sh -c "[ \"\$(grep -c ' t31\$' '$T5/tria/starts.log')\" = 1 ] && ! grep -q ' N01\$' '$T5/tria/starts.log'"

loop_end
