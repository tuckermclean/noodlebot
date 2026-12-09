#!/bin/bash
# S23 model policy (slice 2): under a profile with a BASE_URL the loop's check runs with --profile set to the selected
# profile: a tier the file names and the profile does not map, and a raw model id, hold the waiting node before any start.
# Covers the loop parts of S23-AC-7 and, for the status line, S23-AC-3. Two real loops run side by side in step, each with
# SCHED_PROFILE=deepseek and the policy file in place before its first tick (so nothing starts, ever, until it is fixed):
#   unm  the deepseek fixture profile has a BASE_URL, MODEL_HAIKU and MODEL_OPUS, no MODEL and no MODEL_SONNET, and the file
#        (valid.json) names sonnet: the loop holds node A01 for 3 loop ticks (counted by the loop's heartbeat, no wall-clock
#        wait) with one status-log line that names the tier sonnet and the profile deepseek (and the file, and carries
#        models.py's first problem line, which names both); a file whose first problem is another unmapped sonnet
#        (invalid-unmapped-tier.json) is said again, once (change 2: once per change of the first problem); a file that names
#        only the tiers the profile maps (valid-no-sonnet.json) lets the very next tick start the node, with no further
#        policy line.
#   raw  the profile maps every tier and the file (invalid-raw-model-id.json) names the native model id claude-opus-5-5: it
#        fails validation before any start (the loop holds node A01, one line carries the file's first problem, which
#        names the id); a valid file then starts the node at the next tick.
# The runs use the fake gh and claude of testdata/lib/loop-s23.sh. The profile's credential is a fake key in the run's
# home; no case prints it.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

declare -A first=() pol0=()
# no_start <tag>: no start of node A01 in the run: no fake claude call, no start line, no session
no_start() { local t=$1; s23ncalls "$t" 0 && ! grep -q 'started A01 ' "$(s23log "$t")" && [ ! -e "$(s23state "$t")/node/A01/session.pid" ]; }
a01_not_failed() { [ ! -e "$(s23state "$1")/node/A01/FAILED" ]; }
one_file_line() { [ "$(s23nfile "$1")" = 1 ]; }
two_file_lines() { [ "$(s23nfile "$1")" = 2 ]; }
# line_has <tag> <n> <text>...: the n-th status line naming the policy file holds each of the texts
line_has() {
	local t=$1 n=$2 l x; shift 2
	l=$(s23fileline "$t" "$n")
	[ -n "$l" ] || return 1
	for x in "$@"; do s23has "$l" "$x" || return 1; done
}
names_both() { s23has "$1" "$2" && s23has "$1" "$3"; }
differ() { [ -n "$1" ] && [ -n "$2" ] && [ "$1" != "$2" ]; }
under_deepseek() { HOME="$S23/$2/home" python3 -I "$src/models.py" check "$1" --profile deepseek >/dev/null; }
profile_maps_haiku_opus_only() { grep -q '^BASE_URL=' "$1" && grep -q '^MODEL_HAIKU=' "$1" && grep -q '^MODEL_OPUS=' "$1" && ! grep -qE '^(MODEL|MODEL_SONNET)=' "$1"; }
profile_maps_every_tier() { grep -q '^BASE_URL=' "$1" && grep -q '^MODEL_HAIKU=' "$1" && grep -q '^MODEL_SONNET=' "$1" && grep -q '^MODEL_OPUS=' "$1"; }
names_sonnet() { grep -q '"sonnet"' "$1"; }
started_a01() { grep -q 'started A01 ' "$(s23log "$1")" && [ -e "$(s23state "$1")/node/A01/session.pid" ]; }
# no_more_policy_line <tag>: the status log says no more of the policy than it did when pol0[<tag>] was taken (before the fix)
no_more_policy_line() { [ "$(s23polls "$1")" = "${pol0[$1]}" ]; }

