#!/bin/bash
# S20 slice 2, follow-up: the start queue and the gate's failure and timing cases (S20-AC-3, S20-AC-11). Part of the
# end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-s20.sh).
#
#   slot, max  with the scope set and SCHED_RAMP=1 the in-scope units take their usual path: a spec-PR update does not
#              run beside a triage (one slot), and no more than SCHED_MAX sessions run. Sessions stay alive.
#   flaky      a scope decision that fails holds the unit only while it fails: a fresh node and a limit-idle node whose
#              first two decisions fail are started and resumed later, with origin/main and the state unchanged.
#   release    a RELEASE on a node that the fetch of the tick that finds it takes out of scope is left in place.
#   idle       an out-of-scope limit-idle triage that issues.json does not list as labelled (its label swapped, or not
#              listed at all) gets one held line over several ticks.
#   ours, theirs spec PRs on branches naming no issue (a node waits on each) and the adoption's PRs: their updates and
#              feedback start when the nodes' and the adoption's issues are listed, and are held when not. In ours a held
#              PR also starts once a listed node is recorded as waiting on it.
#   prs        the same two kinds as limit-idle sessions: resumed when listed; a spec PR of an unlisted node left alone.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

for t in slot max flaky release idle; do s20new "$t"; done

# slot: a triage of #319, a CONFLICTING spec PR of #319 and a ready node, all in scope
s20repo slot "I04:319" "spec/triage-319-upd"
s20issue slot 319 noodlebot
s20pr slot 41 spec/triage-319-upd CONFLICTING
s20stay slot

# max: four ready nodes in scope, SCHED_MAX=2
s20repo max "I04:319 I05:319 I06:319 I08:319"
s20stay max

# flaky: a fresh node and a limit-idle node, both in scope
s20repo flaky "I04:319 I07:319"
F=$(s20state flaky)
s20flaky flaky 2 I04 I07
ck "S20 (harness): flaky: the in-scope node I07 session is idle by the usage limit" s20idle flaky node I07

# release: both nodes resolve #319; on `moved`, X01 resolves #318. The throttle holds, so only a RELEASE starts one.
s20repo release "X01:319 X02:319"
RL=$(s20state release)
W=$S20/release/work
git -C "$W" checkout -q -b moved
sed -i 's/^\*\*Resolves:\*\* #319$/**Resolves:** #318/' "$W/nodes/X01-u-X01.md"
git -C "$W" -c user.name=t -c user.email=t@t commit -q -a -m "X01 resolves another issue"
git -C "$W" checkout -q main
s20hardhold release
s20move_between_ticks release X01 X02

# idle: two out-of-scope triage sessions idle by the limit, under the hold; #318's label was swapped, #317 is not listed
s20repo idle ""
s20issue idle 318 noodlebot-triaged
s20hardhold idle
ID=$(s20state idle)
for n in 317 318; do
	mkdir -p "$ID/issue/$n"; echo kept >"$ID/issue/$n/kept"
	ck "S20 (harness): idle: the triage #$n session is idle by the usage limit" s20idle idle issue "$n"
done
pid317=$(cat "$ID/issue/317/session.pid") pid318=$(cat "$ID/issue/318/session.pid")

# ours, theirs: I09 and I10 wait on #51 and #53 (branches naming no issue); #52 and #54 are the adoption's (issue 322).
# #51, #52 need an update, #53, #54 have feedback. #57 needs an update and has no waiting node yet.
for t in ours theirs; do
	s20new "$t"
	s20repo "$t" "I09:319 I10:319 I12:319" "spec/misc spec/adopt spec/other spec/adopt-plan spec/late"
	s20waitpr "$t" I09 51; s20waitpr "$t" I10 53; s20adoptissue "$t" 322
	s20pr "$t" 51 spec/misc CONFLICTING; s20pr "$t" 52 spec/adopt CONFLICTING
	s20pr "$t" 53 spec/other MERGEABLE; s20pr "$t" 54 spec/adopt-plan MERGEABLE
	s20prfeedback "$t" 53 spec/other; s20prfeedback "$t" 54 spec/adopt-plan
done
s20pr ours 57 spec/late CONFLICTING
# prs: limit-idle update sessions: #55 (I11 waits on it, listed), #56 (the adoption's, listed), #58 (I13, unlisted)
s20new prs
s20repo prs "I11:319 I13:318" "spec/idle spec/adopt-idle spec/unlisted"
s20waitpr prs I11 55; s20waitpr prs I13 58; s20adoptissue prs 322
s20pr prs 55 spec/idle MERGEABLE; s20pr prs 56 spec/adopt-idle MERGEABLE; s20pr prs 58 spec/unlisted MERGEABLE
for n in 55:triage 56:adopt 58:triage; do
	ck "S20 (harness): prs: the update session of PR #${n%:*} is idle by the usage limit" s20idlepr prs "${n%:*}" "${n#*:}"
done
pid58=$(cat "$(s20state prs)/pr/58/session.pid")
s20loop ours "SCHED_SCOPE_ISSUES=319 322" SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop theirs SCHED_SCOPE_ISSUES=318 SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop prs "SCHED_SCOPE_ISSUES=319 322" SCHED_RAMP=0 SCHED_THROTTLE=0

# slot and max: a longer tick than the others, so that turn.py counts the loop as live (three ticks) through a slow tick
s20loop slot SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0 SCHED_TICK=3
s20loop max SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0 SCHED_MAX=2 SCHED_TICK=3
s20loop flaky SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0 S20_FAIL_DIR="$S20/flaky/scopefail"
s20loop release SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0
s20loop idle SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1

