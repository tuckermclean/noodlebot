#!/bin/bash
# S23 model policy (slice 3a): a node build under a deepseek-like fixture profile (AUTH=api-key, a BASE_URL, MODEL, every tier
# and MODEL_SUBAGENT mapped to ds-* values, none of them a claude- id). Covers the profile case of S23-AC-6 (with a valid
# file the node's environment has no CLAUDE_CODE_SUBAGENT_MODEL although the profile sets MODEL_SUBAGENT, and
# ANTHROPIC_MODEL, ANTHROPIC_DEFAULT_{HAIKU,SONNET,OPUS}_MODEL and ANTHROPIC_SMALL_FAST_MODEL are what S18 sets for the
# profile; without the file CLAUDE_CODE_SUBAGENT_MODEL is S18's and there is no NOODLEBOT_MODELS or NOODLEBOT_MODEL_ROLE) and
# the deepseek case of S23-AC-7 (with a valid file no claude- model id and no value outside the profile's mapping appears in
# the fake claude's argv, its model variables or the unit's events.jsonl; the --model value is a tier alias). Two real loops
# run side by side with the fake gh and claude of testdata/lib/loop-s23.sh, both with SCHED_PROFILE=deepseek:
#   ds   the policy file is valid-distinct.json (orchestrator: sonnet, xhigh)
#   dsn  no policy file: the control, S18's environment for the profile
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"

unset_var() { ! s23set "$1" "$2" "$3"; }
no_claude_id_in_argv() {
	local i c
	c=$(cat "$S23/$1/rec/$2/argc" 2>/dev/null) && [ "${c:-0}" -gt 0 ] || return 1
	for ((i = 1; i <= c; i++)); do case $(s23arg "$1" "$2" "$i") in *claude-*) return 1 ;; esac; done
}
no_claude_id_in_vars() { local v; v=$(s23model_vars "$1" "$2"); [ -n "$v" ] && ! printf '%s\n' "$v" | grep -q 'claude-'; }
no_claude_id_in_events() { s23events "$1" && ! grep -q 'claude-' "$(s23state "$1")/node/A01/events.jsonl"; }
tier_alias() { case $1 in haiku | sonnet | opus) return 0 ;; esac; return 1; }
model_flag_is_alias() { tier_alias "$(s23flagval "$1" "$2" --model)"; }
expect_vars() {   # the model variables S18 sets for the fixture profile (the control's), in this call
	[ "$(s23env "$1" "$2" ANTHROPIC_MODEL)" = ds-model ] && [ "$(s23env "$1" "$2" ANTHROPIC_DEFAULT_HAIKU_MODEL)" = ds-haiku ] &&
		[ "$(s23env "$1" "$2" ANTHROPIC_SMALL_FAST_MODEL)" = ds-haiku ] && [ "$(s23env "$1" "$2" ANTHROPIC_DEFAULT_SONNET_MODEL)" = ds-sonnet ] &&
		[ "$(s23env "$1" "$2" ANTHROPIC_DEFAULT_OPUS_MODEL)" = ds-opus ]
}
fixture() {   # <tag>: the run's deepseek-like profile
	local h=$S23/$1/home/.config/noodlebot
	printf '%s\n' sk-S23-deepseek-SECRET-90210 >"$h/deepseek-key"
	s23profile "$1" deepseek AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$h/deepseek-key" MODEL=ds-model \
		MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-sub
}

echo "== S23-AC-6, S23-AC-7: a node build under the deepseek fixture profile, with a valid policy file and without"
s23new ds
s23new dsn
fixture ds
fixture dsn
prof=$S23/ds/home/.config/noodlebot/profiles/deepseek
s23policy ds "$mfx/valid-distinct.json"
s23ok ds "S23-AC-7: setup: the file is valid under the fixture profile (every tier mapped)" env HOME="$S23/ds/home" python3 -I "$src/models.py" check "$mfx/valid-distinct.json" --profile deepseek
s23ok ds "S23-AC-7: setup: no value of the profile is a claude- id" test -z "$(grep 'claude-' "$prof")"
s23loop ds SCHED_PROFILE=deepseek
pid_ds=$s23pid
s23loop dsn SCHED_PROFILE=deepseek
pid_dsn=$s23pid
s23okw ds "S23-AC-7: under the deepseek profile the valid file lets node A01 start (its fake claude is called)" 20 s23called ds 1
s23okw dsn "S23-AC-6: the control (no policy file) starts node A01" 20 s23called dsn 1
s23okw ds "S23-AC-7: the unit's events.jsonl has the session's first event" 10 s23events ds
# S23-AC-6
s23ok dsn "S23-AC-6: without the file CLAUDE_CODE_SUBAGENT_MODEL is S18's (the profile's MODEL_SUBAGENT)" test "$(s23env dsn 1 CLAUDE_CODE_SUBAGENT_MODEL)" = ds-sub
s23ok dsn "S23-AC-6: without the file the tier aliases are S18's for the profile" expect_vars dsn 1
s23ok dsn "S23-AC-6: without the file the node's argv is the base's (no --model, no --effort)" s23base_argv dsn 1 A01
s23ok dsn "S23-AC-6: without the file there is no NOODLEBOT_MODELS" unset_var dsn 1 NOODLEBOT_MODELS
s23ok dsn "S23-AC-6: without the file there is no NOODLEBOT_MODEL_ROLE" unset_var dsn 1 NOODLEBOT_MODEL_ROLE
s23ok ds "S23-AC-6: with the file the environment has no CLAUDE_CODE_SUBAGENT_MODEL (the profile sets MODEL_SUBAGENT)" unset_var ds 1 CLAUDE_CODE_SUBAGENT_MODEL
s23ok ds "S23-AC-6: with the file the tier aliases are as S18 sets them for the profile" expect_vars ds 1
s23ok ds "S23-AC-6: with the file the node's role pair is given (--model sonnet, --effort xhigh)" s23flag_is ds 1 --model sonnet
s23ok ds "S23-AC-6: with the file the node's argv has one --effort, xhigh" s23flag_is ds 1 --effort xhigh
# S23-AC-7
s23ok ds "S23-AC-7: no argument of the fake claude's argv contains claude-" no_claude_id_in_argv ds 1
s23ok ds "S23-AC-7: no model variable of its environment contains claude-" no_claude_id_in_vars ds 1
s23ok ds "S23-AC-7: the --model value is a tier alias (haiku, sonnet or opus), an id the profile maps" model_flag_is_alias ds 1
s23ok ds "S23-AC-7: every ANTHROPIC_*MODEL value is a value of the profile's MODEL keys" s23vars_in_profile ds 1 "$prof"
s23ok ds "S23-AC-7: the unit's events.jsonl has no claude- id" no_claude_id_in_events ds
s23ok ds "S23-AC-7: the session has the NOODLEBOT_MODEL_ROLE, orchestrator" test "$(s23env ds 1 NOODLEBOT_MODEL_ROLE)" = orchestrator
s23release ds
s23release dsn
s23stop "$pid_ds"
s23stop "$pid_dsn"
loop_end
