#!/bin/bash
# S19 slice C (S19-AC-2, S19-AC-4, S19-AC-13): a hard limit moves the work at once, and a restart on another profile is a fresh
# session that keeps the TDD evidence. Every loop has a root of its own and all run at the same time; the fixture is
# testdata/lib/loop-s19.sh (on loop-t06.sh) and loop-s19-restart.sh. Profiles pa, pb, pc (COOLDOWN=10 s); one node, N01 (r3, r4: N02 too).
#   r1  N01's session on pa is idle by the usage limit (its reset was 300 s ago), pa is hard-held (a balance hold, which no limit end
#       can shorten),
#       pb is eligible, N01's worktree has two commits (the RED one with tests/red.test.sh), a brief, an evidence log and uncommitted
#       changes: the session is stopped and N01 restarts fresh on pb (the restart's session is held running).
#         AC-2: the old process is gone; the first start call of the unit is a start (not a resume) under pb; the worktree is the same
#               branch and HEAD, the commits, the frozen test and everything under out/node/N01 are byte-identical; the uncommitted
#               changes are in leftover/<time>.patch and the worktree is clean; the start is given back (starts is 1, "start 1 of 2");
#               the unit's profile, last profiles line and start line name pb.
#         AC-4: the fake harness log has no resume call for the unit and never names the old session id (sid-old): the restart is a new
#               session of the node skill; its rendered unattended.md has ONE LINE that names pa and pb (whole words), says
#               "conversation" and "not available" or "unavailable", and no @MARKER@ is left in it. The wording this file asks the
#               template (scheduler/unattended.md, a block between @PROFILE-BEGIN@ and @PROFILE-END@, only for a switch) to carry:
#                 Profile switch: this session continues on pb; the conversation of the earlier session on pa is not available on
#                 this provider; carry on from the brief, the logs, the commits and the CI runs.
#         AC-13: the rendered prompt keeps S04's resume section (RESUMING AFTER A STOP, the reason "usage limit", the leftover patch's
#               path), the words the template has today for the node skill's RED and final-review steps (earlier RED commit, frozen
#               test, criterion -> evidence table, fresh reviewer, final review) and "do not redo a slice that is already committed
#               and reviewed"; and ONE SENTENCE that says the PR body's criterion -> evidence table carries the rows of "both
#               attempts" (e.g. "The PR body's criterion -> evidence table keeps the rows of both attempts."), a regex: `evidence`
#               and `both attempts` within one sentence of the text with its lines joined.
#   r2  the same idle session on pa, pa hard-held, pb held too (a balance hold): no other profile is eligible, so the session waits
#       (not stopped, no start, no resume, no FAILED, starts 1) until pa is eligible again (capacity.py refresh --profile pa); then S06's
#       resume (the fake harness's resume call of sid-old, once). The resumed session ends with no PR, so N01 starts again on pa
#       (pb is still held): that fresh restart is on the same profile, so its unattended.md has the resume section and no profile
#       switch line (no "both attempts").
#   r3  AC-2 with a rejected five-hour window and a limit result: N01's session ends on the limit with a rejected reading that
#       resets in an hour; N02 (a stand-in session) runs on pa. The first three starts of N01 take pa, pb, pc (a is ineligible until
#       its reset, b's hard limit moves the next to c) and no fourth start follows while all three are rejected; the limit end gives
#       its start back (no FAILED), N02's session on pa is not stopped.
#   r4  a limit result with NO rejected reading: the profile gets a cooldown of its COOLDOWN (10 s): the first start takes pa, the second
#       pb, and a later one pa again, not before 9 s after the first (a is eligible again when its cooldown ends).
# The priority pair of AC-8 (a priority unit passes a soft hold, not a hard one) is T06's: loop-t06*.test.sh, capacity.test.sh.
# Slice H (rework, S19-AC-2): the move does not wait for the reset. s19idleat gives the idle session a reset that is still ahead:
#   r7  N01 idle on pa, its rejected window resetting in 3 hours, pa held until then (a cooldown hold to the reset, as limit_hold
#       makes it), pb eligible: the session is stopped and N01 restarts fresh on pb at once (no resume, start given back, one
#       unattended.md line naming pa and pb, the resume section, same worktree and branch), long before reset + 120 s.
#   r8  the same, pb held too (a balance hold): no other profile is eligible; the session stays idle (not stopped, not resumed,
#       no start, no FAILED) as S06 leaves it until the reset.
#   r9  pa NOT held (its reset was a minute ago, inside S06's 120 s grace): the order pa,pb takes pa; the session is left alone
#       as S06 does (not stopped, not restarted, not resumed before reset + 120 s). A pre-reset session on a not-held profile
#       cannot exist: its rejected reading holds the profile until the reset.
#   sh scheduler/loop-s19-restart.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-restart.sh"

