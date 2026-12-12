#!/bin/bash
# S41 slice 1: a scope-held unit's streak across a tick that skips its gate (S41-AC-1). Part of the end-to-end
# test of scheduler/loop.sh (fixture: testdata/lib/loop-s20.sh).
#
# SCHED_SCOPE_ISSUES=319 over a two-node graph: the in-scope node I04 (Resolves #319) starts; the out-of-scope
# node O03 (Resolves #318) is held; the bot's out-of-scope spec PR #21 (spec/triage-318-upd, CONFLICTING) is
# held. One status line per held unit. A tick does not consult the update's gate while the triage slot is taken
# (issue/999/paused makes the tick see a triaging unit, and a spec PR update waits for that slot), so the held
# PR's streak must survive that tick: consulted again, it says no second line. A distinct held unit keeps its own
# single line (per-unit independence). Then PR #21 no longer needs an update, so no gate consults it and the hold
# is over; a later CONFLICTING read is a new streak and says a new line.
#
# A condition waits for the thing it checks (wait_until, s20ticks); the "did not happen" checks run after later
# ticks, not after a fixed sleep. All checks that must happen share one deadline, DL.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
# A direct run inherits the session's role-dispatch settings; the fixture's runs use no profiles.
unset SCHED_PROFILES
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

s20new s41
s20repo s41 "O03:318" "spec/triage-318-upd"
s20pr s41 21 spec/triage-318-upd CONFLICTING
M=$(s20state s41)
mkdir -p "$M/node/O03" "$M/issue/999"
echo kept >"$M/node/O03/kept"

# s41mg <mergeable>: PR #21's mergeable field, the whole file replaced so the loop never reads half of it.
s41mg() {
	python3 -I -c '
import json, os, sys
f, mg = sys.argv[1], sys.argv[2]
prs = json.load(open(f))
for p in prs:
	if p["number"] == 21:
		p["mergeable"] = mg
json.dump(prs, open(f + ".tmp", "w"))
os.replace(f + ".tmp", f)' "$S20/s41/forge/prs.json" "$1"
}
held21() { [ "$(s20heldn s41 'PR #21([^0-9]|$)')" = "$1" ]; }
held03() { [ "$(s20heldn s41 'O03([^0-9]|$)')" = "$1" ]; }

s20loop s41 SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0

DL=$(($(date +%s) + 60))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

ck "S41-AC-1: the held out-of-scope spec PR #21 says its held line once" dl held21 1
ck "S41-AC-1: the held out-of-scope node O03 says its own held line once" dl held03 1

# A tick that skips the update's gate: the triage slot is taken (a paused unit holds it as a running one does).
# The marker is written before s20ticks takes the heartbeat it waits past, so the next tick sees it.
: >"$M/issue/999/paused"
ck "S41 (harness): the loop ticked with the triage slot taken (PR #21's gate unconsulted)" s20ticks 2 s41
rm -f "$M/issue/999/paused"
ck "S41 (harness): the loop ticked again with the slot free (PR #21's gate consulted again)" s20ticks 2 s41

ck "S41-AC-1: a held PR consulted again after a skipped tick keeps exactly one held line" \
	test "$(s20heldn s41 'PR #21([^0-9]|$)')" = 1
ck "S41-AC-1: the other held unit keeps its own single line (per-unit independence)" \
	test "$(s20heldn s41 'O03([^0-9]|$)')" = 1

# The hold ends: PR #21 no longer needs an update, so no gate consults it; a later hold is a new streak, a new line.
base=$(s20heldn s41 'PR #21([^0-9]|$)')
s41mg MERGEABLE
ck "S41 (harness): the loop ticked while PR #21 needed no update" s20ticks 2 s41
ck "S41-AC-1: while the hold is over, no held line is repeated" \
	test "$(s20heldn s41 'PR #21([^0-9]|$)')" = "$base"
s41mg CONFLICTING
ck "S41-AC-1: a new hold after the old one ended says a new line" dl held21 $((base + 1))

loop_end
