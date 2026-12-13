#!/bin/bash
# S38 slice 1 (S38-AC-1): a session that has finished is ended as finished, never called a hang. A node of s19strand's world (N01,
# its worktree, its open PR #30 and no Fresh review) whose raw log holds a final non-error `result` and whose process still runs,
# silent past SCHED_HANG with no live child, is stopped by the loop and ended as an exit-0 end of the session: the PR's end
# ("session N01 ended (rc 0) with a PR"), a status line saying it had finished and was stopped by the loop, no status line calling
# it a hang, no profile held (no cooldown or balance hold, no auth hold, no capacity.py hold call), no FAILED, its start as a
# finished session's (starts 1), no restart, and stopped and stranded removed. The fixture is testdata/lib/loop-s38.sh (on
# loop-prelude.sh, loop-t06.sh and loop-s19.sh).
#   sh scheduler/loop-s38.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"
. "$src/testdata/lib/loop-s38.sh"

s19profile a
s19profile b
NEVER=$T06/never   # a gate nobody opens: a restarted session would stay running, so a restart shows in the fake harness's calls
R=$(t6root fi)
s38stuck "$R" fi finished
U=$s38_unit S=$(t6st "$R" fi) PID=$s38_live_pid

premise() { [ -n "$PID" ] && kill -0 "$PID" 2>/dev/null && [ ! -e "$U/session.rc" ] &&
	grep -q '"type":"result"' "$U/session.jsonl" &&
	[ "$(stat -c %Y "$U/session.jsonl" 2>/dev/null || echo 0)" -le $(($(date +%s) - 3)) ]; }
t6ok "S38-AC-1: premise: a live session of N01, a final result in its raw log, no exit code, silent past SCHED_HANG (fi)" premise

s19sloop "$R" fi SCHED_HANG=3 T06_HOLD_START="$NEVER"

# ---- S38-AC-2: a bare hang (no final result, no provider_error) is the unit's own failed start. A node of the one-node remote (N01, no PR)
# starts on a and is held silent by the fake harness of loop-s19-error.sh (T06_HOLD_START is a gate nobody opens), so every start is a bare
# hang after SCHED_HANG: the first is stopped with its start counted and no profile held, it restarts on a (the same, first eligible profile),
# and the second hangs: two counted starts write FAILED, whose write resets starts, and no third start follows. The restart in the same tick
# as the end is why "starts 1 after the first end" is seen in the end's status line (start counted); the second hang's FAILED shows both
# starts were counted (one counted start left would say "may start again" instead). The loop runs beside case 1's so the file keeps its budget.
NEVER2=$T06/s38-never   # a gate nobody opens: each start stays running and silent until the loop stops it
s19script "$T06/s38-start.events"   # a start event and nothing else: no final result, no provider_error
R2=$(t6root fi2)
s19eloop "$R2" hg2 "$T06/s38-start.events" 0 SCHED_PROFILES=a,b SCHED_HANG=3 T06_HOLD_START="$NEVER2" USAGE_PROBE=0
U2=$(s19unit "$R2" hg2 N01) S2=$(t6st "$R2" hg2)
pid2_alive() { [ -s "$U2/session.pid" ] && kill -0 "$(cat "$U2/session.pid" 2>/dev/null)" 2>/dev/null; }
premise2() { pid2_alive && [ ! -e "$U2/session.rc" ] && ! grep -q '"type":"result"' "$U2/session.jsonl" 2>/dev/null &&
	! grep -q provider_error "$U2/events.jsonl" 2>/dev/null; }
first_hang() { t6logq "$S2" 'N01.*[Hh]ang'; }
hang_counted() { grep -qE 'N01.*[Hh]ang.*[Ss]tart (is |stays )?counted' "$S2/status.log" 2>/dev/null; }
hang_no_profile() { grep -qE 'N01.*[Hh]ang.*no profile' "$S2/status.log" 2>/dev/null; }
no_hold_record() {
	! s19rec "$R2" a '"cooldown_until": [0-9]' && ! s19rec "$R2" a '"balance_hold": true' &&
	! s19rec "$R2" b '"cooldown_until": [0-9]' && ! s19rec "$R2" b '"balance_hold": true' &&
	[ ! -e "$R2/state/auth-hold/a" ] && [ ! -e "$R2/state/auth-hold/b" ] &&
	! grep -qF -- "$R2 hold " "$T06/cap.log" 2>/dev/null
}
wait_until 20 pid2_alive
t6ok "S38-AC-2: premise: a live session of N01 on a, silent, no final result and no provider_error in its log (fi2)" premise2

