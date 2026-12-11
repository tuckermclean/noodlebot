#!/bin/bash
# S33 role sessions (slice 4): the loop serves a node session's role request. Covers S33-AC-2 and the loop part of S33-AC-3
# (S33-AC-5 is the next slice's). Five real loops run side by side in step (the fake gh and the fake claude of
# testdata/lib/loop-s33.sh: a node call makes role requests with `$NOODLEBOT_ROLES start`, a role call stays alive until the test
# releases it and ends with a result event that holds a marker text):
#   rs  a version 2 policy (s32policy) and the catalog (two pools), SCHED_MAX=1 (the node A01 holds the one slot), the start queue on.
#       Node A01 asks for a tester at rung 1. S33-AC-2: the loop starts a role session on the router's pick within a few ticks, with
#       no start used (the unit's starts stay 1), no second 'started A01 ' line and no SCHED_MAX slot; its status line names the
#       unit, the request and the model's catalog name and pool, once. S33-AC-3: it runs in the node's worktree, argv with
#       --agent noodlebot-tester, the route's --model and --effort and the request's prompt, environment NOODLEBOT_ROLE=tester and none
#       of the forge variables, NOODLEBOT_ROLES, NOODLEBOT_MODELS and NOODLEBOT_MODEL_ROLE; roles/<n>/ holds route.json, profile and
#       the session's own files; its end writes roles/<n>/result.json and `roles.py wait` prints it (exit 0).
#       The node's own environment has NOODLEBOT_STATE (its unit folder) and NOODLEBOT_ROLES (the run's roles.py), and the forge
#       variables the role session lacks.
#   cp  the same, with the one pool of its profile at MAX_SESSIONS=1 that the node's session already fills: the role session starts.
#   cx  the tester's only model sits on a Codex pool (no role_sessions): the request waits: roles/<n>/status says `waiting: ` and
#       `no model can take it`, `roles.py wait` prints it and exits 3, the status log has one line for it, still one 3 ticks later.
#   vc  a version 1 policy, nf no policy file: the node's environment has neither NOODLEBOT_STATE nor NOODLEBOT_ROLES.
# The wording of the status lines is the loop's except what the brief fixes ('role session', 'role request', the unit, the id, the
# model's catalog name and pool, `no model can take it`). The folders are under $tmp/S33.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S33" && S23=$tmp/S33 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"

