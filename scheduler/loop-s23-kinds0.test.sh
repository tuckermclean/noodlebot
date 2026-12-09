#!/bin/bash
# S23 model policy (slice 2, fix round): the hold on an invalid ~/.config/noodlebot/models.json with the start queue OFF
# (SCHED_RAMP=0, the setting of the loop tests). loop-s23-kinds.test.sh runs these cases with the queue on (SCHED_RAMP=1, the
# loop's own default), where a unit that waits for its start is handed to the queue and queue_round's early return under the
# hold alone stops every start; this file is the same four runs with the queue off, where each start is made by the tick's
# own step and the hold must be in each of them (S23-AC-3: the loop starts no new session; change 2 names a node, a triage,
# an adopt and a resume). A hold that only stops the queue starts nothing with the queue on and everything with it off:
# the steps of the triage (start_triage), the adoption (adopt_step, start_adopt) and the resume of a session idle by the usage
# limit (resume_idle) are guarded one by one, and the node's (the ready loop) too. The updates and the feedback sessions of
# pull requests are in loop-s23-prkinds0.test.sh, the RELEASE marker in loop-s23-release.test.sh. Part of the end-to-end test
# of scheduler/loop.sh, on the fixture of the S20 runs (testdata/lib/loop-s20.sh, with the steps of
# testdata/lib/loop-s23-kinds.sh, started with the queue off by testdata/lib/loop-s23-queue0.sh). The policy file is the
# test's own ~/.config/noodlebot/models.json (the loops run under its HOME).
# Four loops run side by side, each with one unit that starts without a policy file, the start queue off and the file in
# place and invalid before their first tick:
#   kn  a ready node K01                                 ka  the adoption's scaffold unit (the repository has no graph)
#   kt  an issue (#5) the owner labelled noodlebot       kr  node K01's session, idle by the usage limit: its resume
# For 4 loop ticks (counted by the loops' heartbeats, no wall-clock wait) no unit starts or resumes, none is written
# FAILED, and each loop's status log has one line that names the file and carries its first problem; after the owner fixes
# the file every unit starts or resumes at once (no queue, no turn), with no further policy line.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-s23-kinds.sh"
. "$src/testdata/lib/loop-s23-queue0.sh"

kinds=(kn kt ka kr)
declare -A re=([kn]='/fake:node K01$' [kt]='/fake:triage 5$' [ka]='/fake:adopt ')
declare -A unit=([kn]=node/K01 [kt]=issue/5 [ka]=adopt/scaffold [kr]=node/K01)
declare -A what=([kn]="the ready node K01" [kt]="the triage of the labelled issue #5" [ka]="the adoption's scaffold unit"
	[kr]="the resume of node K01's session idle by the usage limit")
# the units: the repositories of the runs and what each one's unit needs
s23k_units() {
	s20repo kn "K01:0"
	s20repo kt ""
	s20issue kt 5 noodlebot
	s20repo ka "" "" nograph
	s20repo kr "K01:0"
	mkdir -p "$(s20state kr)/node/K01"
	ck "S23-AC-3: setup: node K01's session of the resume run is idle by the usage limit (a live session the loop would resume)" s20idle kr node K01
	kr_pid=$(cat "$(s20state kr)/node/K01/session.pid" 2>/dev/null)
}

echo "== S23-AC-3 (queue off): an invalid policy file holds the start of a node, a triage, an adoption and a resume; a fixed file lets them go ahead"
s23kinds_run
s23q0_noqueue
loop_end
