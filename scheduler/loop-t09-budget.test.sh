#!/bin/bash
# T09-AC-4, T09-AC-5 (two loops at once): a no-throttle unit never pauses a no-throttle unit's session, and the machine budget pauses one session a tick.
#   t94 (SCHED_MAX=2, the throttle open): nodes M01 (#41) and M02 (#42), of no-throttle issues, run; M03 (#43), of an issue the owner labels
#       noodlebot-priority-no-throttle later, becomes ready: within 3 ticks no session is stopped, no paused record or "paused for" line exists, M03 does
#       not start and the status log has T07's line "M03: priority start waits: SCHED_MAX (2) sessions are running" once.
#   t95 (SCHED_MACHINE_MAX=2, no SCHED_MAX, the throttle open): plain nodes A01 and B01 run (B01 younger); N01 (#51) and N02 (#52) wait; the owner labels
#       both issues at once (#52 marked first, so priority.json lists N02 first): B01 is paused and N02 starts, in a later tick A01 is paused and N01
#       starts, no tick has two "paused for no-throttle" lines and at no sample (every 0.1 s) do more than 2 sessions of the runtime root run.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh, loop-t09.sh, loop-t09-b.sh); the machine-budget run is
# loop-t05-machine.test.sh's way (SCHED_MACHINE_MAX, the sessions counted under the runtime root), with the real turn.py.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX
. "$src/testdata/lib/loop-t09-b.sh"

a=t94 b=t95
t5new $a "M01:41 M02:42 M03:43"
t5issue $a 41 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
t5issue $a 42 noodlebot-priority-no-throttle 2026-11-30T10:00:00Z
t5issue $a 43 ""
t5new $b "A01:0 B01:0 N01:51 N02:52"
t5issue $b 51 ""; t5issue $b 52 ""
t5open $a; t5open $b
t9claude $a; t9claude $b
t5loop $a SCHED_MAX=2
t5loop $b SCHED_MACHINE_MAX=2
sa=$(t5state $a); sb=$(t5state $b)
na=$(t9sd $a M01); nb2=$(t9sd $a M02); n3=$(t9sd $a M03)
asd=$(t9sd $b A01); bsd=$(t9sd $b B01); n1sd=$(t9sd $b N01); n2sd=$(t9sd $b N02)
t9sample $b "$T9/samples.$b" A01 B01 N01 N02

# The two runs share $T9 and the fake claude keys its files by the node ID: the t94 nodes are M01-M03, the t95 nodes A01 B01 N01 N02.
# reading its sessions from its own starts.log and state folder, and the second's from $T9 (see t9ids below).
t5ok $a "T09-AC-4 setup: M01 and M02 (no-throttle issues) are running under SCHED_MAX=2" wait_until 15 sh -c "grep -q ' M01\$' '$T5/$a/starts.log' && grep -q ' M02\$' '$T5/$a/starts.log' && [ -e '$na/session.pid' ] && [ -e '$nb2/session.pid' ]"
t5ok $b "T09-AC-5 setup: A01's and B01's sessions run, B01's started after A01's" wait_until 15 sh -c "grep -q ' A01\$' '$T5/$b/starts.log' && grep -q ' B01\$' '$T5/$b/starts.log' && [ -e '$asd/session.pid' ] && [ -e '$bsd/session.pid' ]"
wait_ticks 3 "$sa"
t5ok $a "T09-AC-4 setup: the loop reads the marks of #41 and #42 (priority.json lists them)" wait_until 15 sh -c "grep -q '\"number\": 41' '$sa/priority.json' && grep -q '\"number\": 42' '$sa/priority.json'"
t5ok $a "T09-AC-4 setup: SCHED_MAX (2) is full: M03 has not started" sh -c "! grep -q ' M03\$' '$T5/$a/starts.log' && [ ! -e '$n3/session.pid' ]"
t5ok $b "T09-AC-5 setup: the machine budget (2) is full: N01 and N02 have not started" sh -c "! grep -qE ' (N01|N02)\$' '$T5/$b/starts.log'"
t5ok $b "T09-AC-5 setup: B01's session.pid is younger than A01's" test "$bsd/session.pid" -nt "$asd/session.pid"
t5ok $b "T09-AC-5 setup: B01 and A01 have used one start each" sh -c "[ \"\$(cat '$bsd/starts' 2>/dev/null)\" = 1 ] && [ \"\$(cat '$asd/starts' 2>/dev/null)\" = 1 ]"

# the owner labels: #43 (run t94), #51 and #52 at once (run t95; #52 marked first)
t9mark $a 43
t9markat $b "52:2026-11-30T09:00:00Z 51:2026-11-30T10:00:00Z"
t5ok $a "T09-AC-4 setup: the loop reads the mark (priority.json lists #43)" wait_until 15 sh -c "grep -q '\"number\": 43' '$sa/priority.json'"
t5ok $b "T09-AC-5 setup: the loop reads the marks, #52 before #51 in priority.json" wait_until 15 sh -c "python3 -I -c 'import json,sys; sys.exit(0 if [e[\"number\"] for e in json.load(open(sys.argv[1]))[\"issues\"]][:2] == [52, 51] else 1)' '$sb/priority.json'"
n0=$(t5ticks $a)
wait_until 20 sh -c "[ \"\$(wc -l <'$T5/$a/forge/ticks')\" -ge $((n0 + 3)) ]"
wait_ticks 1 "$sa"

