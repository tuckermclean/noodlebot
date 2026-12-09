#!/bin/bash
# T06 slice S3 (T06-AC-14, with T06-AC-5): an S09 pickup run takes the capacity of a profile like a session. With SCHED_PROFILE or
# SCHED_PROFILES set the loop selects the run's profile through capacity.py (a priority selection: a soft hold does not refuse
# it; a cooldown, a hard-held profile, MAX_SESSIONS and the admission budget do) before it runs pickup.py, runs it under that
# profile, counts it as one running session and as spend exposure while it runs, and settles its cost at its end; with every
# profile refused no run starts (the item stays pending). Its start-queue, start-count and SCHED_MAX exemptions are unchanged.
# The world is S09's: a fake forge with one owner comment that no unit takes, and the pickup session's script (a `note` decision,
# a cost of 0.0123). The contract is in the header of loop-t06.test.sh; the fixture is testdata/lib/loop-t06.sh.
#   sh scheduler/loop-t06-pickup.test.sh   (make test; the runner runs *.test.sh with sh, this file with bash)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"

runs() { t6smalls "$1" /pickup/; }                       # runs <name>: the pickup runs the loop started (small-model calls in pickup/)
ge_runs() { [ "$(runs "$1")" -ge "$2" ]; }               # ge_runs <name> <n>
node_pid_alive() { kill -0 "$(cat "$1" 2>/dev/null)" 2>/dev/null; }

NOW=$(date +%s)
R5=$((NOW + 4 * 3600))   # the five-hour reset of every reading (four hours away)
RK=$(t6root k) RS=$(t6root s)
GP=$T06/g-pickup         # the gate of the pickup runs: a run's small-model call stays running until it exists
NEVER=$T06/never         # a gate nobody opens: a started node session stays running
# pk's loop selects from five profiles in this order; the first four are each refused for one reason, and pk is cooling at first.
t6profile pkcap MAX_SESSIONS=1                                                                         # a live session of another repository fills it
t6profile pkadm METERED=1 SPEND_LIMIT_USD=1.00 SPEND_RESERVE_USD=0.40 SPEND_UNKNOWN_USD=0.20           # 0.80 settled: no room for a 0.40 reserve
t6profile pkcool                                                                                       # a cooldown
t6profile pkhard                                                                                       # a balance hold (hard)
pk_set() { t6profile pk METERED=1 "SPEND_LIMIT_USD=$1" SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25 "MAX_SESSIONS=$2"; }   # pk_set <budget> <sessions>
pk_set 1.00 1
t6profile pks METERED=1 SPEND_LIMIT_USD=9.00 SPEND_RESERVE_USD=0.60 SPEND_UNKNOWN_USD=0.25   # room for N01's reservation and the run's

# pk: the world of the forge, one owner comment, the session's script for it
t6fk pk
t6pseed "$RK" pk
t6commentpk pk "an unplaceable owner comment for run pk" "$T06/pk.small" >/dev/null
t6reading "$RK" zu/node/S1 pk 0.5 "$R5" allowed 60     # pk is under a soft hold (projected past the limit): nothing else starts, a pickup run may
t6live "$RK" other/node/L1 pkcap
t6cap "$RK" select --profiles pkadm --claim "$RK/state/zz/node/Q1" >/dev/null 2>&1
t6cap "$RK" settle --profile pkadm --claim "$RK/state/zz/node/Q1" --basis reported --cost 0.80 2>/dev/null
t6cap "$RK" hold --profile pkcool --kind cooldown --until $((NOW + 7200)) 2>/dev/null
t6cap "$RK" hold --profile pkhard --kind balance 2>/dev/null
t6cap "$RK" hold --profile pk --kind cooldown --until $((NOW + 7200)) 2>/dev/null
t6loopfk "$RK" pk SCHED_PROFILES=pkcap,pkadm,pkcool,pkhard,pk SCHED_RAMP=1 USAGE_PROBE=0 FAKE_HARNESS_SMALL_SCRIPT="$T06/pk.small" \
	T06_HOLD_SMALL="$GP" T06_HOLD_START="$NEVER"
# slot: the open throttle starts N01, which takes the only SCHED_MAX slot; the pickup run is made all the same
t6fk slot
t6pseed "$RS" slot
t6commentpk slot "an unplaceable owner comment for run slot" "$T06/slot.small" >/dev/null
t6reading "$RS" zu/node/S1 pks 0.10 "$R5" allowed 60
t6loopfk "$RS" slot SCHED_PROFILE=pks SCHED_MAX=1 USAGE_PROBE=0 FAKE_HARNESS_SMALL_SCRIPT="$T06/slot.small" T06_HOLD_SMALL="$GP" T06_HOLD_START="$NEVER"
DL=$(($(date +%s) + 40))