R1=$(t6root r1) R2=$(t6root r2) R3=$(t6root r3) R4=$(t6root r4)
s19profile pa COOLDOWN=10
s19profile pb COOLDOWN=10
s19profile pc COOLDOWN=10
U1=$(s19unit "$R1" r1 N01) U2=$(s19unit "$R2" r2 N01)
# r5 and r6 (the rework of slice C, AC-4 and AC-2): profiles of their own, so that no other loop of this file counts
R5=$(t6root r5) R6=$(t6root r6)
s19profile pm MAX_SESSIONS=1
s19profile pn
s19profile pq COOLDOWN=10
s19profile pr COOLDOWN=10

# r1 and r2: an idle session on pa; r1's worktree is a real one
s19wt "$R1" r1 N01 && s19idle "$R1" r1 N01 pa && pass "S19 setup: r1: N01's session on pa is idle by the usage limit, its worktree has the RED commit" ||
	fail "S19 setup: r1: N01's session on pa is idle by the usage limit, its worktree has the RED commit"
s19wt "$R2" r2 N01 && s19idle "$R2" r2 N01 pa && pass "S19 setup: r2: N01's session on pa is idle by the usage limit" || fail "S19 setup: r2: N01's session on pa is idle by the usage limit"
OLD1=$(cat "$U1/session.pid" 2>/dev/null)
SNAP=$(s19snap "$R1" r1 N01)
t6cap "$R1" hold --profile pa --kind balance 2>/dev/null
t6cap "$R2" hold --profile pa --kind balance 2>/dev/null
t6cap "$R2" hold --profile pb --kind balance 2>/dev/null

# r3 and r4: a limit end, a rejected reading (r3) or no reading (r4); N02 runs on pa in both
RESET=$(($(date +%s) + 3600))
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	t6usage 1.0 "$RESET" rejected
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s-lim-read.events"
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-lim"}'
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s-lim-none.events"
s19live "$R3" r3 N02 pa && N2A=$t6live_pid
s19live "$R4" r4 N02 pa && N2B=$t6live_pid

s19loopr "$s19remote" "$R1" r1 SCHED_PROFILES=pa,pb USAGE_PROBE=0 SCHED_THROTTLE=0 T06_HOLD_START="$T06/hold-r1"
s19loopr "$s19remote" "$R2" r2 SCHED_PROFILES=pa,pb USAGE_PROBE=0 SCHED_THROTTLE=0 T06_HOLD_START="$T06/hold-r2"
s19loopr "$s19remote2" "$R3" r3 SCHED_PROFILES=pa,pb,pc USAGE_PROBE=0 SCHED_THROTTLE=0 SCHED_MAX=2 \
	FAKE_HARNESS_SCRIPT="$T06/s-lim-read.events" FAKE_HARNESS_RC=1
s19loopr "$s19remote2" "$R4" r4 SCHED_PROFILES=pa,pb,pc USAGE_PROBE=0 SCHED_THROTTLE=0 SCHED_MAX=2 \
	FAKE_HARNESS_SCRIPT="$T06/s-lim-none.events" FAKE_HARNESS_RC=1
# r5: N01's idle-by-limit session on pm (MAX_SESSIONS=1, not held, its reset 300 s ago): its own live session must not count against pm
s19wt "$R5" r5 N01 && s19idle "$R5" r5 N01 pm && pass "S19 setup: r5: N01's session on pm is idle by the usage limit, pm has MAX_SESSIONS=1" ||
	fail "S19 setup: r5: N01's session on pm is idle by the usage limit"
