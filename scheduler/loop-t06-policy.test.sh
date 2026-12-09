#!/bin/bash
# T06 slice S6 (S23-AC-5 with T06-AC-14; the merge of T06 with S23): the pickup checks its copy of the owner's model policy file
# (HOME/.config/noodlebot/models.json) under the profile the run takes, not under SCHED_PROFILE or anthropic. With SCHED_PROFILES
# (and no SCHED_PROFILE) the profile capacity.py claims can be one that maps no tier of the pickup role (a BASE_URL and no
# MODEL_<TIER>/MODEL key): the copy is then not valid under it, no pickup run starts, the claim is released (the profile's
# capacity is not held) and report.log says "pickup: the model policy copy ... is not valid". The world is that of
# loop-t06-pickup.test.sh (a fake forge, one owner comment, a held small-model call that keeps a started run going).
#   sh scheduler/loop-t06-policy.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

runs() { t6smalls "$1" /pickup/; }                       # runs <name>: the pickup runs the loop started (small-model calls in pickup/)
RP=$(t6root p)
GP=$T06/g-policy         # the gate of the pickup runs: a run's small-model call stays running until it exists
POL=$src/testdata/models/valid.json   # pickup: haiku; valid under anthropic, not under a profile with a BASE_URL and no haiku key
# bp: a BASE_URL and no MODEL_HAIKU / MODEL; one session at most, so that a claim left held shows
t6profile bp BASE_URL=http://127.0.0.1:9 MAX_SESSIONS=1
cp "$POL" "$HOME/.config/noodlebot/models.json"

t6fk pol
t6pseed "$RP" pol
t6commentpk pol "an unplaceable owner comment for run pol" "$T06/pol.small" >/dev/null
t6loopfk "$RP" pol SCHED_PROFILES=bp SCHED_RAMP=1 USAGE_PROBE=0 FAKE_HARNESS_SMALL_SCRIPT="$T06/pol.small" T06_HOLD_SMALL="$GP" T06_HOLD_START="$T06/never"
DL=$(($(date +%s) + 25))
ST=$RP/state/pol

echo "== S23-AC-5 with T06-AC-14: the pickup's policy copy is checked under the profile the run takes"
setup_ok() {
	python3 -I "$src/models.py" check "$POL" --profile anthropic >/dev/null 2>&1 &&
		! python3 -I "$src/models.py" check "$POL" --profile bp >/dev/null 2>&1
}
t6ok "S23-AC-5 setup: the policy file is valid under anthropic and not under bp (BASE_URL, no haiku key)" setup_ok
decided() { grep -q 'pickup: the model policy copy .* is not valid' "$ST/report.log" 2>/dev/null || [ "$(runs pol)" -ge 1 ]; }
copied() { [ -f "$ST/pickup/models.json" ]; }
t6ok "setup: the pickup step ran (the policy copy was made)" dl copied
dl decided
no_run() { [ "$(runs pol)" = 0 ] && ! ls -d "$ST"/pickup/[0-9]*/ >/dev/null 2>&1; }
t6ok "S23-AC-5: with bp claimed and the copy not valid under bp no pickup run starts (no small-model call, no run folder)" no_run
claim_free() { t6admits "$RP" bp; }
DL=$(($(date +%s) + 6))   # a tick claims bp for an instant, so wait for a moment when it is free
t6ok "T06-AC-14: the claim is released: bp admits another session again (MAX_SESSIONS=1)" dl claim_free
logged() { grep -q 'pickup: the model policy copy .* is not valid' "$ST/report.log" 2>/dev/null; }
t6ok "S23-AC-5: report.log has \"pickup: the model policy copy ... is not valid\"" logged
t6gate "$GP"
t6done