# T09-AC-4: no pause for a third no-throttle unit
t5ok $a "T09-AC-4: no session is stopped (no stopped file, no paused or paused.last record in any node)" sh -c "! ls '$sa'/node/*/stopped '$sa'/node/*/paused '$sa'/node/*/paused.last >/dev/null 2>&1"
t5ok $a "T09-AC-4: M01's and M02's sessions are still running (their session.pid, no ended line, no session.rc)" sh -c "[ -e '$na/session.pid' ] && [ -e '$nb2/session.pid' ] && [ ! -e '$na/session.rc' ] && [ ! -e '$nb2/session.rc' ] && ! grep -q 'session M0[12] ended' '$(t5log $a)'"
t5ok $a "T09-AC-4: no 'paused for' line anywhere in the status log" test "$(grep -c 'paused for' "$(t5log $a)")" = 0
t5ok $a "T09-AC-4: M03 does not start (no session, no session.pid)" sh -c "! grep -q ' M03\$' '$T5/$a/starts.log' && [ ! -e '$n3/session.pid' ]"
t5ok $a "T09-AC-4: the status log has T07's line 'M03: priority start waits: SCHED_MAX (2) sessions are running' once" test "$(t9lines $a 'M03: priority start waits: SCHED_MAX \(2\) sessions are running')" = 1

# T09-AC-5: the machine budget pauses one session a tick
n0=$(t5ticks $b)
if wait_until 8 test -e "$bsd/paused"; then w=10; else w=1; fi
wait_until $w test -e "$bsd/stopped"
t5ok $b "T09-AC-5: B01 (the younger session) is paused: its paused record names N02, the first no-throttle node in priority.json's order" sh -c "[ -e '$bsd/paused' ] && grep -q '^N02 ' '$bsd/paused' && grep -q 'paused for N02\$' '$bsd/stopped'"
t5ok $b "T09-AC-5: B01's session processes are gone" wait_until $w t9procs_gone B01
t5ok $b "T09-AC-5: N02, the first no-throttle node, starts" wait_until $w t5ran $b N02
t5ok $b "T09-AC-5: the status log says 'session B01 paused for no-throttle N02' once" test "$(t9lines $b 'session B01 paused for no-throttle N02 ')" = 1
t5ok $b "T09-AC-5: A01 was not paused in B01's tick (A01's session still up at B01's pause)" sh -c "[ -e '$bsd/stopped' ] && { [ ! -e '$asd/stopped' ] || [ \"\$(awk -v e=\"\$(stat -c %.9Y '$asd/stopped')\" -v f=\"\$(stat -c %.9Y '$bsd/stopped')\" 'BEGIN { print (e > f) }')\" = 1 ]; }"
if [ "$w" = 1 ]; then :; elif wait_until 10 test -e "$asd/paused"; then w=10; else w=1; fi
wait_until $w test -e "$asd/stopped"
t5ok $b "T09-AC-5: in a later tick A01 is paused: its paused record names N01, the second no-throttle node" sh -c "[ -e '$asd/paused' ] && grep -q '^N01 ' '$asd/paused' && grep -q 'paused for N01\$' '$asd/stopped'"
t5ok $b "T09-AC-5: A01's pause is in a later tick than B01's" sh -c "[ -e '$asd/stopped' ] && [ -e '$bsd/stopped' ] && [ \"\$(awk -v e=\"\$(stat -c %.9Y '$asd/stopped')\" '\$1 + 0 <= e + 0 { n++ } END { print n + 0 }' '$T5/$b/forge/ticks')\" -gt \"\$(awk -v e=\"\$(stat -c %.9Y '$bsd/stopped')\" '\$1 + 0 <= e + 0 { n++ } END { print n + 0 }' '$T5/$b/forge/ticks')\" ]"
t5ok $b "T09-AC-5: A01's session processes are gone" wait_until $w t9procs_gone A01
t5ok $b "T09-AC-5: N01, the second no-throttle node, starts, after N02 and after A01's pause" wait_until $w sh -c "grep -q ' N01\$' '$T5/$b/starts.log' && [ -e '$asd/stopped' ] && [ \"\$(awk '\$2 == \"N02\" { a = \$1 } \$2 == \"N01\" { b = \$1 } END { print (a != \"\" && b != \"\" && a + 0 < b + 0) }' '$T5/$b/starts.log')\" = 1 ] && [ \"\$(awk -v e=\"\$(stat -c %.9Y '$asd/stopped')\" '\$2 == \"N01\" { b = \$1 } END { print (b != \"\" && b + 0 >= e + 0) }' '$T5/$b/starts.log')\" = 1 ]"
wait_ticks 2 "$sb"
t5ok $b "T09-AC-5: the status log says 'session A01 paused for no-throttle N01' once, and there are two paused lines in all" sh -c "[ \"\$(grep -c 'session A01 paused for no-throttle N01 ' '$(t5log $b)')\" = 1 ] && [ \"\$(grep -c 'paused for no-throttle' '$(t5log $b)')\" = 2 ]"
t5ok $b "T09-AC-5: each tick that paused has one 'paused for no-throttle' line, none has two (the busiest tick of the samples has exactly one)" test "$(t9pertick "$T9/samples.$b")" = 1
t5ok $b "T09-AC-5 setup: the sampler ran through the run and saw 2 sessions at most once the plain ones ran" sh -c "[ \"\$(wc -l <'$T9/samples.$b')\" -ge 40 ] && [ \"\$(awk '\$3 + 0 >= 2 { n++ } END { print n + 0 }' '$T9/samples.$b')\" -ge 5 ]"
t5ok $b "T09-AC-5: at no sample do more than 2 sessions run (process groups of the sessions)" test "$(t9max "$T9/samples.$b" 3)" -le 2
t5ok $b "T09-AC-5: at no sample do more than 2 sessions run (live session.pid processes under the runtime root)" test "$(t9max "$T9/samples.$b" 4)" -le 2

loop_end
