#!/bin/sh
# S33 role-sessions (S33-AC-1): scheduler/roles.py, the in-session role request command. A node session asks with
# `python3 -I roles.py ...` and NOODLEBOT_STATE = its unit's state folder (the only place roles.py reads the state from):
#   start --role R --rung K --agent NAME [--as G] --prompt-file F
#       R in tester implementer slice_reviewer final_reviewer difficult; K an integer >= 1; F readable. Claims the lowest
#       unused <n> by mkdir under roles/, writes roles/<n>/prompt.md and then roles/<n>/request.json (keys id role rung agent
#       guard) each by temp file and rename, prints <n>, exit 0. guard: tester / implementer / reviewer (slice_reviewer and
#       final_reviewer); difficult takes it from --as (required there). Refusals (unknown role, rung < 1 or not an integer,
#       unreadable prompt, missing or not-a-folder NOODLEBOT_STATE, difficult without --as): exit 2, a message on stderr,
#       no roles/<n>/request.json.
#   wait --id N [--timeout S]
#       roles/<n>/result.json present: its JSON on one line, exit 0. Else polls (NOODLEBOT_ROLES_POLL seconds, default 1)
#       until the result appears or S (default 300, clamped to 540, 0 = one look) passes, then prints the roles/<n>/status
#       line (`running`, `waiting: <reason>`; `waiting: not served yet` when missing) and exits 3. Unknown id: exit 2.
#   ladder --role R
#       prints the length of R's ladder in $NOODLEBOT_STATE/models.json (a version 2 policy copy). Unknown role or
#       unreadable copy: exit 2.
# A refusal is checked as roles.py's own: a python "can't open file" (roles.py missing) is not a refusal. Every check prints
# PASS or FAIL on a line of its own.
#   sh scheduler/roles.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S33-roles.XXXXXX") && [ -d "$tmp" ] || exit 1
bgpids=
cleanup() {
	for p in $bgpids; do kill "$p" 2>/dev/null; done # the background writers this file started
	chmod -R u+w "$tmp" 2>/dev/null
	rm -rf "$tmp"
}
trap cleanup EXIT
. "$src/testdata/lib/common.sh"
unset NOODLEBOT_STATE NOODLEBOT_ROLES NOODLEBOT_MODELS NOODLEBOT_ROLES_POLL

POLL=0.2
nst=0
# fresh: a new unit state folder, its path in $st
fresh() {
	nst=$((nst + 1))
	st=$tmp/state$nst
	mkdir -p "$st"
}
# R <args>: roles.py in $st; $out, $err, $rc
R() {
	out=$(NOODLEBOT_STATE=$st NOODLEBOT_ROLES_POLL=$POLL python3 -I "$src/roles.py" "$@" 2>"$tmp/err.txt")
	rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
}
ownerr() { case $err in *"can't open file"*) return 1 ;; esac; return 0; }
# refused <name> <args>: exit 2, a message of roles.py's on stderr, no request.json under $st/roles
refused() {
	_n=$1
	shift
	R "$@"
	_cnt=$(find "$st/roles" -name request.json 2>/dev/null | wc -l)
	if [ "$rc" = 2 ] && [ -n "$err" ] && ownerr && [ "$_cnt" = 0 ]; then
		pass "$_n"
	else
		fail "$_n (rc=$rc, request files $_cnt, err: $err)"
	fi
}
# jget <file> <key>: a key of a JSON file
jget() { python3 -I -c 'import json,sys; v=json.load(open(sys.argv[1]))[sys.argv[2]]; print(v)' "$1" "$2" 2>/dev/null; }
now_ms() { echo $(($(date +%s%N) / 1000000)); }

printf 'Write the tests.\nSecond line.\n' >"$tmp/prompt.txt"

