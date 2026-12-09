#!/bin/bash
# T06 slice S3 (T06-AC-5, the loop's part; T06-AC-10, T06-AC-11 and T06-AC-14 in the loop): the admission budget and a session's
# spend as the loop records them in the capacity record, with the fake harness.
#  - A start under a metered profile reserves SPEND_RESERVE_USD; at the admission budget no session is admitted, so no new API call
#    starts, while a session already running is not cut off and settles its actual cost (above its reservation) at its result.
#  - The loop settles every session it ends on its profile: a result's reported cost is settled; an unknown cost basis is charged
#    SPEND_UNKNOWN_USD as unknown (the numeric cost does not settle it); a session with no result is charged unknown and keeps
#    its reservation as exposure.
#  - A probe counts as one running session (MAX_SESSIONS) and as spend exposure while it runs, and settles its cost at its end.
# What a probe's refusals are is in loop-t06-held.test.sh; an S09 pickup run's capacity in loop-t06-pickup.test.sh. The contract is
# in the header of loop-t06.test.sh; the fixture is testdata/lib/loop-t06.sh.
#   sh scheduler/loop-t06-spend.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

probes() { t6smalls "$1" /probe/; }
ge_probes() { [ "$(probes "$1")" -ge "$2" ]; }
ge_starts() { [ "$(t6starts "$1")" -ge "$2" ]; }
node_pid_alive() { kill -0 "$(cat "$1" 2>/dev/null)" 2>/dev/null; }

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of the probe's reading (four hours away)
RS=$(t6root s) RR=$(t6root r) RN=$(t6root n) RQ=$(t6root q)
G=$T06/g-nodes           # the gate of spend's node sessions: a started session stays running until it exists (free's and lost's end at once)
GP=$T06/g-probe          # the gate of the probe: the probe's small-model call stays running until it exists
# budg: a budget of 1.00 and a reserve of 0.60: one session fits, two do not. roomy and lost: room for every session.
t6profile budg METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile roomy METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
t6profile lost METERED=1 SPEND_LIMIT_USD=50.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25
# ppr: the probe's profile, with one session at most and the same budget as budg
ppr_set() { t6profile ppr METERED=1 "SPEND_LIMIT_USD=$1" SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25 "MAX_SESSIONS=$2"; }   # ppr_set <budget> <sessions>
ppr_set 1.00 1
t6reading "$RQ" zu/node/S1 ppr 0.95 "$R5" allowed 3600   # a soft hold with a stale reading: a probe is due
t6result "$T06/s-unknown.events" 0.90 unknown            # a result whose cost basis is unknown (its numeric cost is no authority)
printf '%s\n' '{"t":null,"type":"start","session":"sess-t06"}' >"$T06/s-nores.events"   # a session that ends with no result

t6loop "$RS" spend SCHED_PROFILE=budg USAGE_PROBE=0 T06_HOLD_START="$G"
t6loop "$RR" free SCHED_PROFILE=roomy USAGE_PROBE=0 FAKE_HARNESS_SCRIPT="$T06/s-unknown.events"
t6loop "$RN" nores SCHED_PROFILE=lost USAGE_PROBE=0 FAKE_HARNESS_SCRIPT="$T06/s-nores.events"
t6loop "$RQ" prprobe SCHED_PROFILE=ppr T06_HOLD_SMALL="$GP"
DL=$(($(date +%s) + 40))

echo "== T06-AC-5, T06-AC-10: at the admission budget no session is admitted, and a running session is not cut off"
reserved() { ge_starts spend 1 && t6num "$RS" budg reserved_usd 0.60 && t6num "$RS" budg exposure_usd 0.60; }
t6ok "T06-AC-10: the loop's start reserves the profile's SPEND_RESERVE_USD: N01 starts and the record holds 0.60 reserved, exposure 0.60 (spend)" dl reserved
free_started() { ge_starts free 3 && ge_starts nores 3; }
no_more() { t6quiet spend 3 && dl free_started && [ "$(t6starts spend)" = 1 ] && ! t6admits "$RS" budg; }
t6ok "T06-AC-5: the budget of 1.00 holds N02 and N03 back (exposure 0.60 plus a 0.60 reserve): one start, while the room of free and lost starts three (spend)" no_more
not_cut_off() { node_pid_alive "$RS/state/spend/node/N01/session.pid" && ! t6admits "$RS" budg && [ "$(t6starts spend)" = 1 ]; }
t6ok "T06-AC-5: at the budget the running session is not cut off: N01 keeps running (spend)" not_cut_off

