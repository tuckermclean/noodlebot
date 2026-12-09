#!/bin/bash
# G13-AC-3: the reviewer App's REQUEST_CHANGES review at a bot PR's current head starts one feedback session for the PR; the same review once the head moved starts none; a waiting QUESTION.md holds it as it holds the owner's. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

rl6 0.01 $(($(date +%s) + 7200))
g13_nologin
loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first
x=$state/node/X01
# no reviewer-login file: the reviewer's review is nobody's feedback
g13_cr 11 501 'please split this function'
g13_inline 11 502 501 'name this constant'
wait_ticks 2
ok "G13-AC-3: without ~/.config/noodlebot/reviewer-login a reviewer REQUEST_CHANGES starts nothing" runsis fbnode.11 0
# with the file: the same review at the PR's head is feedback
g03_hold fbnode.11
g13_login
ok "G13-AC-3: a reviewer REQUEST_CHANGES at the PR's current head starts one feedback session for the PR" waitf 15 runsis fbnode.11 1
ok "G13-AC-3: it is the node's feedback session on PR 11 (/noodlebot:node --feedback 11)" grep -qF "fbnode 11 run 1 /noodlebot:node --feedback 11 |" "$GD/claude.log"
ok "G13-AC-3: its FEEDBACK.md holds the review and its inline comment, each once" sh -c "grep -qF '$(fburl 11 review 501)' '$GD/fbseen.fbnode.11.1' && grep -qF '$(fburl 11 line 502)' '$GD/fbseen.fbnode.11.1' && [ \"\$(grep -c '^kind: ' '$GD/fbseen.fbnode.11.1')\" = 2 ]"
g03_release fbnode.11
ok "G13 setup: that session ends" waitf 10 g13_done "$x"

# a review at a head that has moved: the listing fails meanwhile, so that its first sight of the review is after the move
old=$(g13_head 11)
touch "$GD/fb.fail"
g13_cr 11 511 'rename the module' "$old"
g13_move 11
new=$(g13_head 11)
ok "G13 setup: the loop's list names the PR's moved head" waitf 10 g13_seen_head 11 "$new"
rm -f "$GD/fb.fail"
wait_ticks 3
ok "G13-AC-3: the same review once the head moved starts none" runsis fbnode.11 1
ok "G13-AC-3: and hands nothing over" test ! -e "$x/FEEDBACK.md"

g03_stop
loop_end