# --- start: request, prompt, id ---
fresh
R start --role tester --rung 2 --agent noodlebot-tester --prompt-file "$tmp/prompt.txt"
if [ "$rc" = 0 ] && [ "$out" = 1 ]; then pass "S33-AC-1 start prints id 1, exit 0"; else fail "S33-AC-1 start prints id 1, exit 0 (rc=$rc out=$out err=$err)"; fi
req=$st/roles/1/request.json
if [ "$(jget "$req" id)" = 1 ] && [ "$(jget "$req" role)" = tester ] && [ "$(jget "$req" rung)" = 2 ] &&
	[ "$(jget "$req" agent)" = noodlebot-tester ] && [ "$(jget "$req" guard)" = tester ]; then
	pass "S33-AC-1 request.json holds id, role, rung, agent, guard"
else
	fail "S33-AC-1 request.json holds id, role, rung, agent, guard"
fi
if [ -f "$st/roles/1/prompt.md" ] && cmp -s "$tmp/prompt.txt" "$st/roles/1/prompt.md"; then
	pass "S33-AC-1 prompt.md is a copy of the prompt file"
else
	fail "S33-AC-1 prompt.md is a copy of the prompt file"
fi
left=$(ls -A "$st/roles/1" 2>/dev/null | tr '\n' ' ')
if [ "$left" = "prompt.md request.json " ]; then pass "S33-AC-1 no temp file left in roles/1"; else fail "S33-AC-1 no temp file left in roles/1 (has: $left)"; fi
top=$(ls -A "$st/roles" 2>/dev/null | tr '\n' ' ')
if [ "$top" = "1 " ]; then pass "S33-AC-1 roles/ holds only the request folder"; else fail "S33-AC-1 roles/ holds only the request folder (has: $top)"; fi
R start --role implementer --rung 1 --agent noodlebot-implementer --prompt-file "$tmp/prompt.txt"
if [ "$rc" = 0 ] && [ "$out" = 2 ] && [ -f "$st/roles/2/request.json" ]; then pass "S33-AC-1 a second start prints 2"; else fail "S33-AC-1 a second start prints 2 (rc=$rc out=$out)"; fi

# --- guard role per policy role ---
guardof() { # <role> [--as G]: sets $g to the guard written for a start of that role in a fresh state
	_r=$1
	shift
	fresh
	R start --role "$_r" --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt" "$@"
	g=$(jget "$st/roles/1/request.json" guard)
}
guardis() { # <want> <role> [--as G]
	_w=$1
	shift
	guardof "$@"
	if [ "$g" = "$_w" ]; then pass "S33-AC-1 guard of $* is $_w"; else fail "S33-AC-1 guard of $* is $_w (got: $g)"; fi
}
guardis tester tester
guardis implementer implementer
guardis reviewer slice_reviewer
guardis reviewer final_reviewer
guardis implementer difficult --as implementer
guardis reviewer difficult --as reviewer
guardis tester difficult --as tester

# --- start refusals ---
fresh
refused "S33-AC-1 start refuses an unknown role" start --role janitor --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt"
fresh
refused "S33-AC-1 start refuses rung 0" start --role tester --rung 0 --agent a1 --prompt-file "$tmp/prompt.txt"
fresh
refused "S33-AC-1 start refuses rung x" start --role tester --rung x --agent a1 --prompt-file "$tmp/prompt.txt"
fresh
refused "S33-AC-1 start refuses a missing prompt file" start --role tester --rung 1 --agent a1 --prompt-file "$tmp/no-such-prompt"
fresh
mkdir "$tmp/promptdir"
refused "S33-AC-1 start refuses a prompt that is a folder" start --role tester --rung 1 --agent a1 --prompt-file "$tmp/promptdir"
fresh
refused "S33-AC-1 start refuses difficult without --as" start --role difficult --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt"
fresh
refused "S33-AC-1 start refuses a bad --as" start --role difficult --as janitor --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt"
fresh
refused "S33-AC-1 start refuses an --as that is not the role's own guard role" start --role tester --as reviewer --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt"
# a missing state folder: NOODLEBOT_STATE unset, empty, a file, a missing path
nostate() { # <name> <how>: NOODLEBOT_STATE as <how>; nothing written under $tmp/nostate
	_o=$(
		case $2 in
		unset) env -u NOODLEBOT_STATE python3 -I "$src/roles.py" start --role tester --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt" ;;
		*) NOODLEBOT_STATE=$3 python3 -I "$src/roles.py" start --role tester --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt" ;;
		esac 2>"$tmp/err.txt"
	)
	_rc=$?
	err=$(cat "$tmp/err.txt" 2>/dev/null)
	if [ "$_rc" = 2 ] && [ -z "$_o" ] && [ -n "$err" ] && ownerr && [ ! -e "${3:-$tmp/none}/roles" ] && [ ! -e "$tmp/no-such-state" ]; then pass "$1"; else fail "$1 (rc=$_rc out=$_o err=$err)"; fi
}
nostate "S33-AC-1 start refuses NOODLEBOT_STATE unset" unset
nostate "S33-AC-1 start refuses NOODLEBOT_STATE empty" set ""
: >"$tmp/afile"
nostate "S33-AC-1 start refuses NOODLEBOT_STATE that is a file" set "$tmp/afile"
nostate "S33-AC-1 start refuses NOODLEBOT_STATE that does not exist" set "$tmp/no-such-state"

