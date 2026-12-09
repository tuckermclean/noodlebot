# Shared by scheduler/loop-s23-roles.test.sh, loop-s23-prroles.test.sh and loop-s23-pickrole.test.sh (bash; source it after
# loop-prelude.sh, `exec </dev/null`, testdata/lib/loop-s20.sh, loop-s23.sh and loop-s23-model.sh): the role of each kind of
# session start (S23-AC-5) and the subagent variable (S23-AC-6), seen through the REAL claude_code backend and the fake claude of
# loop-s23.sh, in the worlds of the S20 runs (a fake forge, one repository, one runtime root per run under $tmp/S20). A run is a
# tag as in testdata/lib/loop-s23-kinds.sh; the fake claude of a run records its calls under $S23/<tag>/rec/<n> (arg.<i>, argc,
# env, pid), so the helpers of loop-s23.sh (s23arg, s23env, s23set, s23called) and loop-s23-model.sh (s23flag_is, s23nflag) read
# them by the tag. The policy file is valid-roles.json (a different pair for each role) and the profile is a deepseek-like
# fixture whose MODEL_SUBAGENT is set (so that a CLAUDE_CODE_SUBAGENT_MODEL in a session's environment would be S18's).
#   rl_pol                         the home of the test: the policy file (valid-roles.json) and the profile "deepseek"
#   rl_new <tag>                   s20new, the run's recording folder and the fake claude first on its PATH
#   rl_loop <tag> [VAR=value...]   the loop of the run (s20loop) on the real backend under the profile, the start queue on
#   rl_unit <tag> <role> <unit dir> <what> [resume]   the checks of the run's first call (a start, or a resume): it is made, its
#                                  argv has exactly one --model and one --effort with the role's pair, its environment has
#                                  NOODLEBOT_MODEL_ROLE=<role> and NOODLEBOT_MODELS the unit's copy of the policy file (an
#                                  absolute path, <unit dir>/models.json, the file's bytes), no CLAUDE_CODE_SUBAGENT_MODEL
#   rl_stale <dir>                 a stale models.json (other bytes than the policy file) in the unit's folder, before the
#                                  start: a start or resume writes a fresh copy
#   rl_idle <tag> node|issue|pr <key>   a live session of the unit idle by the usage limit under the real backend (s20idle is the fake
#                                  harness's, whose stream the real backend does not read): a run-session.sh on a fake claude that
#                                  prints a rejected five-hour rate_limit_event whose window reset 300 s ago and a limit result, then
#                                  stays alive; its pid in session.pid
#   rl_release <tag>...            the fake claudes end
rl_good=$src/testdata/models/valid-roles.json
rl_other=$src/testdata/models/valid.json
declare -A rl_tier=([orchestrator]=sonnet [triage]=opus [pickup]=sonnet)
declare -A rl_effort=([orchestrator]=xhigh [triage]=low [pickup]=high)

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
DL=0
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

# rl_profile <home>: the deepseek-like profile of that home (every tier and MODEL_SUBAGENT mapped to a ds-* value)
rl_profile() {
	local h=$1/.config/noodlebot
	mkdir -p "$h/profiles"
	printf '%s\n' sk-S23-roles-SECRET-1234 >"$h/deepseek-key"
	printf '%s\n' AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$h/deepseek-key" MODEL=ds-model \
		MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus MODEL_SUBAGENT=ds-sub >"$h/profiles/deepseek"
}
rl_pol() {
	rl_profile "$HOME"
	cp "$rl_good" "$HOME/.config/noodlebot/models.json.tmp" && mv -fT "$HOME/.config/noodlebot/models.json.tmp" "$HOME/.config/noodlebot/models.json"
}
rl_new() {
	s20new "$1"
	mkdir -p "$S23/$1/rec" && cp "$S23/bin/claude" "$S20/$1/bin/claude" && chmod +x "$S20/$1/bin/claude"
}
rl_loop() {
	local t=$1; shift
	s20loop "$t" SCHED_HARNESS=claude-code SCHED_PROFILE=deepseek S23_REC="$S23/$t/rec" SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0 "$@"
}
rl_idle() {
	local tag=$1 kind=$2 key=$3 d=$S20/$1 sd wt prompt
	case $kind in
	node) sd=$d/data/state/$S20_RT/node/$key wt=$d/data/worktrees/$S20_RT/$key prompt="/noodlebot:node $key" ;;
	issue) sd=$d/data/state/$S20_RT/issue/$key wt=$d/data/worktrees/$S20_RT/issue-$key prompt="/noodlebot:triage $key" ;;
	pr) sd=$d/data/state/$S20_RT/pr/$key wt=$d/data/worktrees/$S20_RT/pr-$key prompt="/noodlebot:triage --update $key" ;;
	*) return 1 ;;
	esac
	mkdir -p "$sd" "$wt" "$d/binidle"
	cat >"$d/binidle/claude" <<'EOT'
