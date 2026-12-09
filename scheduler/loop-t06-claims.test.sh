#!/bin/bash
# T06 slice S3, review findings (T06-AC-5, T06-AC-10, T06-AC-14; Changes 2, 10 and 13 of the node): the loop treats a probe's
# claim "like a session" and settles a session's whole log.
#  - A probe whose log has a start and no result (it started and was cut off, or died) is charged SPEND_UNKNOWN_USD as unknown and
#    keeps its reservation as exposure: it is not released to zero, as only a start that never ran is (T06-AC-10, T06-AC-14).
#  - A running probe counts as one running session for as long as it runs, not only for SCHED_START_GAP seconds after its claim
#    (T06-AC-14: "count as one running session"): with the gap over, MAX_SESSIONS=1 still refuses another.
#  - A session whose log holds several attempts (a limit-idle session resumed appends to the same log) settles the cost of each of
#    them: the total of its results, not the last one's (T06-AC-5: "settles its actual cost").
# The contract is in the header of loop-t06.test.sh; the fixture is testdata/lib/loop-t06.sh. Other probe and pickup cases are in
# loop-t06-spend.test.sh, loop-t06-probe.test.sh and loop-t06-pickup.test.sh.
#   sh scheduler/loop-t06-claims.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

probes() { t6smalls "$1" /probe/; }
ge_probes() { [ "$(probes "$1")" -ge "$2" ]; }

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of the probes' readings (four hours away)
RU=$(t6root u) RH=$(t6root h) RA=$(t6root a)
GP=$T06/g-probe          # the gate of hold's probe: its small-model call stays running until the file exists
# unk: the profile of the probe that starts and has no result; hld: the profile of the probe that is held running (one session at most)
t6profile unk METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile hld METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25 MAX_SESSIONS=1
t6profile att METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
hld_set() { t6profile hld METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25 "MAX_SESSIONS=$1"; }   # hld_set <sessions>
t6reading "$RU" zu/node/S1 unk 0.95 "$R5" allowed 3600   # a soft hold with a stale reading: a probe is due
t6reading "$RH" zu/node/S1 hld 0.95 "$R5" allowed 3600
printf '%s\n' '{"t":null,"type":"start","session":"sess-t06"}' >"$T06/s-nores.events"   # a session that ends with no result
# a session resumed after a limit: two attempts in one log, each with a result of its own (0.30 and 0.40)
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-t06"}'
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"done","cost":0.30,"turns":1,"limit":false,"cost_basis":"reported"}'
	printf '%s\n' '{"t":null,"type":"start","session":"sess-t06"}'
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"done","cost":0.40,"turns":1,"limit":false,"cost_basis":"reported"}'
} >"$T06/s-attempts.events"

t6loop "$RU" noresprobe SCHED_PROFILE=unk FAKE_HARNESS_SMALL_SCRIPT="$T06/s-nores.events"
t6loop "$RH" hold SCHED_PROFILE=hld T06_HOLD_SMALL="$GP"
t6loop "$RA" attempts SCHED_PROFILE=att USAGE_PROBE=0 FAKE_HARNESS_SCRIPT="$T06/s-attempts.events"
DL=$(($(date +%s) + 25))

exposure_at_least() {   # the profile's exposure is at least $3
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]["exposure_usd"]
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(v, (int, float)) and v >= float(sys.argv[3]) - 1e-6 else 1)' "$1/state/capacities.json" "$2" "$3"
}

echo "== T06-AC-10, T06-AC-14: a probe that started and has no result is charged as unknown, not released to zero"
nores_probe() { ge_probes noresprobe 1 && t6num "$RU" unk unknown_usd 0.25 && t6num "$RU" unk settled_usd 0 && exposure_at_least "$RU" unk 0.25; }
t6ok "T06-AC-14: a probe whose log has a start and no result is charged 0.25 as unknown, nothing settled, the exposure not below the charge (noresprobe)" dl nores_probe

echo "== T06-AC-14: a running probe counts as one running session after the start gap is over"
held_probe() { ge_probes hold 1 && [ "$(t6prof hold /probe/)" = hld ]; }
t6ok "T06-AC-14: the probe starts under hld and is still running (its call is held)" dl held_probe
# the gap is over: a claim with no session counts as pending for SCHED_START_GAP seconds only; a running probe is a live session
gap_over() { ( export SCHED_START_GAP=0; "$@" ); }
refused_while_running() { held_probe && ! gap_over t6admits "$RH" hld && hld_set 9 && gap_over t6admits "$RH" hld; }
t6ok "T06-AC-14: with the start gap over and the probe still running, MAX_SESSIONS=1 refuses another session, MAX_SESSIONS=9 admits one (hold)" refused_while_running
t6gate "$GP"

echo "== T06-AC-5: a session's whole log is settled, every attempt's cost"
every_attempt() {   # each session ended settles 0.30 + 0.40: the record's settled total is a positive multiple of 0.70
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"]["att"]["settled_usd"]
except Exception:
    sys.exit(1)
k = v / 0.70
sys.exit(0 if isinstance(v, (int, float)) and v > 0 and abs(k - round(k)) < 1e-6 else 1)' "$RA/state/capacities.json"
}
t6ok "T06-AC-5: a session whose log holds two attempts (results of 0.30 and 0.40) settles 0.70, a multiple of it for each session ended (attempts)" dl every_attempt
t6done