echo "== T06-AC-14: a probe counts as one running session and as spend exposure while it runs"
probe_runs() { ge_probes prprobe 1 && [ "$(t6prof prprobe /probe/)" = ppr ]; }
t6ok "T06-AC-14: under a soft hold with a stale reading the probe starts under ppr and is still running (its call is held)" dl probe_runs
probe_exposure() { t6num "$RQ" ppr reserved_usd 0.60 && t6num "$RQ" ppr exposure_usd 0.60; }
t6ok "T06-AC-14: while it runs the probe's reservation is spend exposure: reserved 0.60, exposure 0.60 (prprobe)" dl probe_exposure
# the same profile with one setting changed at a time, asked of capacity.py as the loop asks it (a priority selection; claimed and released)
one_session() { probe_runs && ppr_set 9.00 1 && ! t6admits "$RQ" ppr && ppr_set 9.00 9 && t6admits "$RQ" ppr; }
t6ok "T06-AC-14: the running probe counts as one session: with MAX_SESSIONS=1 and a budget of 9.00 another is refused, with MAX_SESSIONS=9 admitted" one_session
exposure() { probe_runs && ppr_set 1.00 9 && ! t6admits "$RQ" ppr && ppr_set 9.00 9 && t6admits "$RQ" ppr; }
t6ok "T06-AC-14: the running probe counts as spend exposure: with a budget of 1.00 another is refused (0.60 + 0.60), with 9.00 admitted" exposure

# the node sessions end, and the probe's call returns
t6gate "$G"
t6gate "$GP"

echo "== T06-AC-5, T06-AC-10: a result's actual cost is settled, above the reservation, and the budget stays used"
settled() { t6num "$RS" budg settled_usd 0.90 && t6num "$RS" budg reserved_usd 0; }
t6ok "T06-AC-5: N01 ends and settles its actual cost, 0.90 (above its 0.60 reservation): settled 0.90, reserved 0 (spend)" dl settled
after_settle() { local n; n=$(t6ticks spend); t6quiet spend $((n + 2)) && dl ge_starts free 4 && [ "$(t6starts spend)" = 1 ] && ! t6admits "$RS" budg; }
t6ok "T06-AC-5: with 0.90 settled no session is admitted (0.90 + 0.60 > 1.00): the node that may start again does not (one start, spend), while free's restarts do" after_settle
echo "== T06-AC-10, T06-AC-11: an unknown cost basis and a missing result are charged as unknown"
unknown_basis() { t6num "$RR" roomy unknown_usd 1.50 && t6num "$RR" roomy settled_usd 0; }
t6ok "T06-AC-11: six sessions end with cost_basis unknown and a numeric cost: 1.50 charged as unknown (6 x 0.25), nothing settled (free)" dl unknown_basis
exposure_at_least() {   # the profile's exposure is at least $3
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"][sys.argv[2]]["exposure_usd"]
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(v, (int, float)) and v >= float(sys.argv[3]) - 1e-6 else 1)' "$1/state/capacities.json" "$2" "$3"
}
no_result() { t6num "$RN" lost unknown_usd 1.50 && t6num "$RN" lost settled_usd 0 && exposure_at_least "$RN" lost 1.50; }
t6ok "T06-AC-10: six sessions end with no result: each charged 0.25 as unknown (1.50), none settled as zero, the exposure not below the charge (lost)" dl no_result
echo "== T06-AC-14: the probe settles its cost when it ends"
probe_settled() { t6num "$RQ" ppr settled_usd 0.0123 && t6num "$RQ" ppr reserved_usd 0; }
t6ok "T06-AC-14: the probe's result is settled on its profile: settled 0.0123, nothing reserved (prprobe)" dl probe_settled
t6done
