#!/bin/bash
# S23 model policy (slice 3a): a node build under the default profile. Covers S23-AC-4 (a started session's NOODLEBOT_MODELS
# names a copy of the validated file in its state folder, <state>/node/A01/models.json, and an edit of
# ~/.config/noodlebot/models.json after the start does not change that copy), the node case of S23-AC-5 (a file whose roles
# each name a different pair, valid-distinct.json: the node's fake claude gets exactly one --model with the orchestrator's
# tier and one --effort with its effort, and NOODLEBOT_MODEL_ROLE=orchestrator) and the default-profile case of S23-AC-6
# (with the file no CLAUDE_CODE_SUBAGENT_MODEL, the tier aliases as S18 sets them; without the file S18's environment, no
# NOODLEBOT_MODELS, no NOODLEBOT_MODEL_ROLE, no --model, no --effort). Two real loops run side by side with the fake gh and
# claude of testdata/lib/loop-s23.sh:
#   cp  the policy file is valid-distinct.json (orchestrator: sonnet, xhigh) from the first tick; the session stays alive
#       (the fake claude waits for s23release) while the owner rewrites the policy file with valid.json and then removes it.
#   an  no policy file: the control, S18's environment unchanged.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"

same_bytes() { cmp -s "$1" "$2"; }
is_abs_copy() { case $1 in /*) [ "$1" = "$2" ] ;; *) return 1 ;; esac; }
a_file() { [ -f "$1" ]; }
unset_var() { ! s23set "$1" "$2" "$3"; }
same_vars() { [ "$(s23model_vars "$1" "$2" | grep -v "^NOODLEBOT_MODEL_ROLE=")" = "$(s23model_vars "$3" "$4")" ]; }
h=$S23/cp/home/.config/noodlebot
pol=$h/models.json
copy=$(s23state_copy cp)

echo "== S23-AC-4, S23-AC-5 (node), S23-AC-6: a node build with a valid policy file whose roles name different pairs"
s23new cp
s23new an
s23policy cp "$mfx/valid-distinct.json"
s23ok cp "S23-AC-5: setup: the policy file is valid" python3 -I "$src/models.py" check "$pol"
s23ok cp "S23-AC-5: setup: the file's orchestrator pair is sonnet and xhigh, not the pair of the other roles" grep -q '"orchestrator": {"model": "sonnet", "effort": "xhigh"}' "$pol"
s23loop cp
pid_cp=$s23pid
s23loop an
pid_an=$s23pid
s23okw cp "S23-AC-4: the loop starts node A01 under the valid file (its fake claude is called)" 20 s23called cp 1
s23okw an "S23-AC-6: the control (no policy file) starts node A01" 20 s23called an 1
# S23-AC-4
s23ok cp "S23-AC-4: the session's NOODLEBOT_MODELS is the copy in the node's state folder (an absolute path, <state>/node/A01/models.json)" is_abs_copy "$(s23env cp 1 NOODLEBOT_MODELS)" "$copy"
s23ok cp "S23-AC-4: that copy is a file" a_file "$copy"
s23ok cp "S23-AC-4: the copy holds the policy file's bytes" same_bytes "$copy" "$mfx/valid-distinct.json"
cp "$copy" "$S23/cp/copy.orig" 2>/dev/null
s23policy cp "$mfx/valid.json"
s23ticks 2 cp || fail "S23-AC-4: setup: the loop went through two more ticks after the edit"
s23ok cp "S23-AC-4: the session is still live after the edit (the fake claude waits)" test -e "$S23/cp/rec/1/pid" -a ! -e "$S23/cp/rec/release"
s23ok cp "S23-AC-4: setup: the edited policy file has other bytes than the copy" test -n "$(cmp "$pol" "$copy" 2>&1)"
s23ok cp "S23-AC-4: an edit of ~/.config/noodlebot/models.json after the start does not change the copy" same_bytes "$copy" "$S23/cp/copy.orig"
rm -f "$pol"
s23ticks 2 cp || fail "S23-AC-4: setup: the loop went through two more ticks after the removal"
s23ok cp "S23-AC-4: the removal of the policy file does not change the copy either" same_bytes "$copy" "$S23/cp/copy.orig"
s23ok cp "S23-AC-4: the copy still holds the policy file's bytes of the start" same_bytes "$copy" "$mfx/valid-distinct.json"
# S23-AC-5: the node's role
s23ok cp "S23-AC-5: the node's argv has exactly one --model, the orchestrator's tier (sonnet)" s23flag_is cp 1 --model sonnet
s23ok cp "S23-AC-5: the node's argv has exactly one --effort, the orchestrator's effort (xhigh)" s23flag_is cp 1 --effort xhigh
s23ok cp "S23-AC-5: the node's environment has NOODLEBOT_MODEL_ROLE=orchestrator" test "$(s23env cp 1 NOODLEBOT_MODEL_ROLE)" = orchestrator
# S23-AC-6: the default profile, with and without the file
s23ok cp "S23-AC-6: with the file the node's environment has no CLAUDE_CODE_SUBAGENT_MODEL" unset_var cp 1 CLAUDE_CODE_SUBAGENT_MODEL
s23ok cp "S23-AC-6: with the file the tier aliases are as S18 sets them (the control's model variables)" same_vars cp 1 an 1
s23ok an "S23-AC-6: without the file the node's argv is the base's (no --model, no --effort)" s23base_argv an 1 A01
s23ok an "S23-AC-6: without the file the environment has no NOODLEBOT_MODELS and no NOODLEBOT_MODEL_ROLE" unset_var an 1 NOODLEBOT_MODELS
s23ok an "S23-AC-6: without the file no NOODLEBOT_MODEL_ROLE" unset_var an 1 NOODLEBOT_MODEL_ROLE
s23ok an "S23-AC-6: without the file the environment is S18's (the default profile: no CLAUDE_CODE_SUBAGENT_MODEL)" unset_var an 1 CLAUDE_CODE_SUBAGENT_MODEL
s23ok an "S23-AC-6: without the file nothing is added to the loop's environment but the base's variables" test "$(s23added an 1)" = "$(printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_VERSION TMPDIR)"
s23release cp
s23release an
s23stop "$pid_cp"
s23stop "$pid_an"
loop_end
