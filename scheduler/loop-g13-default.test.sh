#!/bin/bash
# G13-AC-5 (unset): with SCHED_REVIEW_ROUNDS unset the cap is 3: with two reviewer-started sessions counted a third runs, the next reviewer REQUEST_CHANGES starts none and leaves the hold. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

rl6 0.01 $(($(date +%s) + 7200))
g13_login
unset SCHED_REVIEW_ROUNDS
loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first
# two reviewer-started sessions are already counted (feedback/<N>.rounds, one line): with the cap 3 the third starts, the fourth is held
echo 2 >"$state/feedback/11.rounds"
x=$state/node/X01
g13_round() {
	g13_move 11
	waitf 10 g13_seen_head 11 "$(g13_head 11)" || return 1
	g13_cr 11 "$1" "round $2 finding"
	waitf 15 runsis fbnode.11 "$2" && waitf 10 g13_done "$x"
}
ok "G13-AC-5: unset, a third reviewer-started session starts (the cap is 3, not 2)" g13_round 703 1
g13_move 11; h4=$(g13_head 11)
waitf 10 g13_seen_head 11 "$h4"
g13_cr 11 704 'round 4 finding'
ok "G13-AC-5: unset, the next leaves the hold feedback/<N>.held" waitf 15 sh -c "[ -s '$state/feedback/11.held' ]"
wait_ticks 2
ok "G13-AC-5: and starts no session" runsis fbnode.11 1
ok "G13-AC-5: the hold names the head and the count 3" sh -c "grep -qx 'head $h4' '$state/feedback/11.held' && grep -qx 'rounds 3' '$state/feedback/11.held'"
g03_stop
loop_end
