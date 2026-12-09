#!/bin/bash
# S23 model policy (slice 2, fix round): a RELEASE marker under an invalid ~/.config/noodlebot/models.json. The API's release
# control (a node/<ID>/RELEASE marker) starts a ready node past the throttle's hold; it is a start like any other, so the
# hold on an invalid policy file (S23-AC-3: the loop starts no new session; change 2 names every kind of start) keeps it
# from starting the node, and it must leave the marker in place too: take_releases takes (and removes) the markers at the
# start of a tick, so a marker taken during the hold would be lost, and the owner's release would never start the node after
# the fix. Part of the end-to-end test of scheduler/loop.sh, on the fixture of the S20 runs (testdata/lib/loop-s20.sh).
# The policy file is the test's own ~/.config/noodlebot/models.json (the loops run under its HOME).
# The world of each run is one ready node R01 and a throttle that holds every start (testdata/lib/loop-s20.sh s20hardhold:
# usage.py says hold), so that R01 starts only through its RELEASE marker ("released past the throttle"). Three loops run
# side by side:
#   rl   the start queue off (SCHED_RAMP=0), the policy file invalid before the loop's first tick, a RELEASE marker
#   rlq  the start queue on (SCHED_RAMP=1, where a released node skips the queue but its start is recorded), the same
#   ctl  the control: the start queue off and no marker; the throttle holds R01 for the whole run
# Once the loops have ticked the owner's marker is written (rl and rlq). For 3 loop ticks (counted by the loops' heartbeats,
# no wall-clock wait) R01 is not started (the fake harness is asked for no start), is not written FAILED, the marker is
# still in place (not taken, not removed), the status log says nothing of a RELEASE and has one line that names the file and
# carries its first problem. After the owner fixes the file (one rename) the next tick takes the marker and starts R01 past
# the throttle, with no further policy line; the control's R01 never starts, so only the marker starts it.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

bad=$src/testdata/models/invalid-multiple.json good=$src/testdata/models/valid.json
policy=$HOME/.config/noodlebot/models.json
first=$(python3 -I "$src/models.py" check "$bad" 2>/dev/null | head -n 1)
declare -A lbl=([rl]="queue off" [rlq]="queue on" [ctl]="control") pol0=()

marker() { echo "$(s20state "$1")/node/R01/RELEASE"; }
no_start() { [ "$(s20nstartlines "$1")" = 0 ]; }
not_failed() { [ ! -e "$(s20state "$1")/node/R01/FAILED" ]; }
marker_stays() { [ -s "$(marker "$1")" ]; }
marker_gone() { [ ! -e "$(marker "$1")" ]; }
no_release_line() { ! grep -q 'RELEASE' "$(s20log "$1")"; }
one_policy_line() { [ "$(grep -c 'models\.json' "$(s20log "$1")")" = 1 ]; }
line_has_first() { [ -n "$first" ] && grep -F -- 'models.json' "$(s20log "$1")" | grep -qF -- "$first"; }
npol() { grep -cE 'models\.json|model polic' "$(s20log "$1")"; }
no_more_policy_line() { [ "$(npol "$1")" = "${pol0[$1]}" ]; }
released() { grep -qE 'R01: released past the throttle' "$(s20log "$1")" 2>/dev/null; }
throttled() { grep -qE 'throttle engaged' "$(s20log "$1")" 2>/dev/null; }
# dl <cmd...>: wait for the condition until DL (an epoch second): all the "this must happen" checks share one time limit
DL=0
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

echo "== S23-AC-3: an invalid policy file leaves a RELEASE marker in place and starts no node; once the file is fixed the next tick takes the marker and starts the node"
for t in rl rlq ctl; do
	s20new "$t"
	s20repo "$t" "R01:0"
	s20hardhold "$t"
done
ck "S23-AC-3: setup: the invalid file has a first problem line (models.py check)" test -n "$first"
cp "$bad" "$policy.tmp" && mv -fT "$policy.tmp" "$policy"
s20loop rl SCHED_RAMP=0
s20loop rlq SCHED_RAMP=1 SCHED_START_GAP=1
s20loop ctl SCHED_RAMP=0

DL=$(($(date +%s) + 30))
for t in rl rlq ctl; do
	ck "S23-AC-3 (${lbl[$t]}): setup: the loop is ticking and the throttle holds every start (its status log says so)" dl throttled "$t"
done
ck "S23-AC-3: setup: the loops went through two more ticks before the marker is written" s20ticks 2 rl rlq ctl
for t in rl rlq; do
	mkdir -p "$(s20state "$t")/node/R01" && date -u +%FT%TZ >"$(marker "$t")"
	ck "S23-AC-3 (${lbl[$t]}): setup: the owner's RELEASE marker of R01 is in place" marker_stays "$t"
done
ck "S23-AC-3: setup: the loops went through four ticks with the marker in place" s20ticks 4 rl rlq ctl
for t in rl rlq; do
	ck "S23-AC-3 (${lbl[$t]}): with the invalid file the released node R01 is not started for 3 ticks (the fake harness is asked for no start)" no_start "$t"
	ck "S23-AC-3 (${lbl[$t]}): the held node R01 is not written FAILED" not_failed "$t"
	ck "S23-AC-3 (${lbl[$t]}): the RELEASE marker is still in place (not taken, not removed)" marker_stays "$t"
	ck "S23-AC-3 (${lbl[$t]}): the status log says nothing of a RELEASE (the marker was not taken)" no_release_line "$t"
	ck "S23-AC-3 (${lbl[$t]}): the status log has one line naming the policy file over those ticks" one_policy_line "$t"
	ck "S23-AC-3 (${lbl[$t]}): that line carries the file's first problem" line_has_first "$t"
done

# the owner fixes the file: one rename, so the loops never read half of it
for t in rl rlq; do pol0[$t]=$(npol "$t"); done
cp "$good" "$policy.tmp" && mv -fT "$policy.tmp" "$policy"
ck "S23-AC-3: setup: the loops went through two more ticks after the fix" s20ticks 2 rl rlq ctl
DL=$(($(date +%s) + 30))
for t in rl rlq; do
	ck "S23-AC-3 (${lbl[$t]}): once the owner fixes the file the next tick starts R01 on its RELEASE marker (the fake harness is asked for the start)" dl s20started "$t" '/fake:node R01$'
	ck "S23-AC-3 (${lbl[$t]}): the status log says R01 was released past the throttle" dl released "$t"
	ck "S23-AC-3 (${lbl[$t]}): the marker is taken (gone) once R01 started" dl marker_gone "$t"
	ck "S23-AC-3 (${lbl[$t]}): the fix adds no policy line to the status log (a valid file: starts go on as without the file)" no_more_policy_line "$t"
done
ck "S23-AC-3 (control): without a marker the throttle holds R01 for the whole run (no start), so only the RELEASE marker starts it in the other runs" no_start ctl
loop_end
