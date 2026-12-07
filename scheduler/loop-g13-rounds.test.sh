#!/bin/bash
# G13-AC-5: with SCHED_REVIEW_ROUNDS=2 two reviewer-started feedback sessions on a PR run, the third reviewer REQUEST_CHANGES starts none and leaves the hold, an owner comment then starts one session holding both, and the reviewer's next REQUEST_CHANGES starts one again. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

rl6 0.01 $(($(date +%s) + 7200))
g13_login
SCHED_REVIEW_ROUNDS=2 loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first
x=$state/node/X01
# g13_round <id> <run>: the head moves, the reviewer requests changes at the new head; session <run> starts and ends.
g13_round() {
	g13_move 11
	waitf 10 g13_seen_head 11 "$(g13_head 11)" || return 1
	g13_cr 11 "$1" "round $2 finding"
	waitf 15 runsis fbnode.11 "$2" && waitf 10 g13_done "$x"
}
ok "G13-AC-5: the reviewer's first REQUEST_CHANGES starts a feedback session" g13_round 601 1
ok "G13-AC-5: its second, at the next head, starts a second" g13_round 602 2
g13_move 11; h3=$(g13_head 11)
waitf 10 g13_seen_head 11 "$h3"
g13_cr 11 603 'round 3 finding'
ok "G13-AC-5: the third, at the next head, leaves the hold feedback/<N>.held" waitf 15 sh -c "[ -s '$state/feedback/11.held' ]"
wait_ticks 2
ok "G13-AC-5: and starts no session" runsis fbnode.11 2
ok "G13-AC-5: the hold names the head and the count" sh -c "grep -qx 'head $h3' '$state/feedback/11.held' && grep -qx 'rounds 2' '$state/feedback/11.held'"
ok "G13-AC-5: nothing is handed over meanwhile" test ! -e "$x/FEEDBACK.md"
fbadd 11 conversation 604 'the owner wants it done too'
ok "G13-AC-5: an owner comment then starts one feedback session" waitf 15 runsis fbnode.11 3
ok "G13-AC-5: its FEEDBACK.md holds the owner's comment" g03_seen fbnode.11.3 11 conversation 604
ok "G13-AC-5: and the reviewer's held review" g03_seen fbnode.11.3 11 review 603
ok "G13-AC-5: the hold is removed" waitf 5 test ! -e "$state/feedback/11.held"
waitf 10 g13_done "$x"
ok "G13-AC-5: the reviewer's next REQUEST_CHANGES at the head that session pushed starts one again" g13_round 605 4
g03_stop
loop_end
