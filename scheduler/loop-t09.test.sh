#!/bin/bash
# T09-AC-2, T09-AC-3 (one run): with SCHED_MAX=2 and the throttle open, while plain nodes A01 and B01 run (B01 started after A01) and plain
# node C01 waits, the owner labels the issue of node N01 noodlebot-priority-no-throttle: B01's session is paused (its processes gone, its
# worktree, branch and starts untouched, no ended line, no FAILED, no leftover patch), A01 keeps running, N01 starts, C01 does not.
# When N01's session ends, B01 is resumed in its own conversation (claude -p <prompt naming N01> --resume sid-B01, its output appended to
# session.jsonl, its start not counted) ahead of C01, which starts only when A01 has ended and freed a slot.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh and loop-t09.sh). One loop over its own
# repository o/t9: nodes A01, B01, C01 (no issue), N01 (resolves #30, unlabelled until the owner marks it).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t09.sh"

t=t9
t5new $t "A01:0 B01:0 C01:0 N01:30"
t5issue $t 30 ""
t9claude $t
t5open $t
t5loop $t SCHED_MAX=2
sd=$(t5state $t); bsd=$(t9sd $t B01); asd=$(t9sd $t A01); bw=$(t9wt $t B01)

t5ok $t "T09 setup: A01's session runs" wait_until 15 t9have up.A01
t5ok $t "T09 setup: B01's session runs after A01's" wait_until 15 t9have up.B01
wait_ticks 3 "$sd"
t5ok $t "T09 setup: SCHED_MAX (2) is full: C01 and N01 have not started" sh -c "! grep -qE ' (C01|N01)\$' '$T5/$t/starts.log'"
t5ok $t "T09 setup: B01's session.pid is younger than A01's" test "$bsd/session.pid" -nt "$asd/session.pid"
t5ok $t "T09 setup: B01 has used one start" test "$(cat "$bsd/starts" 2>/dev/null)" = 1
before=$(t9snap $t B01); starts0=$(cat "$bsd/starts" 2>/dev/null)
t5ok $t "T09 setup: B01's worktree holds the fake session's work" sh -c "grep -q 'u.B01.txt' '$T9/status.B01.1' && [ -s '$bw/u.B01.txt' ]"

t9mark $t 30
t5ok $t "T09 setup: the loop reads the mark (priority.json lists #30)" wait_until 15 t5state_has $t '"number": 30'
n0=$(t5ticks $t)
# a positive wait is 15 s; once the pause has not happened in 20 s the later ones wait 2 s (the checks fail either way)
if wait_until 20 test -e "$bsd/paused"; then w=15; else w=2; fi
wait_until $w test -e "$bsd/stopped"
t5ok $t "T09-AC-2: B01's session is stopped within 2 ticks of the mark being read" sh -c "[ -e '$bsd/stopped' ] && [ \"\$(awk -v e=\"\$(stat -c %.9Y '$bsd/stopped')\" '\$1 + 0 <= e + 0 { n++ } END { print n + 0 }' '$T5/$t/forge/ticks')\" -le $((n0 + 2)) ]"
t5ok $t "T09-AC-2: B01's session processes (its process group and its child) are gone" wait_until $w t9procs_gone B01
t5ok $t "T09-AC-2: node/B01/stopped holds one line, ending in 'paused for N01'" sh -c "[ \"\$(wc -l <'$bsd/stopped')\" = 1 ] && grep -q 'paused for N01\$' '$bsd/stopped'"
t5ok $t "T09-AC-2: node/B01/paused names N01, a time and B01's session id" sh -c "grep -q 'N01' '$bsd/paused' && grep -qE '[0-9]{9,}' '$bsd/paused' && grep -q 'sid-B01' '$bsd/paused'"
t5ok $t "T09-AC-2: B01's starts is unchanged" test "$(cat "$bsd/starts" 2>/dev/null)" = "$starts0"
t5ok $t "T09-AC-2: B01's worktree HEAD, branch, git status --porcelain and the file its session wrote are as before the pause" test "$(t9snap $t B01)" = "$before"
t5ok $t "T09-AC-2: B01 has no leftover patch" sh -c "[ -z \"\$(ls '$bsd/leftover' 2>/dev/null)\" ] && [ ! -e '$bsd/leftover.pending' ]"
t5ok $t "T09-AC-2: B01 has no FAILED" sh -c "[ ! -e '$bsd/FAILED' ] && ! grep -q 'FAILED' '$(t5log $t)'"
t5ok $t "T09-AC-2: the status log has no 'session B01 ended' line" test "$(t9lines $t 'session B01 ended')" = 0
t5ok $t "T09-AC-2: A01 still runs" sh -c "[ -e '$asd/session.pid' ] && ! grep -q 'session A01 ended' '$(t5log $t)'"
t5ok $t "T09-AC-2: A01's process group is up" t9running A01
t5ok $t "T09-AC-2: N01's session starts" wait_until $w t5ran $t N01
wait_ticks 3 "$sd"
t5ok $t "T09-AC-2: C01 has not started" t5notran $t C01
t5ok $t "T09-AC-2: the status log has exactly one 'session B01 paused for no-throttle N01 (SCHED_MAX (2) sessions are running)' line" test "$(t9lines $t 'session B01 paused for no-throttle N01 \(SCHED_MAX \(2\) sessions are running\)')" = 1
t5ok $t "T09-AC-2: and no other 'session B01 paused for no-throttle' line" test "$(t9lines $t 'session B01 paused for no-throttle')" = 1

