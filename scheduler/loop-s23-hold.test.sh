#!/bin/bash
# S23 model policy (slice 2): the loop holds new starts while ~/.config/noodlebot/models.json is invalid, and starts the
# waiting node at the next tick once the owner fixes it. Covers S23-AC-3 (the invalid-then-fixed case): a session is
# running (a fake claude that stays alive until the test releases it) when the file turns invalid; two ticks later (the
# first of them began after the file changed: every later tick sees it) a second node becomes ready; for 3 loop ticks
# (counted by the loop's heartbeat, one write per tick: no wall-clock wait) no new session starts, the status log has one
# line that names the file and carries its first problem (not said again while the problem is unchanged), the node is held
# and not failed, and the running session goes on (its process is alive and it is not stopped); when the file is fixed the
# very next tick starts the waiting node, and the status log gets no further policy line (a valid file: starts go on as
# without the file). The policy line's wording is the loop's: the test needs it to say models.json (the file) and to
# carry the first problem line `models.py check` prints for the file. When the loop says the line (as soon as it sees the
# file, or when a start is first held) is not specified: the test counts the lines over the whole run.
# Two real loops run side by side in step, the same scenario each: the start queue off (SCHED_RAMP=0, the loop tests'
# setting) and the start queue on (SCHED_RAMP=1, the loop's own default, where a start takes a turn). The runs use the
# fake gh and claude of testdata/lib/loop-s23.sh.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

declare -A a01=() fake1=() first=() pol0=() lbl=([hold]="queue off" [holdq]="queue on")
# alive_pid <pid>: a number above 1 whose process exists and is no zombie.
alive_pid() { case $1 in '' | *[!0-9]*) return 1 ;; esac; [ "$1" -gt 1 ] && kill -0 "$1" 2>/dev/null && ! grep -q ') Z' "/proc/$1/stat" 2>/dev/null; }
# a01_runs <tag>: node A01's session (run-session.sh and its fake claude) is alive and has not ended or been stopped.
a01_runs() { local t=$1; alive_pid "${a01[$t]}" && alive_pid "${fake1[$t]}" && [ ! -e "$(s23state "$t")/node/A01/session.rc" ] && ! grep -qE 'stopped session A01|session A01 (ended|stopped)' "$(s23log "$t")"; }
# no_new_start <tag>: the fake claude was called once (A01's) and node A06 has no start line and no session.
no_new_start() { local t=$1; s23ncalls "$t" 1 && ! grep -q 'started A06 ' "$(s23log "$t")" && [ ! -e "$(s23state "$t")/node/A06/session.pid" ]; }
a06_not_failed() { [ ! -e "$(s23state "$1")/node/A06/FAILED" ]; }
one_file_line() { [ "$(s23nfile "$1")" = 1 ]; }
line_has_first() { [ -n "${first[$1]}" ] && s23has "$(s23fileline "$1" 1)" "${first[$1]}"; }
started_after_fix() { local t=$1; grep -q 'started A06 ' "$(s23log "$t")" && [ -e "$(s23state "$t")/node/A06/session.pid" ]; }
call_after_fix() { s23ncalls "$1" 2; }
# no_more_policy_line <tag>: the status log says no more of the policy than it did before the fix (pol0: the count then)
no_more_policy_line() { [ "$(s23polls "$1")" = "${pol0[$1]}" ]; }
bad=$mfx/invalid-multiple.json

echo "== S23-AC-3: an invalid policy file holds new starts for 3 ticks, running sessions go on, a fixed file starts the waiting node"
s23new hold
s23new holdq
s23loop hold
pid_hold=$s23pid
s23loop holdq SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0
pid_holdq=$s23pid
for t in hold holdq; do
	s23okw "$t" "S23-AC-3 (${lbl[$t]}): setup: with no policy file the loop starts node A01 and its fake claude stays alive (a running session)" 20 s23called "$t" 1
	a01[$t]=$(cat "$(s23state "$t")/node/A01/session.pid" 2>/dev/null) fake1[$t]=$(cat "$S23/$t/rec/1/pid" 2>/dev/null)
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): setup: node A01's session and its fake claude are alive" a01_runs "$t"
	first[$t]=$(s23first "$bad")
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): setup: the invalid file has a first problem line (models.py check)" test -n "${first[$t]}"
	s23policy "$t" "$bad"
done
# the first of these two ticks began after the file changed and the second began after the first was over: from here on every
# tick that fetches the graph has seen the invalid file already (a tick that read the file before the change could else
# fetch the graph after the push below and start the node)
s23ticks 2 hold holdq || fail "S23-AC-3: setup: the loops went through two more ticks after the file turned invalid"
# the waiting node: a second node becomes ready
for t in hold holdq; do
	s23graph "$t" A01 A06 || fail "S23-AC-3 (${lbl[$t]}): setup: node A06 was added to the graph"
done
s23ticks 4 hold holdq || fail "S23-AC-3: setup: the loops went through four more ticks"   # three whole ticks after A06 is in the graphs
for t in hold holdq; do
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): with the invalid file no new session starts for 3 ticks (A06 is ready, the fake claude was called once, A06 has no session)" no_new_start "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): the held node A06 is not failed" a06_not_failed "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): the status log has one line naming the policy file over those ticks" one_file_line "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): that line carries the file's first problem" line_has_first "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): the running session continues (A01's process and its fake claude are alive, A01 is not stopped)" a01_runs "$t"
done
for t in hold holdq; do pol0[$t]=$(s23polls "$t"); s23policy "$t" "$mfx/valid.json"; done
s23ticks 2 hold holdq || fail "S23-AC-3: setup: the loops went through two more ticks after the fix"
for t in hold holdq; do
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): once the owner fixes the file the next tick starts the waiting node A06 (started, with its session)" started_after_fix "$t"
	s23okw "$t" "S23-AC-3 (${lbl[$t]}): the node started after the fix has its fake claude called (the second call, the first was A01's)" 15 call_after_fix "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): the fix adds no policy line to the status log (a valid file: starts go on as without the file)" no_more_policy_line "$t"
	s23ok "$t" "S23-AC-3 (${lbl[$t]}): the running session still continues after the fix" a01_runs "$t"
done
s23release hold
s23release holdq
s23stop "$pid_hold"
s23stop "$pid_holdq"
loop_end