OLD5=$(cat "$(s19unit "$R5" r5 N01)/session.pid" 2>/dev/null)
s19loopr "$s19remote" "$R5" r5 SCHED_PROFILES=pm,pn USAGE_PROBE=0 SCHED_THROTTLE=0
# r6: a limit end with no reading on pq, which already has a cooldown of an hour (set once the first start is running, held by the gate)
s19loopr "$s19remote" "$R6" r6 SCHED_PROFILES=pq,pr USAGE_PROBE=0 SCHED_THROTTLE=0 \
	FAKE_HARNESS_SCRIPT="$T06/s-lim-none.events" FAKE_HARNESS_RC=1 T06_HOLD_START="$T06/hold-r6"
# r7, r8, r9 (slice H): idle-by-limit sessions BEFORE their reset; roots of their own
R7=$(t6root r7) R8=$(t6root r8) R9=$(t6root r9)
RESET7=$(($(date +%s) + 10800))
s19wt "$R7" r7 N01 && s19idleat "$R7" r7 N01 pa "$RESET7" && pass "S19 setup: r7: N01's session on pa is idle by the usage limit, its reset is 3 hours away" ||
	fail "S19 setup: r7: N01's session on pa is idle by the usage limit, its reset is 3 hours away"
OLD7=$(cat "$(s19unit "$R7" r7 N01)/session.pid" 2>/dev/null)
SNAP7=$(s19snap "$R7" r7 N01)
s19wt "$R8" r8 N01 && s19idleat "$R8" r8 N01 pa "$RESET7" && pass "S19 setup: r8: N01's session on pa is idle by the usage limit, its reset is 3 hours away" ||
	fail "S19 setup: r8: N01's session on pa is idle by the usage limit, its reset is 3 hours away"
OLD8=$(cat "$(s19unit "$R8" r8 N01)/session.pid" 2>/dev/null)
s19wt "$R9" r9 N01 && s19idleat "$R9" r9 N01 pa "$(($(date +%s) - 60))" && pass "S19 setup: r9: N01's session on pa is idle by the usage limit, its reset was a minute ago" ||
	fail "S19 setup: r9: N01's session on pa is idle by the usage limit, its reset was a minute ago"
OLD9=$(cat "$(s19unit "$R9" r9 N01)/session.pid" 2>/dev/null)
t6cap "$R7" hold --profile pa --kind cooldown --until "$RESET7" 2>/dev/null
t6cap "$R8" hold --profile pa --kind cooldown --until "$RESET7" 2>/dev/null
t6cap "$R8" hold --profile pb --kind balance 2>/dev/null
s19loopr "$s19remote" "$R7" r7 SCHED_PROFILES=pa,pb USAGE_PROBE=0 SCHED_THROTTLE=0 T06_HOLD_START="$T06/hold-r7"
s19loopr "$s19remote" "$R8" r8 SCHED_PROFILES=pa,pb USAGE_PROBE=0 SCHED_THROTTLE=0 T06_HOLD_START="$T06/hold-r8"
s19loopr "$s19remote" "$R9" r9 SCHED_PROFILES=pa,pb USAGE_PROBE=0 SCHED_THROTTLE=0 T06_HOLD_START="$T06/hold-r9"
# DL is a limit, not a sleep: each check ends as soon as its condition holds. The checks of r1 count from the loop starts (r1's
# first restart took 11-13 s under load in the base runs, S19 #380); r2's checks count from their own state change, below.
DL=$(($(date +%s) + 60))

firstp() { [ "$(s19calln "$1" N01 1 profile)" = "$2" ]; }   # firstp NAME PROFILE
pword() { printf '(^|[^A-Za-z0-9._-])%s([^A-Za-z0-9._-]|$)' "$1"; }
flat() { tr '\n' ' ' <"$1" | tr -s ' '; }
UM1=$U1/unattended.md

