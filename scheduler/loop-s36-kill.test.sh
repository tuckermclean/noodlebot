#!/bin/bash
# S36-AC-5 (the result check of a role session that run-session.sh did not end by itself): a role session that is killed, or stopped with its
# unit's session, leaves no session.rc and no violation file, and its worktree is still checked and put back by the loop. Two real loops run side by
# side in step (the fake gh and the fake claude of testdata/lib/loop-s36-kill.sh, which extends loop-s36-end.sh's: its role call writes a path its
# rule forbids and then stays alive; the run's fixture of testdata/lib/loop-s36.sh), each with a Claude-pool implementer request whose role session
# writes x.test.sh (the implementer may not write test paths):
#   k  the role session is killed: SIGKILL to run-session.sh's process group (kill-own.sh's rules), so that no session.rc is ever written. The request
#      ends failed with `role violation: ` + the guard's reason (role_end checks the worktree itself), the worktree is as it was before the request
#      (the written file gone), one status-log line says `role violation`, no restart (the role call ran once, the node's starts stay 1), no report.
#      A control request (a reviewer's session that writes nothing) is killed the same way: it ends failed, with no violation, no line and no change.
#   s  the node's own session ends (a question) while the role session is alive: the loop stops the request (role_stop): the result says stopped, the
#      written file is gone (the check ran after the group was gone, the worktree was restored), one status-log line says `role violation` with the reason.
# The folders are under $tmp/S36.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset TMUX
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S36" && S23=$tmp/S36 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"
. "$src/testdata/lib/loop-s36-end.sh"
. "$src/testdata/lib/loop-s36-kill.sh"

unit_starts() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null || echo 0)" = "$2" ]; }
role_calls_are() { [ "$(s36end_rolecalls "$1")" = "$2" ]; }
wt_file_gone() { local wt; wt=$(s36end_wt "$1"); [ -n "$wt" ] && [ -d "$wt" ] && [ ! -e "$wt/$2" ]; }
n_viol_lines() { [ "$(grep -cF 'role violation' "$(s23log "$1")" 2>/dev/null)" = "$2" ]; }
result_failed_plain() {   # roles/<n>/result.json: outcome failed, no `role violation` in its reason, report empty or none
	python3 -I -c 'import json, sys
v = json.load(open(sys.argv[1]))
sys.exit(0 if v.get("outcome") == "failed" and "role violation" not in str(v.get("reason", "")) else 1)' "$(s33rdir "$1" "$2")/result.json" 2>/dev/null
}

echo "== setup: two loops side by side"
for t in k s; do
	s36new "$t" ""
	s36end_write "$t" noodlebot:implementer x.test.sh
	s36end_loop "$t"
	eval "l$t=\$s23pid"
done
for t in k s; do
	s23okw "$t" "setup: node A01 of $t runs (its worktree is known)" 25 s36end_ready "$t"
	s23ok "$t" "setup: the worktree's state is recorded before the request" s36end_base "$t"
	s33todo "$t" "implementer 1 noodlebot:implementer"
done
for t in k s; do
	s23okw "$t" "setup: the implementer's role session of $t has written x.test.sh and is alive" 30 s36k_wrote "$t" 2
done

s23ok k "setup: the role session's request has a session.pid and no session.rc yet" sh -c '[ -s "$1/session.pid" ] && [ ! -e "$1/session.rc" ]' sh "$(s33rdir k 1)"

echo "== S36-AC-5: a role session killed by SIGKILL (no session.rc) is still checked"
s36k_kill k 1
s23okw k "S36-AC-5 (kill): the request ends: roles/1/result.json is written" 40 s36end_has_result k 1
s23ok k "S36-AC-5 (kill): the session ended by the kill, not by itself: roles/1/ holds no session.rc" s36k_norc k 1
s23ok k "S36-AC-5 (kill): result.json: outcome failed, reason 'role violation: ' and the guard's reason, report empty, one route (cat-alpha) that failed" \
	s36end_result_ok k 1 cat-alpha "$S36E_IMPLEMENTER_REASON"
s23ok k "S36-AC-5 (kill): the request holds no report.md" s36end_noreport k 1
s23ok k "S36-AC-5 (kill): roles.py wait --id 1 prints the failed result with the reason, no report path, and exits 0" s36end_wait_ok k 1 "$S36E_IMPLEMENTER_REASON"
s23ok k "S36-AC-5 (kill): the violation file holds the reason (one line)" s36k_viol_ok k 1 "$S36E_IMPLEMENTER_REASON"
s23ok k "S36-AC-5 (kill): the worktree is as it was before the request (HEAD, status, paths, checksums)" s36end_same k
s23ok k "S36-AC-5 (kill): ... and the written file x.test.sh is gone" wt_file_gone k x.test.sh
s23okw k "S36-AC-5 (kill): exactly one status-log line says 'role violation' and holds A01, 'role request 1' and the reason" 10 \
	s36k_line_ok k 1 "$S36E_IMPLEMENTER_REASON"
s23ok k "S36-AC-5 (kill): the role session was run once (fake claude role calls 1) and the node's starts are 1: no restart" role_calls_are k 1
s23ok k "S36-AC-5 (kill): ... the node's starts are 1" unit_starts k 1

echo "== S36-AC-5 control: a killed role session that changed nothing ends failed, with no violation"
s33todo k "slice_reviewer 1 noodlebot:reviewer"
s23ok k "S36-AC-5 control: the reviewer's role session (a second request) is alive" wait_until 30 s36k_wrote k 3   # a plain wait: an earlier failed wait does not shorten it
s36k_kill k 2
s23ok k "S36-AC-5 control: the request ends: roles/2/result.json is written" wait_until 40 s36end_has_result k 2   # a plain wait: an earlier failed wait does not shorten it
s23ok k "S36-AC-5 control: ... no session.rc (it was killed), outcome failed, no 'role violation' in its reason" sh -c '[ ! -e "$1/session.rc" ] && [ ! -e "$1/violation" ]' sh "$(s33rdir k 2)"
s23ok k "S36-AC-5 control: ... result.json: outcome failed and no role violation" result_failed_plain k 2
s23ok k "S36-AC-5 control: ... the worktree is still as before the first request" s36end_same k
s23ok k "S36-AC-5 control: ... and still one status-log line says 'role violation' (the first request's)" n_viol_lines k 1

echo "== S36-AC-5: a role session stopped with its unit's session is still checked"
s36k_endnode s
s23okw s "S36-AC-5 (stop): the node's call ends (a question) and the loop writes roles/1/result.json" 40 s36end_has_result s 1
s23ok s "S36-AC-5 (stop): ... outcome stopped (its unit's session has ended)" s36k_stopped_ok s 1
s23ok s "S36-AC-5 (stop): ... the written file x.test.sh is gone from the worktree (restored)" wt_file_gone s x.test.sh
s23ok s "S36-AC-5 (stop): ... and the worktree is as it was before the request" s36end_same s
s23okw s "S36-AC-5 (stop): exactly one status-log line says 'role violation' and holds A01, 'role request 1' and the reason" 10 \
	s36k_line_ok s 1 "$S36E_IMPLEMENTER_REASON"
s23ok s "S36-AC-5 (stop): the role session was run once and the node's starts are 1" role_calls_are s 1
s23ok s "S36-AC-5 (stop): ... the node's starts are 1" unit_starts s 1

for t in k s; do s23release "$t"; done
s23stop "$lk"
s23stop "$ls"
loop_end