# --- wait ---
fresh
R start --role tester --rung 1 --agent a1 --prompt-file "$tmp/prompt.txt" >/dev/null
printf 'running\n' >"$st/roles/1/status"
t0=$(now_ms)
R wait --id 1 --timeout 1
t1=$(now_ms)
if [ "$rc" = 3 ] && [ "$out" = running ]; then pass "S33-AC-1 wait prints running, exit 3 without a result"; else fail "S33-AC-1 wait prints running, exit 3 without a result (rc=$rc out=$out err=$err)"; fi
if [ "$rc" = 3 ] && [ $((t1 - t0)) -ge 800 ] && [ $((t1 - t0)) -lt 5000 ]; then pass "S33-AC-1 wait returns by its --timeout 1 (took $((t1 - t0)) ms)"; else fail "S33-AC-1 wait returns by its --timeout 1 (took $((t1 - t0)) ms, rc=$rc)"; fi
printf 'waiting: no eligible pool\n' >"$st/roles/1/status"
R wait --id 1 --timeout 1
if [ "$rc" = 3 ] && [ "$out" = "waiting: no eligible pool" ]; then pass "S33-AC-1 wait prints waiting: <reason>, exit 3"; else fail "S33-AC-1 wait prints waiting: <reason>, exit 3 (rc=$rc out=$out)"; fi
rm -f "$st/roles/1/status"
R wait --id 1 --timeout 0
if [ "$rc" = 3 ] && [ "$out" = "waiting: not served yet" ]; then pass "S33-AC-1 wait with no status file prints waiting: not served yet, exit 3"; else fail "S33-AC-1 wait with no status file prints waiting: not served yet, exit 3 (rc=$rc out=$out)"; fi
printf 'running\n' >"$st/roles/1/status"
t0=$(now_ms)
R wait --id 1 --timeout 0
t1=$(now_ms)
if [ "$rc" = 3 ] && [ "$out" = running ] && [ $((t1 - t0)) -lt 1500 ]; then pass "S33-AC-1 wait --timeout 0 is one look"; else fail "S33-AC-1 wait --timeout 0 is one look (rc=$rc out=$out, $((t1 - t0)) ms)"; fi

