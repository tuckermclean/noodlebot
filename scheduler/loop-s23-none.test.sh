#!/bin/bash
# S23 model policy (slice 2): the loop where the policy file changes nothing. Covers S23-AC-1 (without
# ~/.config/noodlebot/models.json a node starts with the fake claude's argv and environment the node's base gave it: no
# --effort, no --model, no NOODLEBOT_MODELS, and the status log has no policy line) and the default-profile case of
# S23-AC-7 (no SCHED_PROFILE and no profile file: a valid file naming haiku, sonnet and opus starts the waiting node, with
# no policy line in the status log). The cases pass at the node's base, where the loop never reads the file: they guard
# what the loop's check must leave alone, so they stay green while the hold is built (their checks fail on a loop that
# changes the argv or the environment of a start without the file, holds under the default profile, or says anything of
# the policy where there is none). A policy line is any status-log line that says models.json or "model policy".
# The runs are real loops with the fake gh and claude of testdata/lib/loop-s23.sh (a runtime root, a home and an
# environment of their own per run). "The base" is spelled out in the checks: the argv is the 13 arguments the harness
# builds for a node session (-p, the node skill's prompt, --plugin-dir, the permission and stream flags, the unattended
# system prompt), the environment is the loop's own plus the variables run-session.sh and the claude backend add.
# A third run has no models.py in its scheduler copy: the loop calls it only when the file exists (the frozen fixtures
# that copy single scheduler files into a scratch folder run a loop that has no models.py).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

nofile() { [ ! -e "$1" ]; }
nomodelvars() { ! s23set "$1" "$2" NOODLEBOT_MODELS && ! s23set "$1" "$2" NOODLEBOT_MODEL_ROLE; }
policy_valid() { python3 -I "$src/models.py" check "$1" >/dev/null; }
names_all_tiers() { grep -q '"haiku"' "$1" && grep -q '"sonnet"' "$1" && grep -q '"opus"' "$1"; }
no_sched_profile() { ! grep -q '^SCHED_PROFILE=' "$S23/$1/loop.env"; }
no_models_py_trace() { ! grep -q 'models\.py' "$S23/$1/loop.out"; }
base_added=$(printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_VERSION TMPDIR)

echo "== S23-AC-1: without ~/.config/noodlebot/models.json the loop starts a node as it did at the base"
s23new none
s23ok none "S23-AC-1: the run has no policy file" nofile "$S23/none/home/.config/noodlebot/models.json"
s23loop none
pid=$s23pid
s23okw none "S23-AC-1: with no policy file the loop starts node A01 (its fake claude is called)" 20 s23called none 1
s23okw none "S23-AC-1: the status log says A01 started" 10 s23hasline none 'started A01 '
s23ok none "S23-AC-1: the node's argv is the base's: -p, the node skill, --plugin-dir, the permission and stream flags, the prompt (13 arguments)" s23base_argv none 1 A01
s23ok none "S23-AC-1: the node's argv has no --model and no --effort" s23noflag none 1
s23ok none "S23-AC-1: the node's environment has neither NOODLEBOT_MODELS nor NOODLEBOT_MODEL_ROLE" nomodelvars none 1
s23ok none "S23-AC-1: the node's environment adds to the loop's own the base's variables and no other" test "$(s23added none 1)" = "$base_added"
s23ok none "S23-AC-1: the node's credential is the base's (the OAuth token of the built-in profile)" test "$(s23env none 1 CLAUDE_CODE_OAUTH_TOKEN)" = "$S23_OAUTH"
s23ticks 2 none || fail "S23-AC-1: setup: the loop went through two more ticks"
s23ok none "S23-AC-1: the status log has no policy line" test "$(s23polls none)" = 0
s23ok none "S23-AC-1: the loop started the node once (one call)" s23ncalls none 1
s23release none
s23stop "$pid"

echo "== S23-AC-1: a loop whose scheduler folder has no models.py, and no policy file, starts a node as it did at the base"
s23new nomod
rm -f "$S23/nomod/nb/scheduler/models.py"
s23ok nomod "S23-AC-1: the run has no policy file and no models.py" test ! -e "$S23/nomod/home/.config/noodlebot/models.json" -a ! -e "$S23/nomod/nb/scheduler/models.py"
s23loop nomod
pid=$s23pid
s23okw nomod "S23-AC-1: with no policy file and no models.py the loop starts node A01 (its fake claude is called)" 20 s23called nomod 1
s23ok nomod "S23-AC-1: that node's argv is the base's" s23base_argv nomod 1 A01
s23ok nomod "S23-AC-1: that node's environment is the base's (no policy variable, the base's added names only)" test "$(s23added nomod 1)" = "$base_added"
s23ticks 2 nomod || fail "S23-AC-1: setup: the loop went through two more ticks"
s23ok nomod "S23-AC-1: the status log has no policy line" test "$(s23polls nomod)" = 0
s23ok nomod "S23-AC-1: the loop's output never names models.py (it was not asked for)" no_models_py_trace nomod
s23release nomod
s23stop "$pid"

echo "== S23-AC-7: under the default profile a valid file naming haiku, sonnet and opus starts the waiting node, with no policy line"
s23new def
s23policy def "$mfx/valid.json"
s23ok def "S23-AC-7: the policy file is valid" policy_valid "$S23/def/home/.config/noodlebot/models.json"
s23ok def "S23-AC-7: the policy file names haiku, sonnet and opus" names_all_tiers "$S23/def/home/.config/noodlebot/models.json"
s23ok def "S23-AC-7: the run has no profile file" nofile "$S23/def/home/.config/noodlebot/profiles"
s23loop def
pid=$s23pid
s23ok def "S23-AC-7: the loop is given no SCHED_PROFILE" no_sched_profile def
s23okw def "S23-AC-7: under the default profile the valid file lets the waiting node A01 start (its fake claude is called)" 20 s23called def 1
s23okw def "S23-AC-7: the status log says A01 started" 10 s23hasline def 'started A01 '
s23ticks 2 def || fail "S23-AC-7: setup: the loop went through two more ticks"
s23ok def "S23-AC-7: the status log has no policy line" test "$(s23polls def)" = 0
s23ok def "S23-AC-7: the valid file starts the node once (one call)" s23ncalls def 1
s23release def
s23stop "$pid"
loop_end