nlines() { [ "$(s23nlines "$1" "$2")" = "$3" ]; }
unit_starts() { [ "$(cat "$(s33unit "$1")/starts" 2>/dev/null || echo 0)" = "$2" ]; }
same_pwd() { [ -s "$S23/$1/rec/$2/pwd" ] && cmp -s "$S23/$1/rec/$2/pwd" "$S23/$1/rec/$3/pwd"; }
pwd_is_worktree() { local p; p=$(cat "$S23/$1/rec/$2/pwd" 2>/dev/null); [ -n "$p" ] && [ -d "$p" ] && [ "$p" != "$(s33unit "$1")" ] && case $p in */worktrees/*/A01) true ;; *) false ;; esac; }
node_env_is() { [ "$(s23env "$1" "$2" NOODLEBOT_STATE)" = "$(s33unit "$1")" ] && [ "$(s23env "$1" "$2" NOODLEBOT_ROLES)" = "$(s33roles "$1")" ]; }
node_env_none() { [ -s "$S23/$1/rec/$2/env" ] && ! s23set "$1" "$2" NOODLEBOT_STATE && ! s23set "$1" "$2" NOODLEBOT_ROLES; }
role_ids() { [ "$(cat "$S23/$1/rec/1/role.ids" 2>/dev/null)" = "$2" ]; }
status_is() { [ "$(cat "$(s33rdir "$1" "$2")/status" 2>/dev/null)" = "$3" ]; }
files_of_session() { local r; r=$(s33rdir "$1" "$2"); [ -s "$r/session.pid" ] && [ -s "$r/session.jsonl" ]; }
role_up() { s23called "$1" 2; }
role_live() { role_up "$1" && [ ! -e "$(s33rdir "$1" "$2")/result.json" ]; }
role_up_starts() { role_up "$1" && unit_starts "$1" "$2"; }
role_up_started_once() { role_up "$1" && nlines "$1" "started A01 " 1; }
role_ended_starts() { has_result "$1" 1 && unit_starts "$1" "$2"; }
role_ended_once() { has_result "$1" 1 && nlines "$1" "started A01 " 1; }
waiting_up() { [ -s "$(s33rdir "$1" "$2")/status" ] && s23ncalls "$1" 1; }
has_result() { [ -s "$(s33rdir "$1" "$2")/result.json" ]; }
wait_result_ok() {   # roles.py wait, run as the node session runs it (its state folder), prints the result and exits 0
	local out rc=0
	out=$(env NOODLEBOT_STATE="$(s33unit "$1")" NOODLEBOT_ROLES_POLL=0.1 python3 -I "$S23/$1/nb/scheduler/roles.py" wait --id "$2" --timeout 5 2>/dev/null) || rc=$?
	[ "$rc" = 0 ] && s23has "$out" '"ended"' && s23has "$out" "$3"
}
wait_waiting() {   # roles.py wait --timeout 0 prints the waiting line and exits 3
	local out rc=0
	out=$(env NOODLEBOT_STATE="$(s33unit "$1")" python3 -I "$S23/$1/nb/scheduler/roles.py" wait --id "$2" --timeout 0 2>/dev/null) || rc=$?
	[ "$rc" = 3 ] && case $out in 'waiting: '*) s23has "$out" 'no model can take it' ;; *) false ;; esac
}
wait_line_ok() {   # exactly one status-log line says 'role request'; it holds the unit's request id and the wait's words
	local l
	[ "$(s23nlines "$1" 'role request')" = 1 ] || return 1
	l=$(grep -F 'role request' "$(s23log "$1")" | sed -n 1p); l=${l#* }
	s23has "$l" 'no model can take it' && printf '%s\n' "$l" | grep -qE "(^|[^0-9A-Za-z])$2([^0-9A-Za-z]|\$)"
}

echo "== setup: five loops side by side"
for t in rs cp cx vc nf; do s23new "$t"; done
for t in rs cp vc; do s32pools "$t"; s32catalog "$t"; done
s32policy rs
s32policy cp
s23profile cp poolalpha AUTH=oauth MAX_SESSIONS=1
s23policy vc "$mfx/valid.json"
s23profile cx poolalpha AUTH=oauth
s23profile cx poolcodex AUTH=oauth HARNESS=codex
s33catalog_cx cx
s33policy_cx cx
s33todo rs "tester 1 noodlebot-tester"
s33todo cp "tester 1 noodlebot-tester"
s33todo cx "tester 1 noodlebot-tester"
s23loop rs SCHED_PROFILES=poolalpha,poolbeta SCHED_MAX=1 SCHED_RAMP=1 GH_TOKEN=marker-gh-token GITHUB_TOKEN=marker-github-token
lrs=$s23pid
s23loop cp SCHED_PROFILES=poolalpha
lcp=$s23pid
s23loop cx SCHED_PROFILES=poolalpha,poolcodex
lcx=$s23pid
s23loop vc
lvc=$s23pid
s23loop nf
lnf=$s23pid
s23ok rs "setup: the version 2 policy and the catalog are valid together" \
	env HOME="$S23/rs/home" python3 -I "$src/models.py" check "$S23/rs/home/.config/noodlebot/models.json" --catalog "$S23/rs/home/.config/noodlebot/catalog.json"
s23ok cx "setup: the Codex run's policy and catalog are valid together" \
	env HOME="$S23/cx/home" python3 -I "$src/models.py" check "$S23/cx/home/.config/noodlebot/models.json" --catalog "$S23/cx/home/.config/noodlebot/catalog.json"

echo "== S33-AC-2: the node's environment holds the state folder and the roles command only under a version 2 policy"
s23okw rs "S33-AC-2: node A01 starts (the fake claude is called)" 20 s23called rs 1
s23ok rs "S33-AC-2: v2: the node's environment has NOODLEBOT_STATE (its unit's folder) and NOODLEBOT_ROLES (python3 -I the run's roles.py)" node_env_is rs 1
s23ok rs "S33-AC-3: v2: the node's environment has the forge variables the role session lacks (NOODLEBOT_FORGE, NOODLEBOT_FORGE_REPO)" \
	sh -c '[ -n "$1" ] && [ -n "$2" ]' sh "$(s23env rs 1 NOODLEBOT_FORGE)" "$(s23env rs 1 NOODLEBOT_FORGE_REPO)"
s23okw vc "S33-AC-2: version 1: node A01 starts" 20 s23called vc 1
s23ok vc "S33-AC-2: version 1: the node's environment has no NOODLEBOT_STATE and no NOODLEBOT_ROLES" node_env_none vc 1
s23okw nf "S33-AC-2: with no policy file node A01 starts" 20 s23called nf 1
s23ok nf "S33-AC-2: no policy file: the node's environment has no NOODLEBOT_STATE and no NOODLEBOT_ROLES" node_env_none nf 1

echo "== S33-AC-2: the node's request is started on the router's pick, with no start, queue turn or SCHED_MAX slot"
s23okw rs "S33-AC-2: the node's call made a request (roles.py start printed its id: 1)" 10 role_ids rs 1
s23okw rs "S33-AC-2: the loop starts a role session for it (a second call of the fake claude, with SCHED_MAX=1)" 20 s23called rs 2
s23ok rs "S33-AC-3: the role session's argv has --agent noodlebot-tester" s23flag_is rs 2 --agent noodlebot-tester
s23ok rs "S33-AC-3: ... and --model once, a catalog id, and --effort high once (the route's)" \
	sh -c 'case $1 in fake-id-alpha | fake-id-beta) [ "$2" = high ] ;; *) exit 1 ;; esac' sh "$(s23flagval rs 2 --model)" "$(s23flagval rs 2 --effort)"
s23ok rs "S33-AC-3: ... the request's prompt text is in the argv" s33hasarg rs 2 "$S33_PROMPT tester 1"
s23ok rs "S33-AC-3: the role session runs in the node's worktree (the node session's folder, the unit's own worktree)" same_pwd rs 1 2
s23ok rs "S33-AC-3: ... that folder is the unit's worktree" pwd_is_worktree rs 2
s23ok rs "S33-AC-3: its environment has NOODLEBOT_ROLE=tester" test "$(s23env rs 2 NOODLEBOT_ROLE)" = tester
s23ok rs "S33-AC-3: ... and none of NOODLEBOT_FORGE, _FORGE_REPO, _FORGE_TOKEN_SCRIPT, GH_TOKEN, GITHUB_TOKEN, NOODLEBOT_ROLES, NOODLEBOT_MODELS, NOODLEBOT_MODEL_ROLE" \
	s33gone rs 2 $S33_NOFORGE
s23ok rs "S33-AC-3: roles/1/ holds route.json (the pick of the model its argv names) and profile (its pool)" s33route_ok rs 2 1
s23ok rs "S33-AC-3: roles/1/ is the role session's state folder (session.pid and session.jsonl, besides request.json and prompt.md)" files_of_session rs 1
s23ok rs "S33-AC-2: roles/1/status says running" status_is rs 1 running
np=$(s32of "$(s23flagval rs 2 --model)")
s23okw rs "S33-AC-2: the status log has a line 'role session' that names the unit, the request id, the model's catalog name and pool" 10 s33started_line rs 1 "${np% *}" "${np#* }"
s23ok rs "S33-AC-2: it takes no start: the unit's starts stay 1" role_up_starts rs 1
s23ok rs "S33-AC-2: ... and no second started line for A01 (one 'started A01 ' line)" role_up_started_once rs
s23ok rs "S33-AC-2: the node's call is the only one that was a start: two calls, the second a role session (no third call)" sh -c "[ \"\$1\" = 2 ]" sh "$(s23calls rs)"

echo "== S33-AC-2: the same pool under MAX_SESSIONS=1 (the node's session fills it) still takes the role session"
s23okw cp "S33-AC-2: the node starts and its request is started as a role session (a second call) on a pool the node fills" 25 s23called cp 2
s23ok cp "S33-AC-2: ... as the named agent with NOODLEBOT_ROLE=tester" sh -c '[ "$1" = noodlebot-tester ] && [ "$2" = tester ]' sh "$(s23flagval cp 2 --agent)" "$(s23env cp 2 NOODLEBOT_ROLE)"
s23ok cp "S33-AC-2: ... on the pool the node's session runs on (route.json and profile say poolalpha)" s33route_ok cp 2 1
s23ok cp "S33-AC-2: ... with no start used (starts 1)" role_up_starts cp 1

echo "== S33-AC-2: with nothing eligible the request waits, its reason in roles.py wait and one status-log line"
s23okw cx "S33-AC-2: node A01 starts and makes its request" 20 role_ids cx 1
s23okw cx "S33-AC-2: roles/1/status holds 'waiting: ' and 'no model can take it'" 20 wait_waiting cx 1
s23ok cx "S33-AC-2: the status file says it in one line starting with 'waiting: '" sh -c 'grep -q "^waiting: .*no model can take it" "$1" && [ "$(wc -l <"$1")" = 1 ]' sh "$(s33rdir cx 1)/status"
s23ok cx "S33-AC-2: roles.py wait --timeout 0 prints that line and exits 3" wait_waiting cx 1
s23okw cx "S33-AC-2: the status log has one line for the wait (role request, the id, no model can take it)" 10 wait_line_ok cx 1
s23ok cx "S33-AC-2: the request is not started (the node's call is the only one)" waiting_up cx 1
s23ok cx "S33-AC-2: and holds no route (no route.json)" sh -c '[ -s "$1/status" ] && [ ! -e "$1/route.json" ]' sh "$(s33rdir cx 1)"

echo "== S33-AC-3: the role session ends and its result reaches wait"
s23ticks 3 rs cp cx || fail "S33-AC-2: setup: the loops went through three more ticks"
s23ok cx "S33-AC-2: the wait line is said once over three more ticks, still waiting" wait_line_ok cx 1
s23ok cx "S33-AC-2: ... and no call was made for it" waiting_up cx 1
s23ok rs "S33-AC-2: the role session's line is said once (one 'role session' line after three more ticks)" nlines rs 'role session' 1
s23ok rs "S33-AC-2: the role session is still the one start: starts 1, one started A01 line, two calls" sh -c '[ "$1" = 1 ] && [ "$2" = 1 ] && [ "$3" = 2 ]' sh \
	"$(cat "$(s33unit rs)/starts" 2>/dev/null)" "$(s23nlines rs 'started A01 ')" "$(s23calls rs)"
s23ok rs "S33-AC-3: no result while the role session lives" role_live rs 1
s33release rs
s23okw rs "S33-AC-3: when the role session ends the loop writes roles/1/result.json" 20 has_result rs 1
s23ok rs "S33-AC-3: ... outcome ended, the report is a file holding the session's final text, one route (name, pool, model, effort, outcome)" s33result_ok rs 1 2
s23ok rs "S33-AC-3: roles.py wait --id 1 prints the result (ended) and exits 0" wait_result_ok rs 1 \"report\"
s23ok rs "S33-AC-3: the node's session goes on (its own start is not touched by the role's end): starts 1" role_ended_starts rs 1 1
s23ok rs "S33-AC-3: ... and the role session's end is no start of A01 (one started A01 line)" role_ended_once rs

for t in rs cp cx vc nf; do s23release "$t"; done
s23stop "$lrs"
s23stop "$lcp"
s23stop "$lcx"
s23stop "$lvc"
s23stop "$lnf"
loop_end
