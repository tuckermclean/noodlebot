#!/bin/bash
# T06 slice S7 (S23-AC-7 "held, not failed" under T06-AC-14; the owner's answers of 20261209T141525Z): a unit the loop starts is
# checked against the owner's model policy file (HOME/.config/noodlebot/models.json) under the profile it claimed, after the claim and
# before the start is counted, not only the pickup run (loop-t06-policy.test.sh).
#  S7a  With SCHED_PROFILES=bp (a BASE_URL and no MODEL_<TIER>/MODEL key) and a file valid under anthropic and not under bp, a node
#       start (launch) starts no session (no harness call, no start used), releases the claim (bp admits a session again with
#       MAX_SESSIONS=1), says ONE status line per change that names the profile (bp) and the role's tier (opus, the orchestrator's,
#       from the file) and carries no text of the policy file or the profile file, and leaves the node waiting, not FAILED. The
#       control, in the same world: bc, a profile that maps every tier, starts the node, so a loop with no start step cannot pass.
#       (The resume of a limit-idle session, resume_idle, takes the same check under the session's own profile: not encoded, its
#       fixture, a live run-session.sh with a limit-idle log, is loop-s20.sh's, not this world's.)
#  S7b  probe_step starts no probe (no small-model call in probe/, no capacity claim) while the policy file is invalid (a raw model id:
#       the tick's hold), in the probe world of loop-t06-probe.test.sh (a soft hold, a reading an hour old, the default USAGE_PROBE);
#       the control is the same loop once the file is valid, which probes.
# The loops share the test's HOME, so the file is invalid first (S7b), then valid (S7a and the control of S7b).
#   sh scheduler/loop-t06-policy2.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

PF=$HOME/.config/noodlebot/models.json
VALID=$src/testdata/models/valid.json
RAW=$src/testdata/models/invalid-raw-model-id.json
chk() { python3 -I "$src/models.py" check "$1" --profile "$2" >/dev/null 2>&1; }   # chk <file> <profile>: models.py check passes
NOW=$(date +%s)
R5=$((NOW + 4 * 3600))
RP=$(t6root p) RB=$(t6root b) RC=$(t6root c)
HOLD=$T06/never
# ppa: a plain profile (the file is valid under it, as under anthropic), at 95% of its five-hour window an hour ago: a soft hold with a stale reading.
t6profile ppa
# bp: a BASE_URL and no model key; one session at most, so that a claim left held shows. bc: the same with every tier mapped.
t6profile bp BASE_URL=http://127.0.0.1:9 MAX_SESSIONS=1
t6profile bc BASE_URL=http://127.0.0.1:9 MAX_SESSIONS=1 MODEL_OPUS=m-opus MODEL_SONNET=m-sonnet MODEL_HAIKU=m-haiku
t6reading "$RP" zu/node/S1 ppa 0.95 "$R5" allowed 3600
echo fake >"$RP/state/zu/node/S1/harness"   # since S25 D6 a folder's events are read through the backend its harness file names
probes() { t6smalls pi /probe/; }
probes_ge() { [ "$(probes)" -ge 1 ]; }
no_probe_claim() { ! t6capq "$RP" "/state/pi/probe"; }   # capacity.py never saw a claim on the probe's key

echo "== S23-AC-7 under T06-AC-14 (S7b): probe_step starts no probe under an invalid policy file; the same loop probes once it is valid"
cp "$RAW" "$PF"
raw_bad() { ! chk "$PF" anthropic; }
t6ok "S7b setup: the file (a raw model id) is not valid under anthropic" raw_bad
t6loop "$RP" pi SCHED_PROFILE=ppa
t6ok "S7b setup: the loop holds on the policy file (its status log says the file is invalid)" wait_until 12 t6logq "$(t6st "$RP" pi)" 'model policy .* is invalid'
t6ok "S7b setup: the loop saw the soft hold of ppa (throttle engaged, in the world where the valid file lets it probe)" wait_until 12 t6logq "$(t6st "$RP" pi)" 'throttle engaged'
t6quiet pi 4
no_probe() { [ "$(probes)" = 0 ] && no_probe_claim; }
t6ok "S23-AC-7: while the file is invalid pi starts no probe in four ticks (no small-model call in probe/) and takes no claim for one" no_probe

echo "== S23-AC-7 under T06-AC-14 (S7a): a node start under a profile the file is not valid under is held, not failed"
setup_ok() { chk "$VALID" anthropic && chk "$VALID" bc && chk "$VALID" ppa && ! chk "$VALID" bp; }
t6ok "S7a setup: valid.json is valid under anthropic, bc and ppa, and not under bp" setup_ok
cp "$VALID" "$PF.tmp" && mv -f "$PF.tmp" "$PF"
t6loop "$RB" bh SCHED_PROFILES=bp USAGE_PROBE=0 T06_HOLD_START="$HOLD"
t6loop "$RC" bc SCHED_PROFILES=bc USAGE_PROBE=0 T06_HOLD_START="$HOLD"
DL=$(($(date +%s) + 30))
t6ok "S23-AC-7 (control S7b): once the file is valid the same loop probes (pi starts a probe)" dl probes_ge
bc_started() { [ "$(t6starts bc N01)" -ge 1 ]; }
t6ok "S23-AC-7 (control S7a): with a profile that maps every tier the same world starts node N01 (bc)" dl bc_started
t6quiet bh 4
STB=$(t6st "$RB" bh)
tier_lines() { grep -E '(^|[^A-Za-z0-9_.-])bp([^A-Za-z0-9_.-]|$)' "$STB/status.log" 2>/dev/null | grep -cE '(^|[^A-Za-z0-9_.-])opus([^A-Za-z0-9_.-]|$)'; }
n1=$(tier_lines)
no_start() {
	local f
	[ "$(t6starts bh)" = 0 ] || return 1
	! grep -q 'started N0' "$STB/status.log" 2>/dev/null || return 1   # the loop's own line of a start (a FAILED node resets its starts file)
	for f in "$RB"/state/bh/node/*/starts; do [ -e "$f" ] || continue; [ "$(cat "$f")" = 0 ] || return 1; done
	return 0
}
t6ok "S23-AC-7: with bp claimed and the file not valid under bp no session starts (no harness call, no start line, no start used)" no_start
claim_free() { t6admits "$RB" bp; }
DL=$(($(date +%s) + 8))   # a tick claims bp for an instant, so wait for a moment when it is free
t6ok "T06-AC-14: the claim is released: bp admits another session again (MAX_SESSIONS=1)" dl claim_free
t6ok "S23-AC-7: the loop says it: a status line names the profile bp and the role's tier opus" test "$n1" -ge 1
t6quiet bh $(($(t6ticks bh) + 3))
once() { [ "$(tier_lines)" = "$n1" ] && [ "$n1" -ge 1 ] && [ "$n1" -le 3 ]; }
t6ok "S23-AC-7: one line per change: no more such lines in three more ticks (and at least one, at most one for each of the three nodes)" once
no_text() { ! grep -qE 'xhigh|ladder|TOKEN_FILE|BASE_URL|api-key|127\.0\.0\.1|"version"|AUTH=' "$STB/status.log" 2>/dev/null; }
t6ok "S23-AC-7: the status log carries no text of the policy file or the profile file" no_text
not_failed() { ! ls "$RB"/state/bh/node/*/FAILED >/dev/null 2>&1; }
t6ok "S23-AC-7: held, not failed: no node of bh has a FAILED file" not_failed
t6done