echo "== S19-AC-2: an idle-by-limit session on a hard-held profile is restarted fresh on the next eligible profile"
restart_pb() { firstp r1 pb && [ "$(s19resumes r1 N01)" = 0 ]; }
t6ok "S19-AC-2: the unit restarts on pb: the fake harness's first call for N01 is a start under pb, no resume came before (r1)" dl restart_pb
old_stopped() { _s19gone "$OLD1" && [ "$(s19resumes r1 N01)" = 0 ]; }
t6ok "S19-AC-2: the idle session on pa was stopped (its process is gone) and not resumed in its place (r1)" dl old_stopped
t6ok "S19-AC-2: the restart's start line names pb, and the unit's profile file and last profiles line are pb (r1)" dl sh -c \
	"[ \"\$(cat '$U1/profile' 2>/dev/null)\" = pb ] && [ \"\$(tail -n 1 '$U1/profiles' | awk '{print \$2}')\" = pb ] && grep -qE 'started N01 .*, profile pb([;,]|\$)' '$R1/state/r1/status.log'"
same_tree() { [ -n "$SNAP" ] && [ "$(s19snap "$R1" r1 N01)" = "$SNAP" ]; }
t6ok "S19-AC-2: same worktree and branch; the commits, the frozen test, the brief and the evidence are byte-identical (r1)" dl same_tree
leftover_ok() {
	local p; p=$(ls "$U1"/leftover/*.patch 2>/dev/null | head -n 1)
	[ -n "$p" ] && grep -q 'impl.txt' "$p" && grep -q 'new.txt' "$p" && [ -z "$(git -C "$R1/worktrees/r1/N01" status --porcelain 2>/dev/null)" ] &&
		[ "$(cat "$R1/worktrees/r1/N01/impl.txt")" = 'impl v1' ] && [ ! -e "$R1/worktrees/r1/N01/new.txt" ]
}
t6ok "S19-AC-2: its uncommitted changes are in S04's leftover patch and the worktree is clean (r1)" dl leftover_ok
given_back() { [ "$(cat "$U1/starts" 2>/dev/null)" = 1 ] && [ "$(t6logn "$R1/state/r1" 'started N01 ')" = 1 ] && t6logq "$R1/state/r1" 'started N01 .*start 1 of 2'; }
t6ok "S19-AC-2: the start is given back: starts is 1 (the restart's), not 2 (r1)" dl given_back

echo "== S19-AC-4: the restart is a new session with no --resume; its resume section names both profiles"
no_resume() { [ "$(s19resumes r1 N01)" = 0 ] && ! grep -q 'sid-old' "$(s19hlog r1)" && grep -qE "^start [^ ]*/state/r1/node/N01 /fake:node N01\$" "$(s19hlog r1)"; }
t6ok "S19-AC-4: the harness saw a start of the node skill and no resume of N01 (no sid-old) (r1)" dl no_resume
switch_line() {
	[ -s "$UM1" ] && grep -E "$(pword pa)" "$UM1" | grep -E "$(pword pb)" | grep -i 'conversation' | grep -qiE 'not available|unavailable'
}
t6ok "S19-AC-4: unattended.md has one line naming pa and pb that says the old conversation is not available (r1)" dl switch_line
no_marker() { [ -s "$UM1" ] && ! grep -qE '@[A-Z]+(-[A-Z]+)?@' "$UM1"; }
t6ok "S19-AC-4: no @MARKER@ is left in the rendered unattended.md (r1)" dl no_marker

echo "== S19-AC-13: the cross-profile restart keeps S04's resume section and the node skill's steps; the PR body has both attempts"
resume_kept() {
	[ -s "$UM1" ] && grep -q 'RESUMING AFTER A STOP' "$UM1" && grep -q 'The last session ended: usage limit' "$UM1" &&
		grep -qE '/leftover/[0-9TZ]+\.patch' "$UM1"
}
t6ok "S19-AC-13: the prompt keeps S04's resume section: RESUMING AFTER A STOP, the reason, the leftover patch (r1)" dl resume_kept
steps_kept() {
	local t; t=$(flat "$UM1")
	[ -n "$t" ] && for w in 'earlier RED commit' 'frozen test' 'criterion -> evidence table' 'fresh reviewer' 'final review'; do
		case $t in *"$w"*) ;; *) return 1 ;; esac
	done
}
t6ok "S19-AC-13: the prompt keeps the words of the node skill's RED and final-review steps (r1)" dl steps_kept
not_redone() { flat "$UM1" | grep -q 'do not redo a slice that is already committed and reviewed'; }
t6ok "S19-AC-13: the prompt says a committed and reviewed slice is not redone (r1)" dl not_redone
both_attempts() { flat "$UM1" | grep -qE 'evidence[^.]{0,120}both attempts|both attempts[^.]{0,120}evidence'; }
t6ok "S19-AC-13: one sentence says the PR body's criterion -> evidence table carries the rows of both attempts (r1)" dl both_attempts

