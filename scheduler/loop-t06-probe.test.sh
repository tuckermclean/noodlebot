#!/bin/bash
# T06 slice S3 (T06-AC-3, the probe; T06-AC-14, its start-queue, start-count and SCHED_MAX exemptions): under a soft hold whose
# newest reading is older than USAGE_PROBE_AGE, one loop starts one small-model probe session through the harness's small start;
# its usage events refresh the reading, which can release the hold; at most one probe starts per USAGE_PROBE_EVERY across the
# machine (the loops of one runtime root); a failed probe keeps the hold, says so once and leaves the age; no probe without a
# soft hold or with USAGE_PROBE=0. What else keeps a probe from starting (a rejected window, a hard-held or cooling profile, an
# unreadable credential, MAX_SESSIONS, the admission budget) is in loop-t06-held.test.sh, and a probe's capacity (a running
# session, spend exposure) in loop-t06-spend.test.sh. The contract is in the header of loop-t06.test.sh; the fixture is
# testdata/lib/loop-t06.sh. A case of "no probe" is checked beside a loop of the same world that does probe, so that a loop with
# no probe step at all cannot pass it. (A reading's observation never moves back: usage.json and the capacity record keep the
# latest one, so a reading is made old when it is written, never by touching its log later.)
#   sh scheduler/loop-t06-probe.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

probes() { t6smalls "$1" /probe/; }                      # probes <name>: the probes the loop started (small-model calls in probe/)
ge_probes() { [ "$(probes "$1")" -ge "$2" ]; }           # ge_probes <name> <n>
probes_is() { [ "$(probes "$1")" = "$2" ]; }             # probes_is <name> <n>
in_all() { echo $(($(probes pfa) + $(probes pfb))); }    # the probes of the two loops that share a root
others_probed() { ge_probes pr 1 && [ "$(in_all)" -ge 1 ]; }   # the control of every "no probe": the loops of this world that are held do probe
nrel=0   # the ticks pr had made when its hold was released
node_pid_alive() { kill -0 "$(cat "$1" 2>/dev/null)" 2>/dev/null; }

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of every reading (four hours away)
STALE=$((NOW - 3600))    # the observation of the readings an hour old (USAGE_PROBE_AGE is 900 s)
RP=$(t6root p) RY=$(t6root y) RF=$(t6root f) RM=$(t6root m) RH=$(t6root h) RO=$(t6root o) RL=$(t6root l)
HOLD=$T06/never          # a gate nobody opens: a started session stays running
# The probe of pr reads 10% (below the projection's limit): its events release the hold.
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-probe"}'
	t6usage 0.10 "$R5" allowed
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"ok","cost":0.0123,"turns":1,"limit":false,"cost_basis":"reported"}'
} >"$T06/s-refresh.events"
# The anthropic profile at 95% of its five-hour window is projected past the 90% limit: a soft hold. pr, pfa, pfb, ust: the
# reading an hour old. yng: the same hold, the reading ten minutes old. old: a low reading, an hour old (no hold). prm: no reading
# yet (its hold comes later).
t6reading "$RP" zu/node/S1 - 0.95 "$R5" allowed 3600
t6reading "$RY" zu/node/S1 - 0.95 "$R5" allowed 600
t6reading "$RF" zu/node/S1 - 0.95 "$R5" allowed 3600
t6reading "$RH" zu/node/S1 - 0.95 "$R5" allowed 3600
t6reading "$RO" zu/node/S1 - 0.10 "$R5" allowed 3600
# lst: a list of two profiles, both at 95% with a reading an hour old; the first is cooling, so the second is the one to probe.
t6profile lsa
t6profile lsb
t6reading "$RL" zu/node/S1 lsa 0.95 "$R5" allowed 3600
t6reading "$RL" zu/node/S2 lsb 0.95 "$R5" allowed 3600
t6cap "$RL" hold --profile lsa --kind cooldown --until $((NOW + 7200)) 2>/dev/null

