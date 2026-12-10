#!/bin/bash
# S19 slice D rework (S19-AC-3, S19-AC-11, loop half): what ends as a provider failure. Beside loop-s19-error.test.sh (which is kept short
# of this): the same fixture (testdata/lib/loop-s19-error.sh, its "slice D rework" part), one loop each, every loop with a root of its own,
# all at the same time.
#   rz  a node session that recovered (start, provider_error from an API retry, then text, a tool and its result, a successful result;
#       rc 0), no PR: a healthy session, not a provider error: its end is the ordinary one ("ended (rc 0), no PR, no QUESTION.md; may start
#       again"), its start counts (the second one writes FAILED as an ordinary two-start end does), its profile gets no cooldown
#   rr  the same log with rc 1: the last events are a successful result, the provider_error is not the end of the attempt: ordinary too
#   tr  a triage unit (issue #7) of that log, rc 0, as a restarted loop finds it: its done step runs (label noodlebot-triaged, worktree gone),
#       its profile gets no cooldown, its start is not given back as a provider error's
#   fe  a node's FEEDBACK session (session.kind feedback, the node has an open PR) that ended with a provider_error (rc 1), then the restart
#       on the next profile ended with a provider_error again (rc 1): no FAILED, no start used, both profiles in a cooldown
#   fs  the same first end, then the restart on the next profile never writes a start event: the loop's start-timeout stop (SCHED_START_TIMEOUT
#       3 s) is infrastructure too: no FAILED, no start used, the profile in a cooldown
#   sh scheduler/loop-s19-error2.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"

s19profile a
s19profile b
s19script "$T06/e-timeout.events" timeout null
: >"$T06/e-none.events"
s19recovered "$T06/e-recovered.events"
never=$T06/never
RZ=$(t6root z) RR=$(t6root r) RT=$(t6root t) RE=$(t6root e) RS=$(t6root s)

s19eloop "$RZ" rz "$T06/e-recovered.events" 0 SCHED_PROFILES=a,b USAGE_PROBE=0
s19eloop "$RR" rr "$T06/e-recovered.events" 1 SCHED_PROFILES=a,b USAGE_PROBE=0
s19tr "$RT" tr
s19fb "$RE" fe
s19fb "$RS" fs
s19sloop "$RT" tr
s19sloop "$RE" fe SCHED_MAX=2 FAKE_HARNESS_SCRIPT="$T06/e-timeout.events" FAKE_HARNESS_RC=1
s19sloop "$RS" fs SCHED_MAX=2 FAKE_HARNESS_SCRIPT="$T06/e-none.events" FAKE_HARNESS_RC=0 T06_HOLD_START="$never" SCHED_START_TIMEOUT=3
DL=$(($(date +%s) + 50))
SZ=$(t6st "$RZ" rz) SR=$(t6st "$RR" rr) ST=$(t6st "$RT" tr) SE=$(t6st "$RE" fe) SS=$(t6st "$RS" fs)
UZ=$(s19unit "$RZ" rz N01) UR=$(s19unit "$RR" rr N01) UT=$RT/state/tr/issue/7 UE=$(s19unit "$RE" fe N01) US=$(s19unit "$RS" fs N01)

profs_is() { [ "$(s19profs "$1")" = "$2" ]; }   # profs_is NAME "a a": the profiles of its node starts, in order
no_hold_calls() { ! grep -qF -- "$1 hold " "$T06/cap.log" 2>/dev/null; }
any_cooling() { grep -qE '"cooldown_until": [0-9]' "$1/state/capacities.json" 2>/dev/null; }
nofailed() { [ ! -e "$1/FAILED" ]; }
nostarts() { [ "$(cat "$1/starts" 2>/dev/null || echo 0)" = 0 ]; }
no_perr_line() { ! grep -qiE 'provider error|start not counted' "$1/status.log" 2>/dev/null; }
failed_or_quiet() { [ -e "$1/FAILED" ] || { [ "$(s19ncalls "$2")" -ge 1 ] && [ ! -e "$1/session.pid" ] && any_cooling "$3"; }; }   # failed_or_quiet UNIT NAME ROOT: the run is over
tr_over() { grep -qE 'triage of #7 (done|ended|stopped)|triage of #7 .*(provider error|start not counted)|#7 .*provider error' "$ST/status.log" 2>/dev/null; }
no_cooling() { ! any_cooling "$1"; }
no_hold_cooling() { no_hold_calls "$1" && no_cooling "$1" && { [ -z "${2:-}" ] || no_perr_line "$2"; }; }   # no_hold_cooling ROOT [STATE]
both_cooling() { s19cooling "$1" a && s19cooling "$1" b; }
clean_unit() { nofailed "$1" && nostarts "$1"; }
fe_clean() { clean_unit "$UE" && profs_is fe b; }
two_starts() { no_perr_line "$3" && profs_is "$1" "a a" && [ -e "$2/FAILED" ] && t6logq "$3" '2 starts used: wrote FAILED'; }   # two_starts NAME UNIT STATE