# One deadline for the things that must happen: a missing subject fails each later check at once.
DL=$(($(date +%s) + 40))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

ticking() { local t; for t in slot max flaky release idle; do [ -s "$(s20state "$t")/heartbeat" ] || return 1; done; }
ck "S20 (harness): all five runs' loops started and ticked" dl ticking
# the release is armed only after the loop has ticked with X01 in scope
ck "S20 (harness): release: the loop ticked before the change" s20ticks 2 release
: >"$S20/release/arm"

ck "S20-AC-3: slot: the in-scope triage #319 starts" dl s20started slot '/fake:triage 319$'
ck "S20-AC-3: slot: the in-scope node I04 starts on a later turn" dl s20started slot '/fake:node I04$'
two() { [ "$(s20nstartlines max)" -ge 2 ]; }
ck "S20-AC-3: max: two in-scope nodes start" dl two
ck "S20-AC-3: flaky: the in-scope node I04 whose first two scope decisions failed starts on a later tick" \
	dl s20started flaky '/fake:node I04$'
ck "S20-AC-11: flaky: the limit-idle in-scope node I07 whose first two scope decisions failed is resumed on a later tick" \
	dl s20resumed flaky "$F/node/I07"
ck "S20 (harness): flaky: a scope decision of each of the two units did fail" \
	test -s "$S20/flaky/scopefail/I04.failed" -a -s "$S20/flaky/scopefail/I07.failed"
ck "S20 (harness): release: origin's main moved and both RELEASE markers were written between two ticks" \
	dl test -e "$S20/release/arm.done"
ck "S20 (harness): release: the release of the still in-scope node X02 starts it" dl s20started release '/fake:node X02$'

# the "did not happen" checks: after three more ticks
ck "S20 (harness): the runs ticked three more times" s20ticks 3 slot max release idle

ck "S20-AC-3: slot: the triage session is still running (the check below is about running beside it)" \
	kill -0 "$(cat "$(s20state slot)/issue/319/session.pid" 2>/dev/null || echo 999999999)"
ck "S20-AC-3: slot: with the scope set, the spec-PR update does not run beside the triage (they share one slot)" \
	test "$(s20nstarts slot '/fake:triage --update 41$')" = 0
ck "S20-AC-3: max: with the scope set, no more than SCHED_MAX (2) sessions are started" test "$(s20nstartlines max)" = 2

ck "S20-AC-3: release: the node X01, taken out of scope by the tick's fetch, does not start" \
	test "$(s20nstarts release '/fake:node X01$')" = 0
ck "S20-AC-3: release: its RELEASE marker is left in place (not consumed on the old decision and lost)" \
	test -e "$RL/node/X01/RELEASE"

ck "S20-AC-11: idle: the out-of-scope triage #318 (label swapped) is not resumed and its session is untouched" \
	s20untouched idle '318$' '#318' "$ID/issue/318" "$pid318"
ck "S20-AC-11: idle: the out-of-scope triage #317 (not listed) is not resumed and its session is untouched" \
	s20untouched idle '317$' '#317' "$ID/issue/317" "$pid317"
ck "S20-AC-3: idle: one held line for the idle triage #318 over several ticks" \
	test "$(s20heldn idle '#318([^0-9]|$)')" = 1
ck "S20-AC-3: idle: one held line for the idle triage #317 over several ticks" \
	test "$(s20heldn idle '#317([^0-9]|$)')" = 1

held57() { [ "$(s20heldn ours 'PR #57([^0-9]|$)')" -ge 1 ]; }
ck "S20 (harness): ours: PR #57, with no node waiting on it, is held" wait_until 20 held57
s20waitpr ours I12 57
# a deadline of their own: what must happen to the spec and adoption PRs
DL=$(($(date +%s) + 25))
ck "S20-AC-3: ours: the update of a spec PR whose waiting node is listed starts" dl s20started ours '/fake:triage --update 51$'
ck "S20-AC-3: ours: the update of an adoption PR whose issue is listed starts" dl s20started ours '/fake:adopt --update 52$'
ck "S20-AC-3: ours: the feedback of a spec PR whose waiting node is listed starts" dl s20started ours '/fake:triage --feedback 53$'
ck "S20-AC-3: ours: the feedback of an adoption PR whose issue is listed starts" dl s20started ours '/fake:adopt --feedback 54$'
ck "S20-AC-11: prs: the limit-idle session of a spec PR whose waiting node is listed is resumed" \
	dl s20resumed prs "$(s20state prs)/pr/55"
ck "S20-AC-11: prs: the limit-idle session of an adoption PR whose issue is listed is resumed" \
	dl s20resumed prs "$(s20state prs)/pr/56"
ck "S20-AC-3: ours: the update of PR #57 starts once the listed node I12 waits on it" dl s20started ours '/fake:triage --update 57$'

ck "S20 (harness): theirs and prs ticked three more times" s20ticks 3 theirs prs
ck "S20-AC-3 (control): theirs: no update or feedback of PRs #51 to #54 starts when their issues are not listed" \
	test "$(s20nstarts theirs '(--update|--feedback) 5[1-4]$')" = 0
for n in 51 52 53 54; do
	ck "S20-AC-3 (control): theirs: one held line for PR #$n" test "$(s20heldn theirs "PR #$n([^0-9]|\$)")" = 1
done
ck "S20-AC-11 (control): prs: the idle session of a spec PR whose waiting node is not listed is left alone" \
	s20untouched prs '--update 58$' 'PR#58' "$(s20state prs)/pr/58" "$pid58"

loop_end