DL=$(($(date +%s) + 40))

end_seen() { grep -qE 'session N01 ended \(rc [^)]*\)' "$S/status.log" 2>/dev/null; }
after_end() { hbwait "$S" 2; }   # two more ticks: a restart, a hold or a FAILED the end might still make would show by now
pr_end() { grep -qE 'session N01 ended \(rc 0\) with a PR' "$S/status.log" 2>/dev/null; }
finished_stopped() { awk '/N01/ && /finished/ && (/stopped by the loop/ || /the loop stopped/) { f = 1 } END { exit !f }' "$S/status.log" 2>/dev/null; }
no_hang_line() { ! grep -qE 'N01.*[Hh]ang' "$S/status.log" 2>/dev/null; }   # SCHED_HANG (upper case) is no line calling it a hang
no_held() {
	! s19rec "$R" a '"cooldown_until": [0-9]' && ! s19rec "$R" a '"balance_hold": true' &&
	! s19rec "$R" b '"cooldown_until": [0-9]' && ! s19rec "$R" b '"balance_hold": true' &&
	[ ! -e "$R/state/auth-hold/a" ] && ! grep -qF -- "$R hold " "$T06/cap.log" 2>/dev/null
}
no_failed() { [ ! -e "$U/FAILED" ]; }
start_as_finished() { [ "$(cat "$U/starts" 2>/dev/null)" = 1 ]; }
no_restart() { [ "$(t6starts fi)" = 0 ] && ! t6logq "$S" 'started N01'; }
markers_gone() { [ ! -e "$U/stopped" ] && [ ! -e "$U/stranded" ]; }
ended_pid() { [ ! -e "$U/session.pid" ]; }   # the loop ended the session (the premise showed the pid live when the loop started)

dl end_seen
t6ok "S38-AC-1: premise: the loop kept ticking after the end (fi)" after_end

t6ok "S38-AC-1: the loop ended the finished session as an exit-0 end: 'session N01 ended (rc 0) with a PR' (fi)" pr_end
t6ok "S38-AC-1: a status line says the session had finished and was stopped by the loop (fi)" finished_stopped
t6ok "S38-AC-1: and no status line calls the stop a hang (fi)" no_hang_line
t6ok "S38-AC-1: no profile is held: no cooldown or balance hold for a or b, no auth hold, no capacity.py hold call (fi)" no_held
t6ok "S38-AC-1: no FAILED is written (fi)" no_failed
t6ok "S38-AC-1: its start is as a finished session's: starts is 1 (fi)" start_as_finished
t6ok "S38-AC-1: the unit is not started again: no fake-harness start, no 'started N01' line (fi)" no_restart
t6ok "S38-AC-1: stopped and stranded are removed, as the exit-0 PR path does (fi)" markers_gone
t6ok "S38-AC-1: the loop ended the session it stopped: its session.pid is cleared (fi)" ended_pid

# ---- S38-AC-2's waits and checks (its loop was started above, beside case 1's)
DL=$(($(date +%s) + 40))
dl first_hang
t6ok "S38-AC-2: the loop's status line calls the stop a hang (fi2)" first_hang
t6ok "S38-AC-2: ... and says the start is counted (fi2)" hang_counted
t6ok "S38-AC-2: ... and that no profile is held (fi2)" hang_no_profile
dl test -e "$U2/FAILED"
hbwait "$S2" 1   # one more tick: a third start, or a hold the end might still make, would show by now
t6ok "S38-AC-2: the first start ran on a and the unit restarted on the same, first eligible profile a (fi2)" [ "$(s19profs hg2)" = "a a" ]
t6ok "S38-AC-2: no profile is in a cooldown or any hold in the capacity record, and no capacity.py hold was asked (fi2)" no_hold_record
t6ok "S38-AC-2: the second hang in a row writes FAILED (fi2)" test -e "$U2/FAILED"
t6ok "S38-AC-2: and no third start follows: two starts only (fi2)" [ "$(s19ncalls hg2)" = 2 ]
t6ok "S38-AC-2: writing FAILED resets the starts: starts is 0 (fi2)" [ "$(cat "$U2/starts" 2>/dev/null)" = 0 ]
t6done
