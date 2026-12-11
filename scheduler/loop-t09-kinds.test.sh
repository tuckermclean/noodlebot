#!/bin/bash
# T09 Change 2 (as amended by spec PR #379): only a no-throttle NODE pauses a session. A triage, PR update or feedback unit of a no-throttle issue never
# leads to a pause: it keeps T07's behaviour, unchanged (it waits when SCHED_MAX or the machine budget is full). The unit here is a triage (issue 51,
# owner-labelled noodlebot and noodlebot-priority-no-throttle, resolved by no node) under a soft throttle hold (t5soft5). This file is the SCHED_MAX half
# (the machine-budget half is loop-t09-kinds2.test.sh; two files keep each under the file budget); its repository is o/t9k:
#   t9k (SCHED_MAX=2): plain node A01 runs. The owner marks #52 (the home of node X01) and then #51 no-throttle in one step, with X01's hold lifted: in
#       that tick X01 starts first (priority.json's order) and takes the last slot, the triage was wanted before and now meets the full SCHED_MAX. It waits
#       with T07's line "priority start waits: SCHED_MAX (2) sessions are running" once and pauses nothing: no "paused for" line, no paused record, A01's
#       and X01's sessions still run and no session of the triage starts, within 3 ticks.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh and loop-t09.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX SCHED_PROFILE SCHED_PROFILES
. "$src/testdata/lib/loop-t09.sh"

a=t9k
t5new $a "A01:0 X01:52"
t5file $a node/X01/QUESTION.md "Q1: x"   # X01 is not started (a session of its own left a question) until the owner answers: the file goes later
for t in $a; do t5open $t; t9claude $t; done
t5loop $a SCHED_MAX=2
sa=$(t5state $a)
xsd=$sa/node/X01

t5ok $a "T09 setup (t9k): A01's session runs, X01 (held by its question) has not started" wait_until 20 sh -c "[ -e '$T9/up.A01' ] && [ -e '$sa/node/A01/session.pid' ]"
# now the throttle holds for a soft reason
for t in $a; do t5soft5 $t; done
for t in $a; do t5ok $t "T09 setup ($t): the throttle engages (soft hold)" wait_until 15 grep -q "throttle engaged" "$(t5log $t)"; done
wait_ticks 2 "$sa"
t5ok $a "T09 setup (t9k): X01 has not started, one slot of SCHED_MAX (2) is free" sh -c "[ ! -e '$T9/up.X01' ] && [ ! -e '$xsd/session.pid' ]"
# the owner's marks: t9k #52 (X01's home) before #51 (the triage's), in one step, and X01's hold lifted
python3 -I -c '
import json, sys
f = sys.argv[1]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
for n, at in ((52, "2026-11-30T09:00:00Z"), (51, "2026-11-30T10:00:00Z")):
    labels = ["noodlebot-priority-no-throttle"] + (["noodlebot"] if n == 51 else [])
    iss.append({"number": n, "state": "open", "labels": labels})
    ev[str(n)] = [{"event": "labeled", "label": {"name": l}, "actor": {"login": "o"}, "created_at": at if l != "noodlebot" else "2026-11-30T08:00:00Z"} for l in labels]
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$T5/$a/forge"
rm -f "$xsd/QUESTION.md"
t5ok $a "T09 setup (t9k): X01 (no-throttle) takes the last slot of SCHED_MAX" wait_until 15 sh -c "[ -e '$T9/up.X01' ] && [ -e '$xsd/session.pid' ]"
for t in $a; do
	t5ok $t "T09 setup ($t): the loop reads the mark (priority.json lists #51)" wait_until 15 sh -c "grep -q '\"number\": 51' '$(t5state $t)/priority.json'"
done
n0=$(t5ticks $a)
wait_until 25 sh -c "[ \"\$(wc -l <'$T5/$a/forge/ticks')\" -ge $((n0 + 3)) ]"

for p in "$a A01 X01"; do
	set -- $p; t=$1; sd=$(t5state $t)
	t5ok $t "T09-AC-4 ($t): the triage of the no-throttle issue is wanted and held: a 'priority start waits' line" grep -q 'priority start waits' "$(t5log $t)"
	t5ok $t "T09-AC-4 ($t): the triage starts no session (only $2 and $3 ever started, no session.pid of an issue)" sh -c "[ \"\$(wc -l <'$T5/$t/starts.log')\" = 2 ] && ! ls '$sd'/issue/*/session.pid >/dev/null 2>&1"
	t5ok $t "T09-AC-4 ($t): no 'paused for' line anywhere in the status log" test "$(grep -c 'paused for' "$(t5log $t)")" = 0
	t5ok $t "T09-AC-4 ($t): no stopped, paused or paused.last record under any node/ folder" sh -c "! ls '$sd'/node/*/stopped '$sd'/node/*/paused '$sd'/node/*/paused.last >/dev/null 2>&1"
	t5ok $t "T09-AC-4 ($t): $2's and $3's sessions are still running (session.pid, no session.rc)" sh -c "[ -e '$sd/node/$2/session.pid' ] && [ -e '$sd/node/$3/session.pid' ] && [ ! -e '$sd/node/$2/session.rc' ] && [ ! -e '$sd/node/$3/session.rc' ]"
	t5ok $t "T09-AC-4 ($t): and their process groups are alive" sh -c "kill -0 \"-\$(cat '$T9/pg.$2')\" && kill -0 \"-\$(cat '$T9/pg.$3')\""
done
t5ok $a "T09-AC-4: the status log has T07's line 'priority start waits: SCHED_MAX (2) sessions are running' once" test "$(t9lines $a 'priority start waits: SCHED_MAX \(2\) sessions are running')" = 1

loop_end
