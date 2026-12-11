#!/bin/bash
# S32 routed sessions (slice 3): the loop under a version 2 policy. Covers S32-AC-1, the loop part of S32-AC-3 and S32-AC-4.
# Three real loops run side by side in step (the fake gh and the refusing fake claude of testdata/lib/loop-s32.sh), each with
# node A01 waiting; the catalog has two subscription models of tier 4 (cat-alpha on pool poolalpha, cat-beta on poolbeta):
#   va     a version 2 policy (s32policy: every role has one rung of tier 4, effort high) and the catalog, SCHED_PROFILES=poolalpha,poolbeta.
#          S32-AC-1: the loop passes the catalog to the policy check, so the file is valid and A01 starts (no invalid-policy line).
#          S32-AC-4: while the first call lives, its argv has --model <the pick's id> --effort <the rung's effort> (high), the
#          unit's folder has route.json (the pick) and `profile` (its pool), the start's status line names the model's catalog
#          name and the pool, and the call's environment has no NOODLEBOT_MODELS and no NOODLEBOT_MODEL_ROLE.
#          S32-AC-3: the fake refuses that model (the provider's stream of loop-s23-refuse.test.sh): the start is given back
#          (the unit's starts stay at 1 while the next call lives, no FAILED), model-holds.json holds the model, and the next
#          call's argv names the other model with the same effort; then the fake refuses that one too: both are held, no third
#          call, and exactly one status-log line says why, naming the role, the rung and each candidate's reason, still one
#          after three more ticks (counted by the loop's heartbeat: no wall-clock wait).
#   nocat  the same policy and no catalog: S23's line (version 2 needs the catalog) once, no start; the catalog then appears
#          (renamed into place) and the very node starts (S32-AC-1).
#   vc     a version 1 policy (testdata/models/valid.json) with the catalog: the call's environment has S23's NOODLEBOT_MODELS and
#          NOODLEBOT_MODEL_ROLE, its argv S23's pair (--model opus --effort high) and the unit has no route.json (S32-AC-4).
# The wording of the lines is the loop's except what the brief fixes: the started line holds the model's catalog name and the
# pool, the wait line holds `no model can take it`, the role, `rung 1`, each candidate's name and `held`. The folders are under
# $tmp/S32.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S32" && S23=$tmp/S32 || exit 1
. "$src/testdata/lib/loop-s32.sh"

s32both() { s32once "$1" "$2" --model && s32once "$1" "$2" --effort; }
nolines() { [ "$(s23nlines "$1" "$2")" = 0 ]; }
nlines() { [ "$(s23nlines "$1" "$2")" = "$3" ]; }
unit_absent() { [ ! -e "$(s32unit "$1")/$2" ]; }
call_unit_absent() { [ -s "$S23/$1/rec/$2/env" ] && [ ! -e "$(s32unit "$1")/$3" ]; }   # call n happened and the unit folder has no such file
unit_starts() { [ "$(cat "$(s32unit "$1")/starts" 2>/dev/null || echo 0)" = "$2" ]; }
other_model() {   # call <n> asks for the model the call <m> did not
	local a b
	a=$(s23flagval "$1" "$2" --model) && b=$(s23flagval "$1" "$3" --model) && s32of "$a" >/dev/null && s32of "$b" >/dev/null && [ "$a" != "$b" ]
}
refusal_line() {   # a status line (not a started or wait line) names the refused model and its pool
	[ -n "$2" ] && [ -n "$3" ] || return 1
	grep -F -- "$2" "$(s23log "$1")" | grep -F -- "$3" | grep -vF -e 'started A01 ' -e 'no model can take it' | grep -q .
}
waiting_state() { s23ncalls "$1" 2 && unit_starts "$1" 0 && unit_absent "$1" FAILED && unit_absent "$1" session.pid; }
wait_line() { grep -F 'no model can take it' "$(s23log "$1")" | sed -n 1p; }
wait_names() {
	local l; l=$(wait_line "$1")
	s23has "$l" orchestrator && s23has "$l" 'rung 1' && s23has "$l" cat-alpha && s23has "$l" cat-beta
}
wait_reasons() {
	local l; l=$(wait_line "$1")
	printf '%s\n' "$l" | grep -qE 'cat-alpha[^;]*held' && printf '%s\n' "$l" | grep -qE 'cat-beta[^;]*held'
}
no_hold() { ! s32held "$1" cat-alpha && ! s32held "$1" cat-beta && ! grep -qs 'cat-' "$S23/$1/data/state/model-holds.json"; }
no_secret() {   # there is a started line and it holds no token and no file text
	s23hasline "$1" 'started A01 ' &&
		! grep -F 'started A01 ' "$(s23log "$1")" | grep -qE "$S23_OAUTH|fake-token-S23|key-pool|models\.json|route\.json"
}

