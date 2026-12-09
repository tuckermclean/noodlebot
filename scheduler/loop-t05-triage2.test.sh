#!/bin/bash
# T05-AC-5 / AC-8 (triage, two pending issues; owner-approved amendment bed182b): `issues.py next` picks the oldest-marked priority
# issue that waits for a triage, so a priority issue's triage is not held behind an older issue that is not priority.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Two loops at once, each over its own repository:
#   t2s: the 7-day pace holds (soft)   t2o: nothing holds
# Each: #30 labelled noodlebot (the older), #31 labelled noodlebot and noodlebot-priority, both waiting for a triage.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in t2s t2o; do
	t5new $t "N01:0"
	t5issue $t 30 noodlebot
	l=noodlebot-priority; [ $t = t2s ] && l=noodlebot-priority-no-throttle   # the soft-hold loop needs the start: no-throttle; the open one keeps plain priority
	t5issue $t 31 noodlebot,$l
done
t5soft7 t2s; t5open t2o
t5loop t2s; t5loop t2o

# the first triage session of the repository started: its key
t5first() { grep -E ' t[0-9]+$' "$T5/$1/starts.log" | head -n1 | sed 's/.* //'; }
t5anytri() { [ -n "$(t5first "$1")" ]; }

t5ok t2s "T05-AC-5 setup (soft hold): the throttle engages" wait_until 15 grep -q "throttle engaged" "$(t5log t2s)"
t5ok t2s "T05-AC-5 (two pending issues, soft hold): the priority issue's triage (t31) starts" wait_until 15 t5ran t2s t31
wait_ticks 3 "$(t5state t2s)"
t5ok t2s "T05-AC-5 (two pending issues, soft hold): the older issue's triage (t30) does not start" t5notran t2s t30

t5ok t2o "T05-AC-8 setup (throttle open): a triage starts" wait_until 15 t5anytri t2o
t5ok t2o "T05-AC-8 (two pending issues, throttle open): the priority issue's triage (t31) starts before #30's" test "$(t5first t2o)" = t31

# t2z: SCHED_RAMP=0, throttle open: priority changes nothing (T05 change 4), so a priority.json left from an earlier run, listing #31,
# does not put #31's triage before #30's (#30 the older, both labelled noodlebot only).
t5new t2z "N01:0"
t5issue t2z 30 noodlebot
t5issue t2z 31 noodlebot
t5open t2z
mkdir -p "$(t5state t2z)"
echo '{"issues": [{"number": 31, "marked_at": "2026-11-30T09:00:00Z"}]}' >"$(t5state t2z)/priority.json"
t5loop t2z SCHED_RAMP=0
t5ok t2z "T05-AC-8 setup (SCHED_RAMP=0, a leftover priority.json): a triage starts" wait_until 15 t5anytri t2z
t5ok t2z "T05-AC-8 (SCHED_RAMP=0, a leftover priority.json listing #31): #30's triage starts first, not #31's (saw $(t5first t2z))" test "$(t5first t2z)" = t30

loop_end
