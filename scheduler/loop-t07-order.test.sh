#!/bin/bash
# T07-AC-6: with the throttle open and SCHED_MAX=1, three ready nodes start one at a time: the node of a no-throttle issue, then the
# node of a plain priority issue marked earlier than the no-throttle one, then the plain node that has waited longest.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh, as it is). One loop over o/lvl: graph N01
# (resolves #20, not priority, waiting since 1000 s ago), P01 (#11, noodlebot-priority, marked 08:00), Q01 (#12,
# noodlebot-priority-no-throttle, marked 09:00).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

t=lvl
t5new $t "N01:20 P01:11 Q01:12"
t5issue $t 11 noodlebot-priority 2026-11-30T08:00:00Z
t5issue $t 12 noodlebot-priority-no-throttle
python3 -I -c '
import json, sys
f = sys.argv[1] + "/events.json"
ev = json.load(open(f))
ev["12"] = [{"event": "labeled", "label": {"name": "noodlebot-priority-no-throttle"}, "actor": {"login": "o"}, "created_at": "2026-11-30T09:00:00Z"}]
json.dump(ev, open(f, "w"))' "$T5/$t/forge"
t5issue $t 20 ""
t5file $t node/N01/waiting "$(($(date +%s) - 1000))"
t5open $t
t5loop $t SCHED_MAX=1

t5ended() { grep -q "session $2 ended" "$(t5log "$1")" 2>/dev/null; }
t5nlines() { [ "$(wc -l <"$T5/$1/starts.log")" = "$2" ]; }
t5ok $t "T07-AC-6 setup: the loop knows #11 and #12 are priority issues (priority.json lists both)" wait_until 15 sh -c "grep -q '\"number\": 11' '$(t5state $t)/priority.json' 2>/dev/null && grep -q '\"number\": 12' '$(t5state $t)/priority.json' 2>/dev/null"
t5ok $t "T07-AC-6: the no-throttle node starts first (a session of Q01)" wait_until 15 t5ran $t Q01
wait_ticks 2 "$(t5state $t)"
t5ok $t "T07-AC-6: with SCHED_MAX 1 full, one session only (neither P01 nor N01)" t5nlines $t 1
touch "$T5/$t/end.Q01"
t5ok $t "T07-AC-6 setup: Q01's session ends and the loop sees it" wait_until 15 t5ended $t Q01
t5ok $t "T07-AC-6: then the node of the priority issue starts (a session of P01)" wait_until 15 t5ran $t P01
wait_ticks 2 "$(t5state $t)"
t5ok $t "T07-AC-6: with the slot full again, N01 has not started" t5notran $t N01
touch "$T5/$t/end.P01"
t5ok $t "T07-AC-6 setup: P01's session ends and the loop sees it" wait_until 15 t5ended $t P01
t5ok $t "T07-AC-6: then the plain node that waited longest starts (a session of N01)" wait_until 15 t5ran $t N01
t5ok $t "T07-AC-6: the sessions started in the order Q01, P01, N01" sh -c "[ \"\$(awk '{ printf \"%s \", \$2 }' '$T5/$t/starts.log' | sed 's/ \$//')\" = 'Q01 P01 N01' ]"

loop_end
