#!/bin/bash
# G17-AC-3: with ~/.config/noodlebot/spec-update-approved, of three CONFLICTING bot spec PRs the one with an outstanding owner CHANGES_REQUESTED review gets one feedback session and no update session, the one approved at its head with no feedback gets one update session, the one with neither gets no session. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g17.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g17.sh"

# PR 171 (A) has feedback, PR 172 (B) is approved at its head, PR 173 (C) has neither; all three conflict with main
for p in a:171 b:172 c:173; do
	g01branch "spec/g17-${p%%:*}" "${g01base}  - {id: X03, name: g17${p%%:*}, deps: []}\n"
	echo "${p##*:} spec/g17-${p%%:*} app/noodlebot true CONFLICTING" >>"$GD/prs.tsv"
done
g13_login
g17_gate

rl6 0.01 $(($(date +%s) + 7200))
loop6
ok "G17 setup: the first tick records the open PRs' feedback" g03_first
g17_owner_review 171 201 CHANGES_REQUESTED 'please rework the node names'
g17_owner_review 172 202 APPROVED 'looks good'
ok "G17-AC-3: the spec PR with an owner CHANGES_REQUESTED review gets one feedback session" waitf 15 runsis fbspec.171 1
ok "G17-AC-3: the spec PR approved at its head with no feedback gets one update session" waitf 15 runsis update.172 1
ok "G17 setup: both sessions are over" waitf 10 sh -c "[ ! -e '$state/pr/171/session.pid' ] && [ ! -e '$state/pr/172/session.pid' ]"
wait_ticks 4
ok "G17-AC-3: the PR with feedback gets no update session" runsis update.171 0
ok "G17-AC-3: and its feedback session ran once" runsis fbspec.171 1
ok "G17-AC-3: the approved PR gets no feedback session" runsis fbspec.172 0
ok "G17-AC-3: and its update session ran once" runsis update.172 1
ok "G17-AC-3: the PR with neither gets no update session" runsis update.173 0
ok "G17-AC-3: and no feedback session" runsis fbspec.173 0

g03_stop
loop_end
