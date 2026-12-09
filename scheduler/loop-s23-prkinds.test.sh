#!/bin/bash
# S23 model policy (slice 2): the hold on an invalid ~/.config/noodlebot/models.json stops the sessions of pull requests
# too (S23-AC-3: the loop starts no new session; change 2 names an update and a feedback). This file holds the starts of
# start_update (a conflicting bot PR: a spec PR's triage --update, a node PR's node --update) and start_feedback (the pending
# feedback of a node's PR and of a spec PR). The units of the loop's own (node, triage, adopt, resume) are in
# loop-s23-kinds.test.sh, the pickup's small session in loop-s23-pickup.test.sh. Part of the end-to-end test of
# scheduler/loop.sh, on the fixture of the S20 runs (testdata/lib/loop-s20.sh, with the steps of testdata/lib/loop-s23-kinds.sh).
# The policy file is the test's own ~/.config/noodlebot/models.json (the loops run under its HOME).
# Four loops run side by side, each with one unit that starts without a policy file, the start queue on (SCHED_RAMP=1, the
# loop's own default) and the file in place and invalid before their first tick:
#   ks  a conflicting bot spec PR (#21): its update      kf  node I01's pending feedback (PR #11)
#   kp  a conflicting bot node PR (#11): its update      kg  a spec PR's pending feedback (PR #21)
# For 4 loop ticks (counted by the loops' heartbeats, no wall-clock wait) no unit starts, none is written FAILED, and each
# loop's status log has one line that names the file and carries its first problem; after the owner fixes the file every unit
# starts, with no further policy line.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-s23-kinds.sh"

kinds=(ks kp kf kg)
declare -A re=([ks]='/fake:triage --update 21$' [kp]='/fake:node --update 11$' [kf]='/fake:node --feedback 11$'
	[kg]='/fake:triage --feedback 21$')
declare -A unit=([ks]=pr/21 [kp]=pr/11 [kf]=node/I01 [kg]=pr/21)
declare -A what=([ks]="the update of the conflicting spec PR #21" [kp]="the update of the conflicting node PR #11"
	[kf]="the feedback session of node I01 (PR #11)" [kg]="the feedback session of spec PR #21")
# the units: the repositories of the runs and what each one's unit needs
s23k_units() {
	s20repo ks "" "spec/triage-5-upd"
	s20pr ks 21 spec/triage-5-upd CONFLICTING
	s20repo kp "I01:0" "node/I01-first"
	s20pr kp 11 node/I01-first CONFLICTING
	s20repo kf "I01:0" "node/I01-first"
	s20pr kf 11 node/I01-first MERGEABLE
	s20feedback kf I01 11 node/I01-first
	s20repo kg "" "spec/triage-5-fb"
	s20pr kg 21 spec/triage-5-fb MERGEABLE
	s20prfeedback kg 21 spec/triage-5-fb
}

echo "== S23-AC-3: an invalid policy file holds the updates and the feedback sessions of pull requests; a fixed file lets them go ahead"
s23kinds_run
loop_end
