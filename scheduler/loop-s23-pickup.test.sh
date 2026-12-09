#!/bin/bash
# S23 model policy (slice 2): the hold stops the pickup's small session too. Change 2 of the node spec: with an invalid
# ~/.config/noodlebot/models.json "the loop starts no new session (a node, follow-up, triage, update, feedback, adopt,
# review, resume or pickup; running sessions are untouched)". The pickup is the session the loop's tick does not start:
# once a loop iteration, after the report step, the loop runs pickup.py, whose run is the harness's small start (S09). So a
# hold that only stops the start steps of the tick leaves it running. Fixture: testdata/lib/loop-s09.sh (the S09 pickup
# world: a fake forge with an owner comment on a thread where no question is open, and the fake harness, whose small start
# is the pickup session and whose start is node N01's, which a free slot starts).
# One loop runs with the policy file (invalid-multiple.json) in place before its first tick. For 3 loop ticks (counted by
# the loop's heartbeat, no wall-clock wait): no small-model call and no pickup event, the comment stays unhandled, node N01
# is not started either (the control that the world starts something when the file is fine), and the status log has one
# line that names the file and carries its first problem. Once the owner fixes the file the pickup run happens, the comment
# is handled and N01 starts, with no further policy line.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s09.sh"

bad=$src/testdata/models/invalid-multiple.json good=$src/testdata/models/valid.json
policy=$HOME/.config/noodlebot/models.json
first=$(python3 -I "$src/models.py" check "$bad" 2>/dev/null | head -n 1)
# put <file>: the policy file becomes that file (written beside it and renamed into place: a loop never reads half a file)
put() { cp "$1" "$policy.tmp" && mv -fT "$policy.tmp" "$policy"; }
nfile() { s09count "$1" 'models\.json'; }                               # the status-log lines that name the file
npol() { s09count "$1" 'models\.json|model polic'; }                    # the status-log lines that say anything of the policy
fileline() { grep -F -- 'models.json' "$(s08st "$1")" 2>/dev/null | sed -n 1p; }
line_has_first() { [ -n "$first" ] && case $(fileline "$1") in *"$first"*) true ;; *) false ;; esac; }
unhandled() { ! handled "$1" "$2"; }
invalid() { ! python3 -I "$src/models.py" check "$1" >/dev/null 2>&1; }

echo "== S23-AC-3: an invalid policy file stops the pickup's session and node N01's start; a fixed file lets both run"
setup P open   # the world, its seed, the usage reading ("open"), the owner comment (id in ID_P) and the pickup session's script (a note)
ok "S23-AC-3: setup: the policy file is invalid (its first problem: $first)" invalid "$bad"
put "$bad"
s09loop P $(UV P) FAKE_HARNESS_SCRIPT="$S08/plain.events"
ticker P
ok "S23-AC-3: setup: the loop is ticking (its heartbeat is counted)" wait_until 15 test -s "$S09/P.hb"
mark P
ticks_since 4 P || fail "S23-AC-3: setup: the loop went through four more ticks"   # the hold is in force from the loop's first tick: three whole ticks and more
ok "S23-AC-3: with the invalid file the pickup session does not run for 3 ticks (no small-model call)" is s09small 0 P
ok "S23-AC-3: the status log has no 'pickup run' event" is s09count 0 P 'pickup run '
ok "S23-AC-3: the owner's comment is not handled" unhandled P "$ID_P"
ok "S23-AC-3: node N01, which a free slot starts without the file, is not started either (no start, no resume call)" is s09units 0 P
ok "S23-AC-3: the status log has one line naming the policy file over those ticks" is nfile 1 P
ok "S23-AC-3: that line carries the file's first problem" line_has_first P
# the owner fixes the file
pol0=$(npol P)
put "$good"
DL=$(($(date +%s) + 30))
ok "S23-AC-3: once the file is fixed the pickup session runs (a small-model call)" dl ge s09small 1 P
ok "S23-AC-3: its decision is recorded: the comment is handled" dl handled P "$ID_P"
ok "S23-AC-3: node N01 starts (a start call)" dl ge s09units 1 P
ok "S23-AC-3: the fix adds no policy line to the status log" is npol "$pol0" P
loop_end