t6loop "$RP" pr FAKE_HARNESS_SMALL_SCRIPT="$T06/s-refresh.events" SCHED_MAX=1 T06_HOLD_START="$HOLD"
t6loop "$RY" yng
t6loop "$RF" pfa FAKE_HARNESS_SMALL_RC=1 SCHED_RAMP=1
t6loop "$RF" pfb FAKE_HARNESS_SMALL_RC=1
t6loop "$RM" prm FAKE_HARNESS_SMALL_RC=1 SCHED_MAX=1 USAGE_PROBE_AGE=4 USAGE_PROBE_EVERY=2 T06_HOLD_START="$HOLD"
t6loop "$RH" ust USAGE_PROBE=0
t6loop "$RO" old SCHED_MAX=1 T06_HOLD_START="$HOLD"
t6loop "$RL" lst SCHED_PROFILES=lsa,lsb
DL=$(($(date +%s) + 40))
# prm: N01 starts under the open throttle and takes the only SCHED_MAX slot; then a soft hold appears with a new reading (made by
# a helper, so that the checks of this file do not delay it). With USAGE_PROBE_AGE=4 the first probe starts when the reading is
# more than four seconds old, not before.
prm_n01() { [ "$(t6starts prm N01)" = 1 ]; }
mtime() { python3 -I -c 'import os, sys; print(int(os.stat(sys.argv[1]).st_mtime))' "$1"; }
( wait_until 35 prm_n01 && t6reading "$RM" zu/node/S1 - 0.95 "$R5" allowed 0 && mtime "$RM/state/zu/node/S1/session.jsonl" >"$T06/prm.obs" ) &
pids+=($!)

echo "== T06-AC-3: a soft hold with a reading older than USAGE_PROBE_AGE starts one probe, whose events refresh the reading"
t6ok "T06-AC-3: a soft hold with a reading an hour old (over the default 900 s) starts a probe (pr)" dl ge_probes pr 1
prompt_ok() {   # a probe was started with the first line of scheduler/usage-probe.md, in the loop's own probe folder
	local f=$src/usage-probe.md l
	[ -s "$f" ] || return 1
	l=$(head -n 1 "$f")
	[ -n "$l" ] && grep -E "^small $RP/state/pr/probe/[^ ]+ " "$T06/pr.log" 2>/dev/null | grep -qF -- "$l"
}
t6ok "T06-AC-3: the probe is a small-model start with the prompt scheduler/usage-probe.md, in state/pr/probe/<stamp>/" dl prompt_ok
under_lsb() {   # every probe of lst ran under lsb, the profile that can be probed, and there was one
	dl ge_probes lst 1 && [ "$(grep -cE ' small [^ ]*/probe/[^ ]* lsb$' "$T06/lst.calls" 2>/dev/null)" = "$(probes lst)" ]
}
t6ok "T06-AC-3: with SCHED_PROFILES=lsa,lsb, lsa cooling and both under a soft hold with a stale reading, the probe runs under lsb (lst)" under_lsb
released_and_started() {   # the refreshed reading (observed now) released the hold, and the node starts
	local st
	st=$(t6st "$RP" pr)
	t6logq "$st" 'throttle released' && t6logq "$st" 'started N01 ' && t6fresh "$RP" five_hour 60 && nrel=$(t6ticks pr)
}
t6ok "T06-AC-3: the probe's usage events refresh the reading: usage.json's observation is new, the hold releases and N01 starts (pr)" dl released_and_started

echo "== T06-AC-3: at most one probe per USAGE_PROBE_EVERY across the machine; a failed probe keeps the hold, says so once, leaves the age"
one_in_all() { t6quiet pfa 3 && t6quiet pfb 3 && [ "$(in_all)" = 1 ]; }
t6ok "T06-AC-3: two loops of one root under the same stale hold start one probe in all, in three ticks each (pfa, pfb)" one_in_all
fail_lines() { echo $(($(t6logn "$(t6st "$RF" pfa)" '[Pp]robe.*[Ff]ail|[Ff]ail.*[Pp]robe') + $(t6logn "$(t6st "$RF" pfb)" '[Pp]robe.*[Ff]ail|[Ff]ail.*[Pp]robe'))); }
said_once() { [ "$(in_all)" = 1 ] && [ "$(fail_lines)" = 1 ]; }
t6ok "T06-AC-3: the failed probe is said once: one status line with the words probe and fail in the two loops (in three ticks)" said_once
kept_hold() {
	[ "$(in_all)" -ge 1 ] && t6logq "$(t6st "$RF" pfa)" 'throttle engaged' && t6logq "$(t6st "$RF" pfb)" 'throttle engaged' &&
		! t6logq "$(t6st "$RF" pfa)" 'throttle released' && ! t6logq "$(t6st "$RF" pfb)" 'throttle released'
}
t6ok "T06-AC-3: the failed probe keeps the hold: both loops engaged it, neither released it (pfa, pfb)" kept_hold
kept_age() { [ "$(in_all)" -ge 1 ] && t6obs "$RF" five_hour "$STALE"; }
t6ok "T06-AC-3: the failed probe leaves the age: usage.json's observation is still the stale reading's (pfa, pfb)" kept_age

