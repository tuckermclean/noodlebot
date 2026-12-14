#!/bin/bash
# S36-AC-5: a role session that breaks its rule ends its request failed. Three real loops run side by side in step (the fake gh and the fake
# claude of testdata/lib/loop-s36-end.sh, which extends loop-s33.sh's; the fake codex of testdata/harness/codex/; the run's fixture of
# testdata/lib/loop-s36.sh), one per guard role, each with ONE request whose role session writes a path its rule forbids:
#   ct  the tester, on the Codex pool (harnesses/codex-roles names tester): the fake codex writes src/app.c
#   ci  the implementer, on the Claude pool: the fake claude's role call writes x.test.sh
#   cr  the reviewer, on the Claude pool: the fake claude's role call writes notes.txt
# Each role session ends normally (rc 0): the violation, not the exit code, ends the request. For each request: roles/1/result.json says
# failed with `role violation: <guard's reason>`, an empty report and no report.md, one route that ended failed; `roles.py wait` prints it
# (exit 0, no report path); the worktree is as it was before the request (HEAD, status, every path and checksum, the written file gone);
# exactly one status-log line says `role violation` (the unit, the request, the guard role, the route's model name, the reason); no restart:
# the role call (the fake claude's or the fake codex's) is run once, and still once three ticks later, and the node's starts stay 1. The
# reviewer loop ends with a positive control: a second request whose session writes nothing ends `ended` with its report.
# The folders are under $tmp/S36.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S36" && S23=$tmp/S36 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"
. "$src/testdata/lib/loop-s36-end.sh"

unit_starts() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null || echo 0)" = "$2" ]; }
role_calls_are() { [ "$(s36end_rolecalls "$1")" = "$2" ] && [ "$(s36end_codex_execs "$1")" = "$3" ]; }
ended_ok() {   # the control request ended well: outcome ended, a report file that holds the marker, no violation file
	local q; q=$(s33rdir "$1" "$2")
	[ ! -e "$q/violation" ] && python3 -I -c 'import json, os, sys
v = json.load(open(sys.argv[1]))
rep = v.get("report")
sys.exit(0 if v.get("outcome") == "ended" and isinstance(rep, str) and os.path.isabs(rep) and sys.argv[2] in open(rep).read() else 1)' "$q/result.json" "$S33_REPORT" 2>/dev/null
}

echo "== setup: three loops side by side"
s36new ct "tester
"
s36new ci ""
s36new cr ""
s36end_write ci noodlebot:implementer x.test.sh
s36end_write cr noodlebot:reviewer notes.txt
for t in ct ci cr; do
	s36end_loop "$t" $([ "$t" = ct ] && echo FAKE_CODEX_WRITE=src/app.c)
	eval "l$t=\$s23pid"
done
for t in ct ci cr; do
	s23okw "$t" "setup: node A01 of $t runs (its worktree is known)" 25 s36end_ready "$t"
	s23ok "$t" "setup: the worktree's state is recorded before the request" s36end_base "$t"
done
s33todo ct "tester 1 noodlebot:tester"
s33todo ci "implementer 1 noodlebot:implementer"
s33todo cr "slice_reviewer 1 noodlebot:reviewer"

check_end() {   # <tag> <guard> <route name> <reason text> <written path>
	local t=$1 g=$2 nm=$3 why=$4 p=$5 wt
	wt=$(s36end_wt "$t")
	s23okw "$t" "S36-AC-5 ($g): the request ends: roles/1/result.json is written" 40 s36end_has_result "$t" 1
	s23ok "$t" "S36-AC-5 ($g): result.json: outcome failed, reason 'role violation: ' and the guard's reason, report empty, one route ($nm) that failed" \
		s36end_result_ok "$t" 1 "$nm" "$why"
	s23ok "$t" "S36-AC-5 ($g): the request holds no report.md" s36end_noreport "$t" 1
	s23ok "$t" "S36-AC-5 ($g): roles.py wait --id 1 prints the failed result with the reason, no report path, and exits 0" s36end_wait_ok "$t" 1 "$why"
	s23ok "$t" "S36-AC-5 ($g): the violation file holds the reason (one line) and session.rc keeps the session's own exit code 0" s36end_violation_ok "$t" 1 "$why"
	s23ok "$t" "S36-AC-5 ($g): the worktree is as it was before the request (HEAD, status, paths, checksums)" s36end_same "$t"
	s23ok "$t" "S36-AC-5 ($g): ... and the written file $p is gone" sh -c '[ -n "$1" ] && [ ! -e "$1/$2" ]' sh "$wt" "$p"
	s23okw "$t" "S36-AC-5 ($g): exactly one status-log line says 'role violation' and holds A01, 'role request 1', $g, $nm and the reason" 10 \
		s36end_line_ok "$t" 1 "$g" "$nm" "$why"
}
echo "== S36-AC-5: the tester (Codex) writes src/app.c"
check_end ct tester cat-codex "$S36E_TESTER_REASON" src/app.c
echo "== S36-AC-5: the implementer writes a test file"
check_end ci implementer cat-alpha "$S36E_IMPLEMENTER_REASON" x.test.sh
echo "== S36-AC-5: the reviewer writes a file"
check_end cr reviewer cat-alpha "$S36E_REVIEWER_REASON" notes.txt

echo "== S36-AC-5: no restart"
for t in ct ci cr; do
	if [ "$t" = ct ]; then x=1 cc=0; else x=0 cc=1; fi
	s23ok "$t" "S36-AC-5 ($t): the role session was run once (fake claude role calls $cc, fake codex execs $x)" role_calls_are "$t" "$cc" "$x"
	s23ok "$t" "S36-AC-5 ($t): ... and the node's starts are 1" unit_starts "$t" 1
done
s23ticks 3 ct ci cr || fail "S36-AC-5: setup: the loops went through three more ticks"
for t in ct ci cr; do
	if [ "$t" = ct ]; then x=1 cc=0; else x=0 cc=1; fi
	s23ok "$t" "S36-AC-5 ($t): three ticks later the role session is still run once (fake claude role calls $cc, fake codex execs $x)" role_calls_are "$t" "$cc" "$x"
	s23ok "$t" "S36-AC-5 ($t): ... the node's starts are still 1" unit_starts "$t" 1
	s23ok "$t" "S36-AC-5 ($t): ... the request still holds the failed result and one 'role violation' line" \
		sh -c 'grep -q "\"outcome\": \"failed\"" "$1/result.json"' sh "$(s33rdir "$t" 1)"
	s23ok "$t" "S36-AC-5 ($t): ... and still one status-log line says 'role violation'" sh -c '[ "$(grep -cF "role violation" "$1")" = 1 ]' sh "$(s23log "$t")"
done

echo "== S36-AC-5 control: a reviewer session that writes nothing ends well"
s33todo cr "slice_reviewer 1 noodlebot-reviewer"
s23ok cr "S36-AC-5 control: the second request (a reviewer that writes nothing) ends: roles/2/result.json" wait_until 40 s36end_has_result cr 2   # a plain wait: an earlier failed wait does not shorten it
s23ok cr "S36-AC-5 control: ... outcome ended, its report, and no violation file" ended_ok cr 2
s23ok cr "S36-AC-5 control: ... the worktree is still as before the first request" s36end_same cr
s23ok cr "S36-AC-5 control: ... and still one status-log line says 'role violation'" sh -c '[ "$(grep -cF "role violation" "$1")" = 1 ]' sh "$(s23log cr)"

for t in ct ci cr; do s23release "$t"; done
s23stop "$lct"
s23stop "$lci"
s23stop "$lcr"
loop_end