echo "== setup: three loops side by side"
for t in va nocat vc; do s23new "$t"; s32pools "$t"; done
s32catalog va
s32catalog vc
s32policy va
s32policy nocat
s23policy vc "$mfx/valid.json"
s23loop va SCHED_PROFILES=poolalpha,poolbeta
lva=$s23pid
s23loop nocat SCHED_PROFILES=poolalpha,poolbeta
lnocat=$s23pid
s23loop vc
lvc=$s23pid
# np: a version 2 policy and the catalog with NO SCHED_PROFILES (the plain v2 case), its first call ends on a provider error (S32-AC-2)
s23new np; s32pools np; s32catalog np; s32policy np
s32end np 1 perr
s23loop np
lnp=$s23pid
s23ok va "setup: the version 2 policy and the catalog are valid together (models.py check --catalog)" \
	env HOME="$S23/va/home" python3 -I "$src/models.py" check "$S23/va/home/.config/noodlebot/models.json" --catalog "$S23/va/home/.config/noodlebot/catalog.json"

echo "== S32-AC-1: a version 2 policy with no catalog holds starts with S23's line"
s23okw nocat "S32-AC-1: with no catalog the status log says the policy is invalid: version 2 needs the catalog (S23's line)" 20 \
	s23hasline nocat 'model policy .*models\.json is invalid: .*version 2 needs the catalog.*; no new session starts until it is fixed'

echo "== S32-AC-1, S32-AC-4: with the catalog a valid version 2 file starts the waiting node on the router's pick"
s23okw va "S32-AC-1: with the catalog the loop starts node A01 (the fake claude is called)" 20 s23called va 1
s23ok va "S32-AC-1: the status log has no invalid-policy line and no catalog line" nolines va 'model policy .* is invalid|catalog .* is invalid'
id1=$(s23flagval va 1 --model)
s23ok va "S32-AC-4: the first call has --model once and --effort once" s32both va 1
s23ok va "S32-AC-4: the model id is a catalog id (fake-id-alpha or fake-id-beta) and the effort high" \
	sh -c 'case $1 in fake-id-alpha | fake-id-beta) [ "$2" = high ] ;; *) exit 1 ;; esac' sh "$id1" "$(s23flagval va 1 --effort)"
s23ok va "S32-AC-4: the unit's folder has route.json (name, pool, model, effort of the pick) and profile = the pick's pool" s32route_ok va 1
np1=$(s32of "$id1")
s23okw va "S32-AC-4: the start's status line names the model's catalog name and the pool" 10 s32started va 1 "${np1% *}" "${np1#* }"
s23ok va "S32-AC-4: that line holds no token and no file text" no_secret va
s23ok va "S32-AC-4: the call's environment has no NOODLEBOT_MODELS and no NOODLEBOT_MODEL_ROLE" s32nomodelvars va 1
s23ok va "S32-AC-4: the start is counted once (starts 1)" unit_starts va 1

echo "== S32-AC-2: under version 2 with no profile list a provider error gives the start back"
wait_until 25 s23called np 2
s23ok np "S32-AC-2: the first call ended on a provider error and the unit starts again (a second call)" s23called np 2
s23ok np "S32-AC-2: the second call's unit folder holds route.json (a routed start)" s32route_ok np 2
s23ok np "S32-AC-2: the provider error is no failed start: the unit's starts are 1 with the second call alive" unit_starts np 1
s23ok np "S32-AC-2: ... and wrote no FAILED" call_unit_absent np 2 FAILED
s23ok np "S32-AC-2: the status log says the provider error, the start not counted" s23hasline np 'ended \(rc 1\) with a provider error \(server\), start not counted'
s23ok np "S32-AC-2: the provider error is no refusal (the status log has no refusal line)" sh -c '! grep -qF " refused: " "$1"' sh "$(s23log np)"
s23ok np "S32-AC-2: the first call's pool is held like any provider error's: the second call names the other model" other_model np 1 2
s32end np 2 question   # the second call ends rc 0 with QUESTION.md; the checks of that end follow the refusal sections below (more ticks go by)

echo "== S32-AC-3: a refused model is held and the next start runs the other model of the rung, no start used"
s32refuse va "$id1"
s23okw va "S32-AC-3: the refusal gives the unit a second call" 25 s23called va 2
s23ok va "S32-AC-3: the second call names the other model" other_model va 1 2
s23ok va "S32-AC-3: the second call has the same effort (high)" test "$(s23flagval va 2 --effort)" = high
s23ok va "S32-AC-3: model-holds.json holds the refused model (${np1% *})" s32held va "${np1% *}"
s23ok va "S32-AC-3: the refusal is no failed start: the unit's starts are 1 with the second call alive (the first was given back)" unit_starts va 1
s23ok va "S32-AC-3: the refusal wrote no FAILED (the second call is alive)" call_unit_absent va 2 FAILED
s23ok va "S32-AC-3: the status log says the refusal, naming the model and its pool" refusal_line va "${np1% *}" "${np1#* }"
s23ok va "S32-AC-4: the second call's unit folder holds route.json and profile of the other model" s32route_ok va 2
id2=$(s23flagval va 2 --model)
np2=$(s32of "$id2")
s23okw va "S32-AC-4: the second start's status line names its model and pool" 10 s32started va 2 "${np2% *}" "${np2#* }"
s23ok va "S32-AC-4: the second call's environment has no NOODLEBOT_MODELS and no NOODLEBOT_MODEL_ROLE" s32nomodelvars va 2

