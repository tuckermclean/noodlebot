#!/bin/bash
# S36-AC-5, slice 5 (the whole-node review's finding 5: loop-s36-end.test.sh's sessions end rc 0, so it cannot tell a violation from a restart): a role
# session (an implementer) that breaks its rule AND ends by the plan's usage limit (the fake claude of testdata/lib/loop-s36-limit.sh writes x.test.sh, prints the
# rejected usage reading and the limit result, exits 1) ends its request failed with `role violation: <the implementer's reason>`, not restarted on another
# pick: one role call (still one three ticks later), the node's starts 1, no `restarting after` in the request's status or the status log, one route
# (failed), the worktree as it was. One real loop; the folders are under $tmp/S36.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
mv "$S23" "$tmp/S36" && S23=$tmp/S36 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"
. "$src/testdata/lib/loop-s36-end.sh"
. "$src/testdata/lib/loop-s36-limit.sh"

t=lm
no_restart() {   # no status line of the request or the log says the request restarts; one role call; the node's starts 1
	local q; q=$(s33rdir "$t" 1)
	! grep -qs 'restarting after' "$q/status" "$(s23log "$t")" && [ "$(s36end_rolecalls "$t")" = 1 ] && [ "$(cat "$(s33unit "$t")/starts" 2>/dev/null || echo 0)" = 1 ]
}
violation_rc1() {   # the violation file holds the implementer's reason (one line); session.rc keeps the session's own exit code 1
	local q f; q=$(s33rdir "$t" 1); f=$q/violation
	[ -s "$f" ] && [ "$(grep -c . "$f")" = 1 ] && grep -qF -- "$S36E_IMPLEMENTER_REASON" "$f" && [ "$(cat "$q/session.rc" 2>/dev/null)" = 1 ]
}

echo "== setup: one loop; an implementer whose role session writes x.test.sh and ends by the usage limit"
s36new "$t" ""
s36end_write "$t" noodlebot:implementer x.test.sh
s36end_loop "$t"
l=$s23pid
s23okw "$t" "setup: node A01 runs (its worktree is known)" 25 s36end_ready "$t"
s23ok "$t" "setup: the worktree's state is recorded before the request" s36end_base "$t"
s33todo "$t" "implementer 1 noodlebot:implementer"

echo "== S36-AC-5: a violation ending by the usage limit ends the request failed, not restarted"
s23okw "$t" "S36-AC-5 (limit): the request ends: roles/1/result.json is written" 40 s36end_has_result "$t" 1
s23ok "$t" "S36-AC-5 (limit): result.json: outcome failed, 'role violation: ' and the implementer's reason, report empty, one route (cat-alpha) that failed" \
	s36end_result_ok "$t" 1 cat-alpha "$S36E_IMPLEMENTER_REASON"
s23ok "$t" "S36-AC-5 (limit): the request holds no report.md" s36end_noreport "$t" 1
s23ok "$t" "S36-AC-5 (limit): the violation file holds the reason and session.rc is the session's own 1" violation_rc1
s23ok "$t" "S36-AC-5 (limit): the worktree is as it was before the request, x.test.sh gone" s36end_same "$t"
s23okw "$t" "S36-AC-5 (limit): exactly one status-log line says 'role violation' (A01, request 1, implementer, cat-alpha, the reason)" 10 \
	s36end_line_ok "$t" 1 implementer cat-alpha "$S36E_IMPLEMENTER_REASON"
s23ok "$t" "S36-AC-5 (limit): not restarted sideways: one role call, no 'restarting after' status, the node's starts are 1" no_restart
s23ticks 3 "$t" || fail "S36-AC-5: setup: the loop went through three more ticks"
s23ok "$t" "S36-AC-5 (limit): three ticks later still one role call, no restart status, the failed result and one 'role violation' line" \
	sh -c 'grep -q "\"outcome\": \"failed\"" "$1/result.json" && [ "$(grep -cF "role violation" "$2")" = 1 ]' sh "$(s33rdir "$t" 1)" "$(s23log "$t")"
s23ok "$t" "S36-AC-5 (limit): ... and no role call besides the first" no_restart

s23release "$t"
s23stop "$l"
loop_end