echo "== T06-AC-14, T06-AC-5: a pickup run is refused by every refusal of capacity, and takes the first profile that can"
pending() { ls "$RK"/state/pk/pickup/pending/*.json >/dev/null 2>&1; }
pk_state() { echo "$RK/state/pk"; }
refused_then_lifted() {   # five ticks with an item pending and every profile refused: no run; pk's cooldown ends: a run starts, under pk
	hbwait "$(pk_state)" 5 && pending && [ "$(runs pk)" = 0 ] && t6cap "$RK" refresh --profile pk 2>/dev/null &&
		dl ge_runs pk 1 && { [ "$(t6prof pk /pickup/)" = pk ] || { echo "# the run was made under $(t6prof pk /pickup/)"; false; }; }
}
t6ok "T06-AC-14: with a MAX_SESSIONS, an admission budget, a cooldown and a hard hold on the first four profiles and pk cooling no run starts (five ticks, an item pending); with pk's cooldown over the run starts, under pk" refused_then_lifted
exposure() { t6num "$RK" pk reserved_usd 0.60 && t6num "$RK" pk exposure_usd 0.60; }
t6ok "T06-AC-14: while the run is going its reservation is spend exposure: pk's record holds 0.60 reserved, exposure 0.60" dl exposure
one_session() { ge_runs pk 1 && pk_set 9.00 1 && ! t6admits "$RK" pk && pk_set 9.00 9 && t6admits "$RK" pk; }
t6ok "T06-AC-14: the running pickup counts as one session: with MAX_SESSIONS=1 and a budget of 9.00 another is refused, with MAX_SESSIONS=9 admitted" one_session
spend_exposure() { ge_runs pk 1 && pk_set 1.00 9 && ! t6admits "$RK" pk && pk_set 9.00 9 && t6admits "$RK" pk; }
t6ok "T06-AC-14: the running pickup counts as spend exposure: with a budget of 1.00 another is refused (0.60 + 0.60), with 9.00 admitted" spend_exposure
# the start gap over: a claim with no session counts as pending for SCHED_START_GAP seconds only; a running pickup run is a live session
gap_over() { ( export SCHED_START_GAP=0; "$@" ); }
one_session_gap_over() { ge_runs pk 1 && pk_set 9.00 1 && ! gap_over t6admits "$RK" pk && pk_set 9.00 9 && gap_over t6admits "$RK" pk; }
t6ok "T06-AC-14: with the start gap over and the pickup run still running, MAX_SESSIONS=1 refuses another session, MAX_SESSIONS=9 admits one (pk)" one_session_gap_over

echo "== T06-AC-14: its start-queue, start-count and SCHED_MAX exemptions are unchanged"
no_turn() {   # with the start queue on (pk) the run took no turn, waits for none and started no unit
	ge_runs pk 1 && [ ! -e "$RK/state/starts.json" ] && ! grep -qi pickup "$(pk_state)/waiting.json" 2>/dev/null &&
		[ "$(t6starts pk)" = 0 ] && ! ls "$RK"/state/pk/node/N0*/starts >/dev/null 2>&1
}
t6ok "T06-AC-14: the pickup run takes no turn of the start queue, no start count and starts no unit (pk, SCHED_RAMP=1)" no_turn
slot_free() {   # N01 holds the one slot, running; the run was made all the same, under pks, and both are in pks's record
	dl ge_runs slot 1 && node_pid_alive "$RS/state/slot/node/N01/session.pid" && [ "$(t6starts slot)" = 1 ] &&
		[ "$(cat "$RS/state/slot/node/N01/starts" 2>/dev/null)" = 1 ] && [ "$(t6prof slot /pickup/)" = pks ] &&
		dl t6num "$RS" pks reserved_usd 1.20
}
t6ok "T06-AC-14: with SCHED_MAX=1 taken by N01 the pickup run starts all the same, under pks, and counts as no start; pks holds both reservations (slot)" slot_free
# the runs end
t6gate "$GP"

echo "== T06-AC-14: the run's cost is settled on its profile when it ends"
settled() { t6num "$RK" pk settled_usd 0.0123 && t6num "$RK" pk reserved_usd 0; }
t6ok "T06-AC-14: the run's result is settled on pk: settled 0.0123, nothing reserved (pk)" dl settled
t6done
