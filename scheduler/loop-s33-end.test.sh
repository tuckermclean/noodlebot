#!/bin/bash
# S33 role sessions (slice 5): sideways and the end. Covers S33-AC-5 (the loop part of AC-2 and AC-3 is loop-s33.test.sh's).
# One real loop (the fake gh and the fake claude of testdata/lib/loop-s33-end.sh: a node call makes role requests with
# `$NOODLEBOT_ROLES start`, a role call stays alive until the test releases it, ends by the provider's refusal of its model when the test
# refuses that model, and the node call ends by a question when the test says so): version 2 policy (s32policy) and the catalog with two
# tier 4 models, cat-alpha on poolalpha and cat-beta on poolbeta, SCHED_MAX=1. Node A01 asks for a tester at rung 1.
#   sideways  the router's pick (one of the two) is refused by the fake while its role call lives (s32refuse). At a following tick the loop
#             restarts the request fresh on the other model: a second role call (--model the other id, the same --effort, --agent and
#             prompt, in the unit's worktree again), roles/1/route.json and `profile` for the new route, one `role session` status line per
#             start naming the model's catalog name, the refused model held, no start used (starts 1). When that call ends well,
#             roles/1/result.json is ended with its report and two routes in order (the refused one: outcome refused; the other: ended), and
#             `roles.py wait` prints it (exit 0).
#   the end   two more requests: an implementer (running on the model that is not held) and a final reviewer whose one model is on a pool
#             this loop is not given (no pool can take it: it waits, never started). The capacity ledger holds the running request's claim. The node's call ends (its question). The
#             loop stops the running role session (its process is gone), roles/2/result.json says stopped with the one route it ran on, the
#             waiting request 3 is stopped too with no route, `roles.py wait` prints each (exit 0), the first request's result stands, and
#             the ledger holds no claim of request 2 any more.
# The wording of the status lines is the loop's except what the brief fixes ('role session', the unit, the id, the model's catalog name
# and pool). The folders are under $tmp/S33.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s33-end.sh"