echo "== S23-AC-7: under the deepseek profile (a BASE_URL, no MODEL, no MODEL_SONNET) a file naming sonnet holds the waiting node; a raw model id fails before any start"
s23new unm
s23new raw
unm_h=$S23/unm/home/.config/noodlebot raw_h=$S23/raw/home/.config/noodlebot
printf '%s\n' sk-S23-deepseek-SECRET-90210 >"$unm_h/deepseek-key"
printf '%s\n' sk-S23-deepseek-SECRET-90210 >"$raw_h/deepseek-key"
s23profile unm deepseek AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$unm_h/deepseek-key" MODEL_HAIKU=ds-haiku MODEL_OPUS=ds-opus
s23profile raw deepseek AUTH=api-key BASE_URL=https://deepseek.example/anthropic "TOKEN_FILE=$raw_h/deepseek-key" MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus
first[unm1]=$(s23first "$mfx/valid.json" unm deepseek)
first[unm2]=$(s23first "$mfx/invalid-unmapped-tier.json" unm deepseek)
first[raw]=$(s23first "$mfx/invalid-raw-model-id.json" raw deepseek)
s23ok unm "S23-AC-7: setup: the fixture profile has a BASE_URL and maps haiku and opus only (no MODEL, no MODEL_SONNET)" profile_maps_haiku_opus_only "$unm_h/profiles/deepseek"
s23ok unm "S23-AC-7: setup: the file names sonnet" names_sonnet "$mfx/valid.json"
s23ok unm "S23-AC-7: setup: models.py check --profile deepseek rejects the file, its first problem names sonnet and deepseek" names_both "${first[unm1]}" sonnet deepseek
s23ok unm "S23-AC-7: setup: invalid-unmapped-tier.json is rejected too, with another first problem, again sonnet under deepseek" names_both "${first[unm2]}" sonnet deepseek
s23ok unm "S23-AC-7: setup: the two files' first problems differ" differ "${first[unm1]}" "${first[unm2]}"
s23ok unm "S23-AC-7: setup: valid-no-sonnet.json (haiku and opus) is accepted under deepseek" under_deepseek "$mfx/valid-no-sonnet.json" unm
s23ok raw "S23-AC-7: setup: the raw run's fixture profile maps every tier, so the raw id is the file's only problem" profile_maps_every_tier "$raw_h/profiles/deepseek"
s23ok raw "S23-AC-7: setup: models.py check --profile deepseek rejects the file naming claude-opus-5-5, its first problem names the id" s23has "${first[raw]}" claude-opus-5-5
s23ok raw "S23-AC-7: setup: valid.json is accepted under the raw run's profile" under_deepseek "$mfx/valid.json" raw
s23policy unm "$mfx/valid.json"
s23policy raw "$mfx/invalid-raw-model-id.json"
s23loop unm SCHED_PROFILE=deepseek
pid_unm=$s23pid
s23loop raw SCHED_PROFILE=deepseek
pid_raw=$s23pid
s23ticks 4 unm raw || fail "S23-AC-7: setup: the loops went through four ticks"   # three whole ticks, the first at the loop's start
s23ok unm "S23-AC-7: the loop says the file is invalid in a status-log line that names it (tier sonnet under the deepseek profile)" s23said unm
s23ok raw "S23-AC-7: the loop says the file naming claude-opus-5-5 is invalid in a status-log line that names it" s23said raw
s23ok unm "S23-AC-7: the waiting node A01 is held: no start for 3 ticks (no fake claude call, no session, no start line)" no_start unm
s23ok unm "S23-AC-7: the held node A01 is not failed" a01_not_failed unm
s23ok unm "S23-AC-7: the status log has one line naming the policy file over those ticks" one_file_line unm
s23ok unm "S23-AC-7: that line names the tier sonnet and the profile deepseek" line_has unm 1 sonnet deepseek
s23ok unm "S23-AC-7: that line carries models.py's first problem for the file under deepseek" line_has unm 1 "${first[unm1]}"
s23ok raw "S23-AC-7: a file naming claude-opus-5-5 fails validation before any start: no fake claude call, no session, no start line" no_start raw
s23ok raw "S23-AC-7: the held node A01 is not failed" a01_not_failed raw
s23ok raw "S23-AC-7: the status log has one line naming the policy file over those ticks" one_file_line raw
s23ok raw "S23-AC-7: that line carries the file's first problem, which names claude-opus-5-5" line_has raw 1 "${first[raw]}" claude-opus-5-5
# once per change of the first problem (change 2); the raw run's file is fixed at the same time
s23policy unm "$mfx/invalid-unmapped-tier.json"
pol0[raw]=$(s23polls raw)
s23policy raw "$mfx/valid.json"
s23ticks 2 unm raw || fail "S23-AC-3: setup: the loops went through two more ticks after the change"
s23ok unm "S23-AC-3: a changed first problem is said at the next tick, once (two status-log lines naming the file in all, the first not said again)" two_file_lines unm
s23ok unm "S23-AC-3: the new line carries the new first problem" line_has unm 2 "${first[unm2]}"
s23ok unm "S23-AC-7: the new line names the tier sonnet and the profile deepseek" line_has unm 2 sonnet deepseek
s23ok unm "S23-AC-7: the node is still held after the change" no_start unm
s23ok raw "S23-AC-7: once the owner fixes the file the next tick starts the node A01 that the raw model id held" started_a01 raw
s23okw raw "S23-AC-7: the node started after the fix has its fake claude called (the first call)" 15 s23ncalls raw 1
s23ok raw "S23-AC-7: the fix adds no policy line to the status log (a valid file: starts go on as without the file)" no_more_policy_line raw
# the owner's file names only the tiers the profile maps
pol0[unm]=$(s23polls unm)
s23policy unm "$mfx/valid-no-sonnet.json"
s23ticks 2 unm || fail "S23-AC-7: setup: the loop went through two more ticks after the fix"
s23ok unm "S23-AC-7: a file naming only haiku and opus starts the waiting node A01 at the next tick (it was held before)" started_a01 unm
s23okw unm "S23-AC-7: the node started after the fix has its fake claude called (the first call)" 15 s23ncalls unm 1
s23ok unm "S23-AC-7: the fix adds no policy line to the status log" no_more_policy_line unm
s23release unm
s23release raw
s23stop "$pid_unm"
s23stop "$pid_raw"
loop_end