#!/bin/sh
r=$(( $(date +%s) - 300 ))
printf '{"type":"system","subtype":"init","session_id":"sid-rl-idle"}\n'
printf '{"type":"rate_limit_event","rate_limit_info":{"status":"rejected","resetsAt":%s,"rateLimitType":"five_hour","unifiedWindows":{"five_hour":{"utilization":1.0,"resetsAt":%s,"status":"rejected"}}},"session_id":"sid-rl-idle"}\n' "$r" "$r"
printf '%s\n' '{"type":"result","subtype":"error_during_execution","result":"You have hit your usage limit"}'
sleep 300
EOT
	chmod +x "$d/binidle/claude"
	( exec env -u SCHED_PROFILE SCHED_HARNESS=claude-code SCHED_PROFILE=deepseek PATH="$d/binidle:$PATH" \
		sh "$src/testdata/lib/fixture-start.sh" bash "$d/nb/scheduler/run-session.sh" "$wt" "$sd" "$prompt" \
		>>"$sd/session.jsonl" 2>>"$sd/session.stderr" ) &
	echo "$!" >"$sd/session.pid"
	pids+=("$!")
	wait_until 15 rl_idle_up "$sd"
}
# the session is up and has said the limit: its raw stream has the rejected rate-limit event and the limit result
rl_idle_up() {
	local p
	p=$(cat "$1/session.pid" 2>/dev/null) || return 1
	[ -n "$p" ] && kill -0 "$p" 2>/dev/null && grep -q 'You have hit your usage limit' "$1/session.jsonl" 2>/dev/null
}
rl_stale() { mkdir -p "$1" && cp "$rl_other" "$1/models.json"; }
rl_release() { local t; for t in "$@"; do : >"$S23/$t/rec/release"; done; }

rl_abs_copy() { case $1 in /*) [ "$1" = "$2" ] ;; *) return 1 ;; esac; }
rl_same_bytes() { cmp -s "$1" "$2"; }
rl_unset() { ! s23set "$1" 1 "$2"; }
rl_profile_in_force() { [ "$(s23env "$1" 1 ANTHROPIC_MODEL)" = ds-model ]; }
rl_unit() {
	local t=$1 role=$2 dir=$3 what=$4 kind=${5:-start} id=S23-AC-5
	ck "$id: $what: the real backend is called ($kind: the fake claude records the call)" dl s23called "$t" 1
	[ "$kind" != resume ] || ck "$id: $what: setup: the call is the resume of the idle session (one --resume argument)" test "$(s23nflag "$t" 1 --resume)" = 1
	ck "$id: $what: setup: the profile is in force (ANTHROPIC_MODEL is the profile's)" rl_profile_in_force "$t"
	ck "$id: $what: the argv has exactly one --model, the $role role's tier (${rl_tier[$role]})" s23flag_is "$t" 1 --model "${rl_tier[$role]}"
	ck "$id: $what: the argv has exactly one --effort, the $role role's effort (${rl_effort[$role]})" s23flag_is "$t" 1 --effort "${rl_effort[$role]}"
	ck "$id: $what: the environment has NOODLEBOT_MODEL_ROLE=$role" test "$(s23env "$t" 1 NOODLEBOT_MODEL_ROLE)" = "$role"
	ck "$id: $what: NOODLEBOT_MODELS is the unit's copy, an absolute path <unit dir>/models.json" rl_abs_copy "$(s23env "$t" 1 NOODLEBOT_MODELS)" "$dir/models.json"
	ck "$id: $what: that copy holds the policy file's bytes (a fresh copy of the file at the $kind)" rl_same_bytes "$dir/models.json" "$rl_good"
	ck "S23-AC-6: $what: no CLAUDE_CODE_SUBAGENT_MODEL in the environment (the profile sets MODEL_SUBAGENT)" rl_unset "$t" CLAUDE_CODE_SUBAGENT_MODEL
}
