#!/bin/bash
# G13-AC-3: a waiting QUESTION.md of the PR's unit holds the reviewer App's REQUEST_CHANGES feedback until it is answered, as it holds the owner's. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

rl6 0.01 $(($(date +%s) + 7200))
g13_login
loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first
# a waiting QUESTION.md of the PR's unit holds the reviewer's feedback until it is answered
y=$state/node/X02
echo "Q1: which one?" >"$y/QUESTION.md"
g03_hold fbnode.12
g13_cr 12 521 'the follow-up misses a test'
wait_ticks 2
ok "G13-AC-3: a waiting QUESTION.md holds the reviewer's feedback: no session starts" runsis fbnode.12 0
ok "G13-AC-3: and nothing is handed over meanwhile" test ! -e "$y/FEEDBACK.md"
echo "Q1: the first" >"$y/ANSWER.md"
ok "G13-AC-3: the answer ends the hold: the held feedback starts one session" waitf 12 runsis fbnode.12 1
ok "G13-AC-3: its FEEDBACK.md holds the reviewer's review" g03_seen fbnode.12.1 12 review 521
g03_release fbnode.12
g03_stop
loop_end
