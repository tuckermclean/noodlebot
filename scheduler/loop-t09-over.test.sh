#!/bin/bash
# T09 Change 2 (as decided on spec PR #379): the machine-budget pause happens only when the count is exactly at the budget (n == N). Above it, the
# sessions of other loops hold the slots and one pause frees none. A no-throttle NODE under a SOFT throttle hold (the node start loop, not the ramp
# branch) must therefore pause nothing when the machine count is above the budget; it waits as T07 has it ("priority start waits: ... (machine budget)").
#   t9o (SCHED_MACHINE_MAX=2, no SCHED_MAX): plain nodes A01 and B01 run; a session of another loop (a live run-session.sh process, the session.pid
#       of node Z01 of repository "other" under the same runtime root) makes the count 3 of 2; a soft hold engages; the owner labels N01's issue (#51).
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh and loop-t09.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX SCHED_PROFILE SCHED_PROFILES
. "$src/testdata/lib/loop-t09.sh"

b=t9o
t5new $b "A01:0 B01:0 N01:51"
t5issue $b 51 ""
t5open $b; t9claude $b
t5loop $b SCHED_MACHINE_MAX=2
sb=$(t5state $b); asd=$(t9sd $b A01); bsd=$(t9sd $b B01); nsd=$(t9sd $b N01)
zsd=$sb/../other/node/Z01
cnt() { SCHED_MACHINE_MAX=2 python3 -I "$src/turn.py" count --root "$T5/$b/data" --repo "o/$b" 2>&1; }

t5ok $b "T09 setup (t9o): the sessions of A01 and B01 run" wait_until 45 sh -c "[ -e '$T9/up.A01' ] && [ -e '$T9/up.B01' ] && [ -e '$asd/session.pid' ] && [ -e '$bsd/session.pid' ]"
# the session of another loop: a live process named run-session.sh, its session.pid under the shared runtime root
bash -c 'exec -a "$0" sleep 600' "$T9/run-session.sh" </dev/null >/dev/null 2>&1 &
zpid=$!; echo "$zpid" >"$T9/pg.other"; echo "$zpid" >"$zsd/session.pid"
t5ok $b "T09 setup (t9o): the other loop's session runs and turn.py count says 3 of 2 sessions running on the machine" test "$(cnt)" = "3 of 2 sessions running on the machine"
for t in $b; do t5soft5 $t; done
t5ok $b "T09 setup (t9o): the throttle engages (soft hold)" wait_until 15 grep -q "throttle engaged" "$(t5log $b)"
wait_ticks 2 "$sb"
t5issue $b 51 noodlebot-priority-no-throttle
t5ok $b "T09 setup (t9o): the loop reads the mark (priority.json lists #51)" wait_until 15 sh -c "grep -q '\"number\": 51' '$sb/priority.json'"
t5ok $b "T09 setup (t9o): N01 is wanted and held: a 'priority start waits' line" wait_until 15 sh -c "grep -q 'N01: priority start waits' '$(t5log $b)'"
n1=$(t5ticks $b)
wait_until 25 sh -c "[ \"\$(wc -l <'$T5/$b/forge/ticks')\" -ge $((n1 + 3)) ]"
t5ok $b "T09 setup (t9o): the other loop's session is still running (the count stayed above the budget)" kill -0 "$zpid"

t5ok $b "T09 (n above N): no 'paused for' line anywhere in the status log" test "$(grep -c 'paused for' "$(t5log $b)")" = 0
t5ok $b "T09 (n above N): no stopped, paused or paused.last record under any node/ folder" sh -c "! ls '$sb'/node/*/stopped '$sb'/node/*/paused '$sb'/node/*/paused.last >/dev/null 2>&1"
t5ok $b "T09 (n above N): A01's and B01's sessions are still running (session.pid, no session.rc, no ended line)" sh -c "[ -e '$asd/session.pid' ] && [ -e '$bsd/session.pid' ] && [ ! -e '$asd/session.rc' ] && [ ! -e '$bsd/session.rc' ] && ! grep -q 'session [AB]01 ended' '$(t5log $b)'"
t5ok $b "T09 (n above N): and their process groups are alive" sh -c "kill -0 \"-\$(cat '$T9/pg.A01')\" && kill -0 \"-\$(cat '$T9/pg.B01')\""
t5ok $b "T09 (n above N): N01 does not start (no session, no session.pid)" sh -c "! grep -q ' N01\$' '$T5/$b/starts.log' && [ ! -e '$nsd/session.pid' ]"
t5ok $b "T09 (n above N): the status log has T07's line 'N01: priority start waits: ... (machine budget)'" test "$(t9lines $b 'N01: priority start waits: .*\(machine budget\)')" -ge 1

loop_end