# r9 (alone9) is read here, once its five ticks have passed, not at the end of this file: S06 resumes a session at its reset +
# 120 s, r9's reset was a minute before its loop started, so that resume is due about a minute after the loop starts, and under
# load this file runs past it (S19 #380). Here the read is about 15 s after the loop starts (the first check above takes 11-13 s
# under load) and the loop has ticked by now, so the wait is short. The check's line stays where it is and tests $a9.
U9=$(s19unit "$R9" r9 N01)
alone9() {
	[ -n "$OLD9" ] && kill -0 "$OLD9" 2>/dev/null && [ ! -e "$U9/session.rc" ] && [ "$(s19resumes r9 N01)" = 0 ] &&
		[ "$(t6starts r9 N01)" = 0 ] && [ ! -e "$U9/FAILED" ] && [ "$(cat "$U9/starts")" = 1 ] && ! t6logq "$R9/state/r9" 'restarts fresh'
}
t6quiet r9 5
if alone9; then a9=1; else a9=0; fi
echo "== S19-AC-2: with no other eligible profile the idle session waits, then S06's --resume; a same-profile restart has no switch"
t6quiet r2 5
OLD2=$(cat "$U2/session.pid" 2>/dev/null)
waits() {
	[ -n "$OLD2" ] && kill -0 "$OLD2" 2>/dev/null && [ ! -e "$U2/session.rc" ] && [ "$(s19resumes r2 N01)" = 0 ] &&
		[ "$(t6starts r2 N01)" = 0 ] && [ ! -e "$U2/FAILED" ] && [ "$(cat "$U2/starts")" = 1 ]
}
if waits; then w_ok=1; else w_ok=0; fi
t6cap "$R2" refresh --profile pa 2>/dev/null
# DL is a limit, not a sleep: pa's refresh is the state change that r2's resume and its restart count from; the r3 and r4
# checks that follow share this bound (S19 #380).
DL=$(($(date +%s) + 60))
t6ok "S19-AC-2: pa and pb held, five ticks: the session is not stopped, resumed or restarted, no FAILED, starts 1 (r2)" [ "$w_ok" = 1 ]
resumed_once() { [ "$(s19resumes r2 N01)" = 1 ] && grep -qE "^resume [^ ]*/state/r2/node/N01 sid-old " "$(s19hlog r2)"; }
t6ok "S19-AC-4: once pa is eligible again the session is resumed with its own conversation (the harness's resume of sid-old), once (r2)" dl resumed_once
same_prof_start() { firstp r2 pa; }
t6ok "S19-AC-4: the resumed session ended with no PR: the unit starts again on pa, a same-profile restart (r2)" dl same_prof_start
UM2=$U2/unattended.md
no_switch() {
	[ -s "$UM2" ] && grep -q 'RESUMING AFTER A STOP' "$UM2" && ! grep -i 'conversation' "$UM2" | grep -qiE 'not available|unavailable' &&
		! flat "$UM2" | grep -q 'both attempts'
}
t6ok "S19-AC-4: that same-profile restart has the resume section and no profile switch line (r2)" dl no_switch

