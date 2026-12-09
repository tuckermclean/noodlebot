#!/bin/bash
# S23 model policy (slice 3b): the pickup's small session has the role `pickup` (S23-AC-5, S23-AC-6), seen through the real
# claude-code backend and the fake claude of testdata/lib/loop-s23.sh in the S09 world (testdata/lib/loop-s09.sh: a fake forge with
# an owner comment no question waits for, which makes the pickup session run). The fake claude records each call and ends at once. Two
# loops run side by side, both under a deepseek-like profile (MODEL_SUBAGENT set; the tiers are aliases, the profile maps them):
#   P  the policy file is valid-roles.json (pickup: sonnet, high), in the home of the test: the loop gives pickup.py a copy of the file,
#      NOODLEBOT_MODELS=<state>/pickup/models.json, and NOODLEBOT_MODEL_ROLE=pickup; the small start's argv has one --model with the
#      pickup tier (sonnet) in place of the small model's haiku and one --effort with the pickup effort (high); no
#      CLAUDE_CODE_SUBAGENT_MODEL in its environment.
#   Q  no policy file (its own home): the control, S18's small start unchanged: --model haiku, no --effort, no NOODLEBOT_MODELS and no
#      NOODLEBOT_MODEL_ROLE, CLAUDE_CODE_SUBAGENT_MODEL as the profile sets it.
# The small start's call is the one whose argv has --no-session-persistence (the loop starts node N01 with the same fake claude too).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s09.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
. "$src/testdata/lib/loop-s23-roles.sh"

# small_call <tag>: the number of the first recorded call that is a pickup's small start (--no-session-persistence in its argv)
small_call() {
	local d i c n
	for d in "$S23/$1/rec"/[0-9]*; do
		[ -e "$d/pid" ] || continue
		n=${d##*/} c=$(cat "$d/argc" 2>/dev/null) || continue
		for ((i = 1; i <= c; i++)); do [ "$(s23arg "$1" "$n" "$i")" = --no-session-persistence ] && { echo "$n"; return 0; }; done
	done
	return 1
}
have_small() { small_call "$1" >/dev/null; }
sarg() { s23arg "$1" "$(small_call "$1")" "$2"; }
sflag_is() { s23flag_is "$1" "$(small_call "$1")" "$2" "$3"; }
senv() { s23env "$1" "$(small_call "$1")" "$2"; }
sunset() { ! s23set "$1" "$(small_call "$1")" "$2"; }
sno_haiku() { [ "$(s23nflag "$1" "$(small_call "$1")" haiku)" = 0 ]; }

hP=$HOME   # the home of P: the test's own; Q's home has the profile and no policy file
hQ=$tmp/homeQ
mkdir -p "$hQ/.config/noodlebot" "$S23/P/rec" "$S23/Q/rec"
cp "$HOME/.config/noodlebot/token" "$HOME/.config/noodlebot/oauth-token" "$hQ/.config/noodlebot/"
rl_profile "$hP"
rl_profile "$hQ"
cp "$rl_good" "$hP/.config/noodlebot/models.json"
: >"$S23/P/rec/release"; : >"$S23/Q/rec/release"   # every call of the fake claude ends at once
ok() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

echo "== S23-AC-5, S23-AC-6: the pickup's small start under a valid policy file and without one"
setup P open
setup Q open
ok "S23-AC-5: setup: the policy file of P is valid under the profile" env HOME="$hP" python3 -I "$src/models.py" check "$rl_good" --profile deepseek
pathx=$S23/bin:$tmp/bin08:$PATH
s09loop P $(UV P) SCHED_HARNESS=claude-code SCHED_PROFILE=deepseek S23_REC="$S23/P/rec" PATH="$pathx" HOME="$hP"
s09loop Q $(UV Q) SCHED_HARNESS=claude-code SCHED_PROFILE=deepseek S23_REC="$S23/Q/rec" PATH="$pathx" HOME="$hQ"
DL=$(($(date +%s) + 45))
ok "S23-AC-5: the control's pickup session runs under the real backend (its fake claude records the small start)" dl have_small Q
ok "S23-AC-5: the pickup session of P runs under the real backend (its fake claude records the small start)" dl have_small P
copy=$(s09st P)/pickup/models.json
# the control: S18's small start
ok "S23-AC-6: control: the profile is in force (CLAUDE_CODE_SUBAGENT_MODEL is the profile's MODEL_SUBAGENT)" test "$(senv Q CLAUDE_CODE_SUBAGENT_MODEL)" = ds-sub
ok "S23-AC-5: control: without the file the small start's argv has one --model haiku" sflag_is Q --model haiku
ok "S23-AC-5: control: without the file the small start has no --effort" test "$(s23nflag Q "$(small_call Q)" --effort)" = 0
ok "S23-AC-5: control: without the file there is no NOODLEBOT_MODELS" sunset Q NOODLEBOT_MODELS
ok "S23-AC-5: control: without the file there is no NOODLEBOT_MODEL_ROLE" sunset Q NOODLEBOT_MODEL_ROLE
# the pickup role
ok "S23-AC-5: the small start's argv has exactly one --model, the pickup role's tier (sonnet)" sflag_is P --model sonnet
ok "S23-AC-5: the small start's argv has exactly one --effort, the pickup role's effort (high)" sflag_is P --effort high
ok "S23-AC-5: the small start's argv no longer names the small model haiku" sno_haiku P
ok "S23-AC-5: the small start's environment has NOODLEBOT_MODEL_ROLE=pickup" test "$(senv P NOODLEBOT_MODEL_ROLE)" = pickup
ok "S23-AC-5: NOODLEBOT_MODELS is the loop's copy, an absolute path <state>/pickup/models.json" rl_abs_copy "$(senv P NOODLEBOT_MODELS)" "$copy"
ok "S23-AC-5: that copy holds the policy file's bytes" rl_same_bytes "$copy" "$rl_good"
ok "S23-AC-6: the small start's environment has no CLAUDE_CODE_SUBAGENT_MODEL (the profile sets MODEL_SUBAGENT)" sunset P CLAUDE_CODE_SUBAGENT_MODEL
loop_end