echo "== S32-AC-3: with both models held the node waits, one status-log line, no start"
s32refuse va "$id2"
s23okw va "S32-AC-3: both held: the status log gets a line saying no model can take the unit" 25 s23hasline va 'no model can take it'
s23ticks 3 va nocat vc || fail "S32-AC-3: setup: the loops went through three more ticks"
s23ok nocat "S32-AC-1: no session starts without the catalog (no call of the fake claude for the same three ticks)" s23ncalls nocat 0
s23ok nocat "S32-AC-1: the line is said once over those ticks" nlines nocat 'model policy .* is invalid' 1
s23ok va "S32-AC-3: no third call (two calls)" s23ncalls va 2
s23ok va "S32-AC-3: exactly one such line after three more ticks" nlines va 'no model can take it' 1
s23ok va "S32-AC-3: the line names the role (orchestrator), the rung (rung 1) and both candidates" wait_names va
s23ok va "S32-AC-3: the line gives each candidate's reason (held)" wait_reasons va
s23ok va "S32-AC-3: ... the first model" s32held va "${np1% *}"
s23ok va "S32-AC-3: ... the second model" s32held va "${np2% *}"
s23ok va "S32-AC-3: no start was used by either refusal (starts 0), no FAILED, no session running, after two calls" waiting_state va

echo "== S32-AC-3: a refusal is the session's result: a stream that only mentions the phrase is no refusal"
wait_until 20 s23hasline np 'ended \(rc 0\) with QUESTION.md'   # a plain wait: a failure here must not shorten the waits of the checks that follow
s23ok np "S32-AC-3: the session that ended rc 0 with QUESTION.md is said to end with QUESTION.md (a normal end)" s23hasline np 'ended \(rc 0\) with QUESTION.md'
s23ok np "S32-AC-3: the phrase in a tool_result holds no model (model-holds.json holds neither catalog model)" no_hold np
s23ok np "S32-AC-3: ... and the status log says no refusal" nolines np ' refused: '
s23ok np "S32-AC-3: ... the question's start stays counted (starts 1: no start given back)" unit_starts np 1
s23ok np "S32-AC-3: ... and no other model is asked for (two calls)" s23ncalls np 2

echo "== S32-AC-1: the catalog appears and the waiting node starts"
s32catalog nocat
s23okw nocat "S32-AC-1: with the catalog in place the loop starts node A01" 25 s23called nocat 1
s23ok nocat "S32-AC-1: the status log says A01 started" s23hasline nocat 'started A01 '
s23ok nocat "S32-AC-1: the invalid-policy line was said once only (no second line)" nlines nocat 'model policy .* is invalid' 1
s23ok nocat "S32-AC-1: the node started after the catalog appeared has route.json, profile and the argv of its pick" s32route_ok nocat 1

echo "== S32-AC-4: under version 1 the session has S23's"
s23okw vc "S32-AC-4: with a version 1 policy (and a catalog) the loop starts node A01" 20 s23called vc 1
s23ok vc "S32-AC-4: v1: the call's environment has NOODLEBOT_MODELS (S23's)" s23set vc 1 NOODLEBOT_MODELS
s23ok vc "S32-AC-4: v1: the call's environment has NOODLEBOT_MODEL_ROLE=orchestrator" test "$(s23env vc 1 NOODLEBOT_MODEL_ROLE)" = orchestrator
s23ok vc "S32-AC-4: v1: --model opus once" s23flag_is vc 1 --model opus
s23ok vc "S32-AC-4: v1: --effort high once" s23flag_is vc 1 --effort high
s23ok vc "S32-AC-4: v1: the unit's folder has no route.json" call_unit_absent vc 1 route.json
s23ok vc "S32-AC-4: v1: the status log has no model-and-pool wording of a route (no cat-alpha, no cat-beta)" sh -c '[ "$1" = 0 ] && [ "$2" -ge 1 ]' sh "$(s23nlines vc 'cat-alpha|cat-beta')" "$(s23nlines vc 'started A01 ')"

for t in va nocat vc; do s23release "$t"; done
s23stop "$lva"
s23stop "$lnocat"
s23stop "$lvc"
s23release np
s23stop "$lnp"
loop_end
