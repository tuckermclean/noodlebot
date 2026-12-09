#!/bin/bash
# T05 Purpose (review of slice 2, finding 5): priority units start "in the order the owner marked them, whatever their kind (an
# earlier-marked issue's triage goes before a later-marked issue's node)". Part of the end-to-end test of scheduler/loop.sh
# (fixture: testdata/lib/loop-t05.sh). One loop over its own repository o/knd: the 7-day pace holds, SCHED_MAX=1.
#   issue #31 (the owner labelled it noodlebot and noodlebot-priority at 09:00) needs a triage;
#   issue #12 (labelled noodlebot-priority at 10:00) is resolved by the ready node P01.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

t5new knd "P01:12"
t5issue knd 31 noodlebot,noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
t5issue knd 12 noodlebot-priority-no-throttle 2026-11-30T10:00:00Z
t5soft7 knd
t5loop knd SCHED_MAX=1

t5first_key() { head -n1 "$T5/$1/starts.log" | awk '{ print $2 }'; }
t5any() { [ -s "$T5/$1/starts.log" ]; }
t5ok knd "T05 setup: the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log knd)"
t5ok knd "T05 setup: a session starts" wait_until 15 t5any knd
t5ok knd "T05 (kinds): the earlier-marked issue's triage (t31) starts before the later-marked issue's node" test "$(t5first_key knd)" = t31
t5ok knd "T05 (kinds): the node P01 has not started before it (SCHED_MAX 1)" t5notran knd P01

loop_end