echo "== T06-AC-3: USAGE_PROBE_AGE and USAGE_PROBE_EVERY are the settings; no probe for a young reading, without a soft hold, or with USAGE_PROBE=0"
age_setting() {
	local obs first
	dl ge_probes prm 1 || return 1
	obs=$(cat "$T06/prm.obs" 2>/dev/null) && first=$(t6first prm /probe/) || return 1
	awk -v f="$first" -v o="$obs" 'BEGIN { exit !(f - o >= 3.7) }'
}
t6ok "T06-AC-3: with USAGE_PROBE_AGE=4 the first probe starts when the new reading is more than four seconds old, not before (prm)" age_setting
spaced() { dl ge_probes prm 2 && awk -v g="$(t6spacing prm /probe/)" 'BEGIN { exit !(g + 0 >= 1.8) }'; }
t6ok "T06-AC-3: with USAGE_PROBE_EVERY=2 the probes come at least two seconds apart, and again after them (prm, two or more)" spaced
young() { t6quiet yng 3 && t6logq "$(t6st "$RY" yng)" 'throttle engaged' && probes_is yng 0 && others_probed; }
t6ok "T06-AC-3: a reading ten minutes old (under the default 900 s) starts no probe under the same hold (yng, with pr, pfa and pfb as the control)" young
open_throttle() { t6quiet old 3 && [ "$(t6starts old)" -ge 1 ] && probes_is old 0 && others_probed; }
t6ok "T06-AC-3: no probe without a soft hold: a reading an hour old that holds nothing starts nodes and no probe (old)" open_throttle
off_with_control() { t6quiet ust 3 && t6logq "$(t6st "$RH" ust)" 'throttle engaged' && probes_is ust 0 && others_probed; }
t6ok "T06-AC-3: USAGE_PROBE=0 starts none in the world where the same hold starts one (ust, with pr, pfa and pfb as the control)" off_with_control

echo "== T06-AC-14: a probe takes no start, no queue turn and no SCHED_MAX slot"
slot_free() {   # N01 keeps the one slot, running; the probes were made all the same, and no node start was counted for them
	node_pid_alive "$RM/state/prm/node/N01/session.pid" && [ "$(probes prm)" -ge 1 ] && [ "$(t6starts prm)" = 1 ] &&
		[ "$(cat "$RM/state/prm/node/N01/starts" 2>/dev/null)" = 1 ]
}
t6ok "T06-AC-14: with SCHED_MAX=1 taken by N01 a probe starts all the same and counts as no start (prm: one node start, N01 still running)" slot_free
no_turn() {   # the start queue is on in pfa: the probe took no turn (no start record of turn.py), waits for none, no unit started
	[ "$(in_all)" -ge 1 ] && [ ! -e "$RF/state/starts.json" ] && ! grep -qi probe "$(t6st "$RF" pfa)/waiting.json" 2>/dev/null &&
		[ "$(t6starts pfa)" = 0 ] && [ "$(t6starts pfb)" = 0 ] && ! ls "$RF"/state/pf?/node/*/starts >/dev/null 2>&1
}
t6ok "T06-AC-14: with the start queue on (pfa) the probe takes no turn: no start record, nothing waiting for it, no start count" no_turn
no_second() { t6quiet pr $((nrel + 3)) && probes_is pr 1; }
t6ok "T06-AC-3: after the refresh no second probe starts in the three ticks that follow (pr: one probe in all)" no_second
t6done