echo "== S19-AC-2: a hard limit makes its profile ineligible until its reset (or COOLDOWN); the next start takes the next one"
seq3() { [ "$(for i in 1 2 3; do s19calln "$1" N01 $i profile; done | paste -sd' ')" = 'pa pb pc' ]; }
seq4() { [ "$(for i in 1 2 3 4; do s19calln "$1" N01 $i profile; done | paste -sd' ')" = 'pa pb pc pa' ]; }
t6ok "S19-AC-2: a rejected window of pa (reset in an hour), then pb's: the first three starts of N01 take pa, pb, pc (r3)" dl seq3 r3
t6quiet r3 $(($(t6ticks r3) + 4))
only3() { seq3 r3 && [ -z "$(s19calln r3 N01 4 profile)" ]; }
t6ok "S19-AC-2: all three are ineligible until their resets: still the three starts, no fourth, after four more ticks (r3)" only3
t6ok "S19-AC-2: a limit end gives its start back: no FAILED for N01 (r3)" test ! -e "$(s19unit "$R3" r3 N01)/FAILED"
other_runs() { kill -0 "$N2A" 2>/dev/null && [ "$(cat "$(s19unit "$R3" r3 N02)/session.pid")" = "$N2A" ] && ! t6logq "$R3/state/r3" 'N02.*(stopped|ended)'; }
t6ok "S19-AC-2: N02's running session on pa is not stopped by pa's hard limit (r3)" other_runs
first2() { [ "$(for i in 1 2; do s19calln "$1" N01 $i profile; done | paste -sd' ')" = 'pa pb' ]; }
t6ok "S19-AC-2: a limit result with no rejected reading: pa gets a cooldown, the next start of N01 takes pb (r4)" dl first2 r4
pa_back() {   # no start on pa within 9 s of the first start (pa's COOLDOWN is 10 s), and a later one on pa
	grep -E " start [^ ]*/state/r4/node/N01 " "$T06/r4.calls" 2>/dev/null |
		awk 'NR == 1 { t1 = $1 } NR >= 2 && $4 == "pa" { if ($1 - t1 < 9) bad = 1; else found = 1 } END { exit !(found && !bad) }'
}
t6ok "S19-AC-2: ... pa is eligible again when its COOLDOWN (10 s) ends: no start takes pa within 9 s of the first, a later one does (r4)" dl pa_back
cool_rec() { s19rec "$R4" pa 'cooldown_until"?: [0-9]'; }
t6ok "S19-AC-2: ... pa's capacity record has a cooldown (r4)" cool_rec
t6ok "S19-AC-2: ... no FAILED for N01 and N02's session on pa is not stopped (r4)" sh -c \
	"[ ! -e '$(s19unit "$R4" r4 N01)/FAILED' ] && kill -0 '$N2B' 2>/dev/null && ! grep -qE 'N02.*(stopped|ended)' '$R4/state/r4/status.log'"

DL=$(($(date +%s) + 40))   # the loops of r5 and r6 started with the others; this is the budget of their checks (a limit: second6 took 10-13 s under load, S19 #380)
echo "S19-AC-4: a resume under MAX_SESSIONS=1 on its own profile keeps the conversation (the session's own count is not counted against it)"
U5=$(s19unit "$R5" r5 N01)
resumed5() { [ "$(s19resumes r5 N01)" = 1 ] && grep -qE "^resume [^ ]*/state/r5/node/N01 sid-old " "$(s19hlog r5)"; }
t6ok "S19-AC-4: MAX_SESSIONS=1 on pm, the idle session on pm, pm not held: S06 resumes sid-old, once (r5)" dl resumed5
t6ok "S19-AC-4: ... no status line says the session restarts fresh, and no start of the unit ran under pn (r5)" sh -c \
	"! grep -qE 'restarts fresh' '$R5/state/r5/status.log' && ! grep -qE ' start [^ ]*/state/r5/node/N01 pn( |\$)' '$T06/r5.calls'"

echo "S19-AC-2: a limit end with no reading does not shorten a longer cooldown of the profile"
first6() { [ "$(s19calln r6 N01 1 profile)" = pq ]; }
t6ok "S19 setup: r6: the first start of N01 runs under pq" dl first6
H6=$(($(date +%s) + 3600))
t6cap "$R6" hold --profile pq --kind cooldown --until "$H6" 2>/dev/null
: >"$T06/hold-r6"
second6() { [ -n "$(s19calln r6 N01 2 profile)" ]; }
t6ok "S19 setup: r6: the limit end gave the start back and the unit started again" dl second6
cool6() {
	python3 -I -c 'import json, sys
try:
    v = json.load(open(sys.argv[1]))["profiles"]["pq"]["cooldown_until"]
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(v, (int, float)) and v >= float(sys.argv[2]) - 1 else 1)' "$R6/state/capacities.json" "$H6"
}
cool6_after() { second6 && cool6; }   # not vacuous: only once the limit end has happened (the unit started again)
t6ok "S19-AC-2: pq's cooldown_until is still the hour away it was: the limit end with no reading did not shorten it (r6)" cool6_after