nlines() { [ "$(s23nlines "$1" "$2")" = "$3" ]; }
unit_starts() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null || echo 0)" = "$2" ]; }
same_pwd() { [ -s "$S23/$1/rec/$2/pwd" ] && cmp -s "$S23/$1/rec/$2/pwd" "$S23/$1/rec/$3/pwd"; }
pwd_is_worktree() { local p; p=$(cat "$S23/$1/rec/$2/pwd" 2>/dev/null); [ -n "$p" ] && [ -d "$p" ] && [ "$p" != "$(s33unit "$1")" ] && case $p in */worktrees/*/A01) true ;; *) false ;; esac; }
other_model() {   # call <n> asks for the model the call <m> did not
	local a b
	a=$(s23flagval "$1" "$2" --model) && b=$(s23flagval "$1" "$3" --model) && s32of "$a" >/dev/null && s32of "$b" >/dev/null && [ "$a" != "$b" ]
}
same_flag() { local a b; a=$(s23flagval "$1" "$2" "$4") && b=$(s23flagval "$1" "$3" "$4") && [ -n "$a" ] && [ "$a" = "$b" ]; }
has_result() { [ -s "$(s33rdir "$1" "$2")/result.json" ]; }
no_result() { [ -s "$(s33rdir "$1" "$2")/request.json" ] && [ ! -e "$(s33rdir "$1" "$2")/result.json" ]; }
status_is() { [ "$(cat "$(s33rdir "$1" "$2")/status" 2>/dev/null)" = "$3" ]; }
status_waits() { case $(cat "$(s33rdir "$1" "$2")/status" 2>/dev/null) in 'waiting: '?*) true ;; *) false ;; esac; }
sline_count() {   # <tag> <id> <name> <pool>: the status lines of a role session that name the unit, the request id, the model's name and the pool
	local n
	n=$(grep -F 'role session' "$(s23log "$1")" 2>/dev/null | sed 's/^[^ ]* //' | grep -F A01 | grep -F -- "$3" | grep -F -- "$4" |
		grep -cE "(^|[^0-9A-Za-z])$2([^0-9A-Za-z]|\$)")
	echo "${n:-0}"
}
sline_once() { [ "$(sline_count "$@")" = 1 ]; }
sline_some() { [ "$(sline_count "$@")" -ge 1 ]; }
wait_prints() {   # roles.py wait, run as the node session runs it, exits 0 and prints the result, which holds the outcome word (and each other text)
	local t=$1 id=$2 out rc=0
	shift 2
	out=$(env NOODLEBOT_STATE="$(s33unit "$t")" NOODLEBOT_ROLES_POLL=0.1 python3 -I "$S23/$t/nb/scheduler/roles.py" wait --id "$id" --timeout 0 2>/dev/null) || rc=$?
	[ "$rc" = 0 ] || return 1
	for w in "$@"; do s23has "$out" "$w" || return 1; done
}
pid_gone() {   # the fake claude of call <n> is no process (a zombie is none either)
	local p s
	p=$(cat "$S23/$1/rec/$2/pid" 2>/dev/null) && [[ $p =~ ^[0-9]+$ ]] || return 1
	s=$(sed 's/^.*) //' "/proc/$p/stat" 2>/dev/null)
	[ -z "$s" ] || [ "${s%% *}" = Z ]
}
same_wt() { same_pwd "$1" "$2" "$3" && pwd_is_worktree "$1" "$3"; }
live_nores() { pid_alive "$1" "$2" && no_result "$1" "$3"; }
pid_alive() { ! pid_gone "$1" "$2" && [ -s "$S23/$1/rec/$2/pid" ]; }
call_found() { [ -n "$(s33end_calls_with "$1" "$2")" ]; }
no_resume() { [ "$(s23nflag "$1" "$2" --resume)" = 0 ]; }
restarted() { s23called se 3 && "$@"; }   # a check that is only about a restart: no pass before the loop has restarted the request
stopped_gate() { has_result se 2 && "$@"; }   # a check that is only about the end: no pass before the request has its result
no_start_used() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null)" = 1 ] && [ "$(s23nlines "$1" 'started A01 ')" = 1 ] && [ ! -e "$(s33unit "$1")/FAILED" ]; }
claims_is() { [ "$(s33end_claims "$1" "$2")" = "$3" ]; }
claims_some() { local n; n=$(s33end_claims "$1" "$2") && [ "${n:-0}" -ge 1 ]; }

echo "== setup: one loop, a version 2 policy and the catalog (two pools)"
s23new se
s32pools se
s32catalog se
s32policy se
# final_reviewer: one rung of tier 2, whose one model sits on a pool this loop is not given: its request is valid and waits
s23profile se poolgamma AUTH=oauth
python3 -I -c 'import json, sys
p, c = (json.load(open(f)) for f in sys.argv[1:])
p["final_reviewer"] = {"ladder": [{"tiers": [2, 2], "effort": "high"}]}
c["models"].append({"name": "cat-gamma", "pool": "poolgamma", "model": "fake-id-gamma", "efforts": ["high"], "tier": 2, "cost": "subscription"})
for f, v in zip(sys.argv[1:], (p, c)):
    json.dump(v, open(f, "w"))' "$S23/se/home/.config/noodlebot/models.json" "$S23/se/home/.config/noodlebot/catalog.json"
s33todo se "tester 1 noodlebot-tester"
s23loop se SCHED_PROFILES=poolalpha,poolbeta SCHED_MAX=1
lse=$s23pid
s23ok se "setup: the version 2 policy and the catalog are valid together" \
	env HOME="$S23/se/home" python3 -I "$src/models.py" check "$S23/se/home/.config/noodlebot/models.json" --catalog "$S23/se/home/.config/noodlebot/catalog.json"

echo "== S33-AC-5: a role session whose model is refused is restarted on the other model of the rung"
s23okw se "S33-AC-5: node A01 starts and its request is started as a role session (a second call of the fake claude)" 30 s23called se 2
s23ok se "S33-AC-5: the role session runs on a catalog model (its --model is cat-alpha's or cat-beta's id)" sh -c '[ -n "$1" ]' sh "$(s32of "$(s23flagval se 2 --model)")"
id1=$(s23flagval se 2 --model)
np1=$(s32of "$id1")
s23okw se "S33-AC-5: roles/1/ is running (status running, no result) before the refusal" 10 status_is se 1 running
s32refuse se "$id1"
s23okw se "S33-AC-5: the refusal gives the request a second role call (the loop restarts it)" 25 s23called se 3
s23ok se "S33-AC-5: the restart asks for the other model of the rung (the other catalog id)" other_model se 2 3
s23ok se "S33-AC-5: ... with the same --effort" same_flag se 2 3 --effort
s23ok se "S33-AC-5: ... the same --agent noodlebot-tester" s23flag_is se 3 --agent noodlebot-tester
s23ok se "S33-AC-5: ... the same prompt (the request's text)" s33hasarg se 3 "$S33_PROMPT tester 1"
s23ok se "S33-AC-5: ... in the unit's worktree again" same_wt se 2 3
s23ok se "S33-AC-5: the restart is fresh: no --resume in its argv" restarted no_resume se 3
s23ok se "S33-AC-5: roles/1/route.json and profile are the new route's (the model the restart's argv names)" s33end_route se 1 3
s23ok se "S33-AC-5: the refused model is held (model-holds.json holds ${np1% *})" s32held se "${np1% *}"
s23ok se "S33-AC-5: the request has no result while its second role session runs" no_result se 1
s23ok se "S33-AC-5: roles/1/status says running (with the restart called)" restarted status_is se 1 running
s23okw se "S33-AC-5: the status log has a 'role session' line for the first start (the unit, the request id, ${np1% *} and ${np1#* })" 10 sline_some se 1 "${np1% *}" "${np1#* }"
np2=$(s32of "$(s23flagval se 3 --model)")
s23okw se "S33-AC-5: ... and one for the restart (the unit, the request id, ${np2% *} and ${np2#* }), said once" 10 sline_once se 1 "${np2% *}" "${np2#* }"
s23ok se "S33-AC-5: the restart used no start of the node: its starts stay 1, one 'started A01 ' line, no FAILED" restarted no_start_used se
s33end_release se 3
s23okw se "S33-AC-5: when the second role session ends well the loop writes roles/1/result.json" 20 restarted has_result se 1
s23ok se "S33-AC-5: ... outcome ended, its report, and two routes in order: the refused one (outcome refused) then the one that ended" s33end_sideways_ok se 1 2 3
s23ok se "S33-AC-5: roles.py wait --id 1 prints it (refused and ended in it) and exits 0" wait_prints se 1 '"refused"' '"ended"' '"routes"'

echo "== S33-AC-5: a unit's session that ends stops its running role sessions and marks their requests stopped"
s33todo se "implementer 1 noodlebot-implementer" "final_reviewer 1 noodlebot-reviewer"
s23okw se "S33-AC-5: the second request (an implementer) is started as a role session" 25 call_found se "$S33_PROMPT implementer 1"
c4=$(s33end_calls_with se "$S33_PROMPT implementer 1" | cut -d' ' -f1)
s23okw se "S33-AC-5: the third request (a final reviewer no pool can take) waits: status says 'waiting: ...'" 10 status_waits se 3
s23ok se "S33-AC-5: ... and holds no route" sh -c '[ -s "$1/status" ] && [ ! -e "$1/route.json" ]' sh "$(s33rdir se 3)"
s23okw se "S33-AC-5: the running request 2 is running (status running, no result, a live process)" 10 status_is se 2 running
s23ok se "S33-AC-5: ... its role call is a live process and has no result yet" live_nores se "$c4" 2
s23ok se "S33-AC-5: ... and the capacity ledger holds its claim (before the end)" claims_some se 2
s33end_node se
s23okw se "S33-AC-5: the node's call ends (the fake took the end: its question is the session's end)" 10 sh -c '[ -e "$1/rec/1/end.node" ] && [ -s "$2/QUESTION.md" ]' sh "$S23/se" "$(s33unit se)"
s23okw se "S33-AC-5: the loop writes roles/2/result.json for the running request" 30 has_result se 2
s23ok se "S33-AC-5: ... outcome stopped, one route (the model it ran on) with outcome stopped" s33end_stopped_ok se 2 "$c4"
s23ok se "S33-AC-5: ... its role session's process is gone" pid_gone se "$c4"
s23ok se "S33-AC-5: roles.py wait --id 2 prints it (stopped) and exits 0" wait_prints se 2 '"stopped"'
s23okw se "S33-AC-5: the waiting request 3 gets a result too" 10 has_result se 3
s23ok se "S33-AC-5: ... outcome stopped and no route (it never ran)" s33end_stopped_ok se 3 none
s23ok se "S33-AC-5: roles.py wait --id 3 prints it (stopped) and exits 0" wait_prints se 3 '"stopped"'
s23ok se "S33-AC-5: the first request's result stands (ended, its two routes)" s33end_sideways_ok se 1 2 3
s23okw se "S33-AC-5: the capacity ledger holds no claim of the stopped request 2 (its claim is settled)" 10 stopped_gate claims_is se 2 0
s23ok se "S33-AC-5: ... the unit's starts are still 1 (the stop is no start)" stopped_gate unit_starts se 1

s23release se
s23stop "$lse"
loop_end