# ---- the waits: every loop runs meanwhile, all share the one limit DL
dl test -e "$UZ/FAILED"; dl test -e "$UR/FAILED"
dl tr_over
dl failed_or_quiet "$UE" fe "$RE"; dl failed_or_quiet "$US" fs "$RS"
hbwait "$SE" 3; hbwait "$SS" 3; hbwait "$ST" 2

echo "== S19-AC-3: a session that recovered from a provider error is a healthy session, not infrastructure"
t6ok "S19-AC-3: recovered, rc 0, no PR: the end is the ordinary 'may start again' one, not a provider error (rz)" t6logq "$SZ" 'session N01 ended \(rc 0\).*no PR, no QUESTION.md; may start again'
t6ok "S19-AC-3: ... no status line says provider error or that a start was not counted (rz)" no_perr_line "$SZ"
t6ok "S19-AC-3: ... its start counts: the unit started again on a, and the second end wrote FAILED as an ordinary two-start end (rz)" two_starts rz "$UZ" "$SZ"
t6ok "S19-AC-3: ... its profile is not held: no capacity.py hold call at all (rz)" no_hold_calls "$RZ"
t6ok "S19-AC-3: ... and the capacity record has no cooldown (rz)" no_cooling "$RZ"
t6ok "S19-AC-3: recovered, rc 1 (the last events are a successful result): an ordinary end too, 'may start again' (rr)" t6logq "$SR" 'session N01 ended \(rc 1\).*no PR, no QUESTION.md; may start again'
t6ok "S19-AC-3: ... no provider error line, both starts counted on a, FAILED at the second (rr)" two_starts rr "$UR" "$SR"
t6ok "S19-AC-3: ... no hold call, no cooldown in the record (rr)" no_hold_cooling "$RR"
t6ok "S19-AC-3: recovered triage session, rc 0: its done step ran, the label is now noodlebot-triaged (tr)" test "$(s19tr_labels tr)" = noodlebot-triaged
t6ok "S19-AC-3: ... the status log says the triage is done (tr)" t6logq "$ST" 'triage of #7 done \(rc 0\)'
t6ok "S19-AC-3: ... the triage's worktree was removed (tr)" test ! -e "$RT/worktrees/tr/issue-7"
t6ok "S19-AC-3: ... its profile is not held: no hold call, no cooldown, no provider error line (tr)" no_hold_cooling "$RT" "$ST"

echo "== S19-AC-3, S19-AC-11: a node's feedback session is a unit like any other: its provider errors and start timeout are infrastructure"
t6ok "S19-AC-3: feedback session, provider_error ends: the first start is given back and the restart is on b, a being in a cooldown (fe)" profs_is fe b
t6ok "S19-AC-3: two provider_error ends in a row write no FAILED (fe)" nofailed "$UE"
t6ok "S19-AC-3: ... and use no start: starts is 0, and only the one restart on b was made (fe)" fe_clean
t6ok "S19-AC-3: ... a and b are both in a cooldown in the capacity record (fe)" both_cooling "$RE"
t6ok "S19-AC-3: ... the end lines say provider error and that the start is not counted, twice (fe)" test "$(grep -cE 'provider error.*start not counted' "$SE/status.log" 2>/dev/null)" -ge 2
t6ok "S19-AC-11: feedback session with no start event in SCHED_START_TIMEOUT: the restart ran on b only, after a's cooldown (fs)" profs_is fs b
t6ok "S19-AC-11: ... stopped by the loop as infrastructure: the status line says so (fs)" t6logq "$SS" 'N01.*([Ss]tart timeout|no start event|SCHED_START_TIMEOUT)'
t6ok "S19-AC-11: ... no FAILED, no start used (fs)" clean_unit "$US"
t6ok "S19-AC-11: ... a and b are in a cooldown in the capacity record (fs)" both_cooling "$RS"
t6done