DL=$(($(date +%s) + 40))   # r7, r8 and r9 started with the others (a limit, as for r5 and r6: each check ends as soon as it holds, S19 #380)
echo "== S19-AC-2: an idle session on a held profile moves at once, before its reset; with no other eligible profile it waits (slice H)"
U7=$(s19unit "$R7" r7 N01) U8=$(s19unit "$R8" r8 N01) UM7=$U7/unattended.md
restart7() { firstp r7 pb && [ "$(s19resumes r7 N01)" = 0 ]; }
t6ok "S19-AC-2: pa held until a reset 3 hours away, pb eligible: the unit restarts on pb at once, the first start call is under pb, no resume (r7)" dl restart7
old7_stopped() { _s19gone "$OLD7" && [ "$(s19resumes r7 N01)" = 0 ]; }
t6ok "S19-AC-2: ... the idle session on pa was stopped (its process is gone) and not resumed in its place (r7)" dl old7_stopped
t6ok "S19-AC-2: ... the unit's profile file and last profiles line are pb, the start line names pb (r7)" dl sh -c \
	"[ \"\$(cat '$U7/profile' 2>/dev/null)\" = pb ] && [ \"\$(tail -n 1 '$U7/profiles' | awk '{print \$2}')\" = pb ] && grep -qE 'started N01 .*, profile pb([;,]|\$)' '$R7/state/r7/status.log'"
same7() { restart7 && [ -n "$SNAP7" ] && [ "$(s19snap "$R7" r7 N01)" = "$SNAP7" ]; }
t6ok "S19-AC-2: ... same worktree and branch; the commits, the frozen test, the brief and the evidence are byte-identical (r7)" dl same7
given7() { [ "$(cat "$U7/starts" 2>/dev/null)" = 1 ] && [ "$(t6logn "$R7/state/r7" 'started N01 ')" = 1 ] && [ ! -e "$U7/FAILED" ]; }
t6ok "S19-AC-2: ... the start is given back: starts is 1, one start line, no FAILED (r7)" dl given7
fresh7() { ! grep -q 'sid-old' "$(s19hlog r7)" && grep -qE "^start [^ ]*/state/r7/node/N01 /fake:node N01\$" "$(s19hlog r7)"; }
t6ok "S19-AC-4: ... the restart is a new session of the node skill, the harness never names sid-old (r7)" dl fresh7
switch7() {
	[ -s "$UM7" ] && grep -q 'RESUMING AFTER A STOP' "$UM7" && grep -E "$(pword pa)" "$UM7" | grep -E "$(pword pb)" | grep -i 'conversation' | grep -qiE 'not available|unavailable'
}
t6ok "S19-AC-4: ... unattended.md has the resume section and one line naming pa and pb that says the old conversation is not available (r7)" dl switch7
t6quiet r8 5
waits8() {
	[ -n "$OLD8" ] && kill -0 "$OLD8" 2>/dev/null && [ ! -e "$U8/session.rc" ] && [ "$(s19resumes r8 N01)" = 0 ] &&
		[ "$(t6starts r8 N01)" = 0 ] && [ ! -e "$U8/FAILED" ] && [ "$(cat "$U8/starts")" = 1 ]
}
t6ok "S19-AC-2: pa held until its reset, pb held too, five ticks: the session is not stopped, resumed or restarted, no FAILED, starts 1 (r8)" waits8
t6ok "S19-AC-2: pa not held, its reset a minute ago: five ticks, S06 leaves the session alone: not stopped, resumed or restarted (r9)" [ "$a9" = 1 ]
t6done