# T09-AC-3: while N01 runs, B01 has no session and C01 does not start
t5ok $t "T09-AC-3: while N01 runs, B01 has no session (no claude run 2, no session.pid)" sh -c "[ ! -e '$T9/args.B01.2' ] && [ ! -e '$bsd/session.pid' ] && [ -e '$bsd/paused' ]"
t5ok $t "T09-AC-3: while N01 runs, C01 does not start" t5notran $t C01
touch "$T9/end.N01"
t5ok $t "T09-AC-3 setup: N01's session ends (session.rc)" wait_until $w test -e "$(t5state $t)/node/N01/session.rc"
nend=$(t5tickof $t "$(stat -c %.9Y "$(t5state $t)/node/N01/session.rc")")
t5ok $t "T09-AC-3: a claude process starts with --resume in B01's worktree" wait_until $((w + 5)) t9have args.B01.2
wait_until $w t9have resumed-up.B01
t5ok $t "T09-AC-3: it starts within 2 ticks after N01's session ended" sh -c "[ -e '$T9/args.B01.2' ] && [ \"\$(awk -v e=\"\$(stat -c %.9Y '$T9/args.B01.2')\" '\$1 + 0 <= e + 0 { n++ } END { print n + 0 }' '$T5/$t/forge/ticks')\" -le $((nend + 2)) ]"
t5ok $t "T09-AC-3: its working directory is B01's worktree" sh -c "[ \"\$(cat '$T9/pwd.B01.2' 2>/dev/null)\" = \"\$(cd '$bw' && pwd -P)\" ]"
t5ok $t "T09-AC-3: its arguments have --resume sid-B01" sh -c "grep -qx -- '--resume' '$T9/args.B01.2' && [ \"\$(cat '$T9/sid.B01.2')\" = sid-B01 ]"
t5ok $t "T09-AC-3: its prompt names N01 and says the background work was stopped" sh -c "grep -q 'N01' '$T9/prompt.B01.2' && grep -qi 'background' '$T9/prompt.B01.2' && grep -qiE 'stopped|killed|cut off' '$T9/prompt.B01.2' && ! grep -qE '@[A-Z]+@' '$T9/prompt.B01.2'"
t5ok $t "T09-AC-3: its output is appended to B01's session.jsonl, the old lines stay the head" wait_until 15 sh -c "j='$bsd/session.jsonl'; [ -s '$T9/log0.B01' ] && [ \"\$(head -n \"\$(wc -l <'$T9/log0.B01')\" \"\$j\")\" = \"\$(cat '$T9/log0.B01')\" ] && [ \"\$(grep -c '\"resumed_run\":true' \"\$j\")\" -ge 2 ]"
t5ok $t "T09-AC-3: B01's starts is still what it was before the pause" test "$(cat "$bsd/starts" 2>/dev/null)" = "$starts0"
t5ok $t "T09-AC-3: node/B01/paused is gone (B01 was paused: paused.last exists)" sh -c "[ -e '$bsd/paused.last' ] && [ ! -e '$bsd/paused' ]"
t5ok $t "T09-AC-3: node/B01/paused.last remains" test -s "$bsd/paused.last"
t5ok $t "T09-AC-3: B01 runs again, its worktree as it was" sh -c "[ \"\$(cat '$T9/status.B01.2')\" = \"\$(cat '$T9/status.B01.1')\" ] && [ \"\$(cat '$T9/head.B01.2')\" = \"\$(cat '$T9/head.B01.1')\" ] && [ -e '$bsd/session.pid' ]"
rl='resuming session B01 \(pid [0-9]+\) paused for N01; start not counted'
t5ok $t "T09-AC-3: the status log has one 'resuming session B01 (pid ...) paused for N01; start not counted' line" test "$(t9lines $t "$rl")" = 1
t5ok $t "T09-AC-3: C01 has not started before that line (no start of C01 while B01 was paused or resuming)" t5notran $t C01
touch "$T9/end.A01"
t5ok $t "T09-AC-3 setup: C01 starts once A01 has ended and freed a slot" wait_until $((w + 5)) t5ran $t C01
wait_until $w test -n "$(t5sline $t C01)"
t5ok $t "T09-AC-3: C01 starts only after the resume line" sh -c "r=\$(grep -nE '$rl' '$(t5log $t)' | head -n1 | cut -d: -f1); c=\$(grep -n '; started C01 ' '$(t5log $t)' | head -n1 | cut -d: -f1); [ -n \"\$r\" ] && [ -n \"\$c\" ] && [ \"\$r\" -lt \"\$c\" ]"
t5ok $t "T09-AC-3: still one resume line and no 'session B01 ended' line" sh -c "[ \"\$(grep -cE '$rl' '$(t5log $t)')\" = 1 ] && ! grep -q 'session B01 ended' '$(t5log $t)'"

loop_end