# a result written by rename while wait polls ends the wait before its timeout
(
	# nothing can be observed about when wait is polling: a short fixed delay, then the loop's write-by-rename
	sleep 0.6
	printf '{"outcome": "ended", "report": "/r/report.md", "routes": []}\n' >"$st/roles/1/result.json.tmp" &&
		mv "$st/roles/1/result.json.tmp" "$st/roles/1/result.json"
) &
bgpids="$bgpids $!"
t0=$(now_ms)
R wait --id 1 --timeout 20
t1=$(now_ms)
okjson=$(printf '%s' "$out" | python3 -I -c 'import json,sys; d=json.load(sys.stdin); print(d["outcome"], d["report"])' 2>/dev/null)
if [ "$rc" = 0 ] && [ "$okjson" = "ended /r/report.md" ]; then pass "S33-AC-1 wait returns the result written while it polled, exit 0"; else fail "S33-AC-1 wait returns the result written while it polled, exit 0 (rc=$rc out=$out)"; fi
if [ "$rc" = 0 ] && [ $((t1 - t0)) -lt 8000 ]; then pass "S33-AC-1 wait returned before its timeout (took $((t1 - t0)) ms of 20000)"; else fail "S33-AC-1 wait returned before its timeout (took $((t1 - t0)) ms, rc=$rc)"; fi
lines=$(printf '%s\n' "$out" | wc -l)
if [ "$rc" = 0 ] && [ "$lines" = 1 ]; then pass "S33-AC-1 the result is printed on one line"; else fail "S33-AC-1 the result is printed on one line ($lines lines)"; fi
# a result wins over a status; a timeout above 540 is clamped, so a result present returns at once
t0=$(now_ms)
R wait --id 1 --timeout 9999
t1=$(now_ms)
if [ "$rc" = 0 ] && [ $((t1 - t0)) -lt 3000 ]; then pass "S33-AC-1 wait --timeout 9999 with a result returns at once, exit 0"; else fail "S33-AC-1 wait --timeout 9999 with a result returns at once, exit 0 (rc=$rc, $((t1 - t0)) ms)"; fi
R wait --id 1
if [ "$rc" = 0 ] && [ "$out" != running ]; then pass "S33-AC-1 wait with a result and the default timeout returns the result"; else fail "S33-AC-1 wait with a result and the default timeout returns the result (rc=$rc out=$out)"; fi
R wait --id 7 --timeout 0
if [ "$rc" = 2 ] && [ -n "$err" ] && ownerr; then pass "S33-AC-1 wait refuses an unknown id, exit 2"; else fail "S33-AC-1 wait refuses an unknown id, exit 2 (rc=$rc err=$err)"; fi

# --- ladder ---
fresh
cat >"$st/models.json" <<'JSON'
{"version": 2,
 "orchestrator": {"model": "opus", "effort": "high"},
 "tester": {"ladder": [{"tiers": [1, 2], "effort": "high"}, {"tiers": [3, 4], "effort": "high"}]},
 "implementer": {"ladder": [{"tiers": [1, 1], "effort": "low"}, {"tiers": [2, 3], "effort": "medium"}, {"tiers": [4, 4], "effort": "high"}]}}
JSON
R ladder --role implementer
if [ "$rc" = 0 ] && [ "$out" = 3 ]; then pass "S33-AC-1 ladder --role implementer prints 3"; else fail "S33-AC-1 ladder --role implementer prints 3 (rc=$rc out=$out err=$err)"; fi
R ladder --role tester
if [ "$rc" = 0 ] && [ "$out" = 2 ]; then pass "S33-AC-1 ladder --role tester prints 2"; else fail "S33-AC-1 ladder --role tester prints 2 (rc=$rc out=$out err=$err)"; fi
R ladder --role janitor
if [ "$rc" = 2 ] && [ -n "$err" ] && ownerr; then pass "S33-AC-1 ladder refuses an unknown role, exit 2"; else fail "S33-AC-1 ladder refuses an unknown role, exit 2 (rc=$rc err=$err)"; fi
fresh
R ladder --role tester
if [ "$rc" = 2 ] && [ -n "$err" ] && ownerr; then pass "S33-AC-1 ladder refuses a missing policy copy, exit 2"; else fail "S33-AC-1 ladder refuses a missing policy copy, exit 2 (rc=$rc err=$err)"; fi
printf 'not json\n' >"$st/models.json"
R ladder --role tester
if [ "$rc" = 2 ] && [ -n "$err" ] && ownerr; then pass "S33-AC-1 ladder refuses an unreadable policy copy, exit 2"; else fail "S33-AC-1 ladder refuses an unreadable policy copy, exit 2 (rc=$rc err=$err)"; fi

[ "$fails" = 0 ]
