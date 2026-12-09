# Shared by scheduler/loop-s23-kinds0.test.sh and scheduler/loop-s23-prkinds0.test.sh (bash; source it after loop-prelude.sh,
# `exec </dev/null`, testdata/lib/loop-s20.sh and testdata/lib/loop-s23-kinds.sh, before s23kinds_run): the runs of
# loop-s23-kinds.sh with the start queue OFF.
# loop-s23-kinds.sh starts its loops with SCHED_RAMP=1, the loop's own default: there a unit that waits for its start is
# listed for the queue (want), queue_round asks turn.py for its turn, and queue_round's early return under a policy hold
# alone keeps every one of them from starting. With SCHED_RAMP=0 (the setting of the loop tests) nothing waits in a queue:
# each start of the tick is made by the tick itself, in its own step (start_node, start_triage, start_update,
# start_feedback, start_adopt, resume_idle), so the hold must be in every one of those steps. This file makes the shared
# steps run that way: s20loop (testdata/lib/loop-s20.sh) is kept as s20loop_q, and s20loop gives every loop of the run
# SCHED_RAMP=0 after the settings the caller passes (env takes the last assignment of a variable, so the caller's
# SCHED_RAMP=1 is replaced). The checks of the shared steps are the same as with the queue on; here their names say
# "(queue off)". The queue played no part in the run: turn.py was asked for no turn and recorded no start (the file
# $S20/<tag>/turn.calls, which the fixture's turn.py wrapper writes, holds no "granted" or "took" line), which s23q0_noqueue
# checks once the run is over; with SCHED_RAMP=1 in the wrapper every one of those checks fails.
eval "s20loop_q() $(declare -f s20loop | sed 1d)"
s20loop() { local tag=$1; shift; s20loop_q "$tag" "$@" SCHED_RAMP=0; }
pass() { echo "PASS: ${1/#S23-AC-3:/S23-AC-3 (queue off):}"; }
fail() { echo "FAIL: ${1/#S23-AC-3:/S23-AC-3 (queue off):}"; fails=$((fails + 1)); }

# the fixture's turn.py wrapper records "granted <key>" for a turn the queue gave and "took <key>" for a start it recorded:
# the queue is off when no loop of the run has any
s23q0_noturn() { ! grep -qE '^(granted|took) ' "$S20/$1/turn.calls" 2>/dev/null; }
s23q0_noqueue() {
	local t
	for t in "${kinds[@]}"; do
		ck "S23-AC-3: the start queue is off in the run of ${what[$t]}: turn.py was asked for no turn and recorded no start (SCHED_RAMP=0)" s23q0_noturn "$t"
	done
}
