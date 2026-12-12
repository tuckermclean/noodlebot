#!/bin/bash
# S38 slice 3 (S38-AC-4): a session whose process is in the stopped state T (a SIGSTOP) for longer than SCHED_HANG is
# not a hang: the loop does not stop it and nothing is held. When it runs again its silence window starts over, so the
# first hang check after the resume does not stop it; a session that then stays silent for SCHED_HANG is a hang, and its
# end is S38-AC-2's (the start counted, no profile held, the unit restarted). The world is s38stuck's (a node of
# s19strand's PR world whose live stand-in is backdated 300 s), with SCHED_HANG 8 s so the check cadence of
# max(5, SCHED_HANG / 20) s leaves a check after the resume well inside the new window.
#   sh scheduler/loop-s38c.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"
. "$src/testdata/lib/loop-s38.sh"

s19profile a
s19profile b
NEVER=$T06/never   # a gate nobody opens: a restarted session stays running and silent

s19script "$T06/s38c-start.events"
R=$(t6root s38stop)
s38stuck "$R" s38stop hang   # a node with its open PR #30 and no Fresh review, a live stand-in on a, a start-only log 300 s old
U=$s38_unit P=$s38_live_pid S=$(t6st "$R" s38stop)
extra_cleanup() { [ -z "${P:-}" ] || kill -CONT "$P" 2>/dev/null; }   # a stopped stand-in must take the trap's TERM
state_of() { sed 's/^.*) //' "/proc/$1/stat" 2>/dev/null | cut -c1; }
stopped() { kill -0 "$P" 2>/dev/null && [ "$(state_of "$P")" = T ]; }
same_session() { [ "$(cat "$U/session.pid" 2>/dev/null)" = "$P" ] && kill -0 "$P" 2>/dev/null; }   # the loop kept its one session
no_end() { ! grep -qE 'session N01 (ended|stopped by the loop)' "$S/status.log" 2>/dev/null; }
no_hold() {   # no cooldown or balance hold of a or b, no auth hold, no capacity.py hold call
	! s19rec "$R" a '"cooldown_until": [0-9]' && ! s19rec "$R" a '"balance_hold": true' &&
	! s19rec "$R" b '"cooldown_until": [0-9]' && ! s19rec "$R" b '"balance_hold": true' &&
	[ ! -e "$R/state/auth-hold/a" ] && [ ! -e "$R/state/auth-hold/b" ] &&
	! grep -qF -- "$R hold " "$T06/cap.log" 2>/dev/null
}
first_is() { [ "$(s19first "$1" "$2")" = "$3" ]; }   # first_is NAME ID PROFILE: the first fake-harness start of the unit ran under PROFILE

kill -STOP "$P"   # stopped before the loop's first check: the log is 300 s silent, so only the T state keeps it from a hang
wait_until 5 stopped   # the state becomes T a moment after SIGSTOP
t6ok "S38-AC-4: premise: the session is live and in the stopped state T before the loop starts (s38stop)" stopped

s19sloop "$R" s38stop SCHED_HANG=8 T06_HOLD_START="$NEVER" FAKE_HARNESS_SCRIPT="$T06/s38c-start.events" USAGE_PROBE=0

hbwait "$S" 4   # the loop ran its first tick and more: a hang check ran while the process was stopped
t6ok "S38-AC-4: a process stopped (T) past SCHED_HANG is not stopped by the loop: still live and in state T (s38stop)" stopped
t6ok "S38-AC-4: ... its session.pid still names that stand-in: the loop kept its one session (s38stop)" same_session
t6ok "S38-AC-4: ... the loop wrote no end for it (s38stop)" no_end
t6ok "S38-AC-4: ... and nothing is held: no cooldown or balance hold for a or b, no auth hold, no capacity.py hold call (s38stop)" no_hold

CONT_AT=$(date +%s)
kill -CONT "$P"
# the next hang check is at most max(5, SCHED_HANG / 20) = 5 s away, well inside SCHED_HANG's 8 s: with the window
# started over at the resume it must not stop the session. Wait past the cadence (a time condition, not a fixed sleep).
after_gap() { [ "$(date +%s)" -ge $((CONT_AT + 6)) ]; }
wait_until 15 after_gap
t6ok "S38-AC-4: after the process runs again its silence window starts over: the first check after the resume does not stop it (s38stop)" same_session
t6ok "S38-AC-4: ... and writes no end for it yet (s38stop)" no_end

DL=$(($(date +%s) + 40))
dl grep -qE 'N01.*[Hh]ang' "$S/status.log"
t6ok "S38-AC-4: a session that then stays silent for SCHED_HANG is a hang (s38stop)" grep -qE 'N01.*[Hh]ang' "$S/status.log"
t6ok "S38-AC-4: ... the status line says the start is counted, S38-AC-2's rule (s38stop)" grep -qE 'N01.*[Hh]ang.*[Ss]tart (is |stays )?counted' "$S/status.log"
t6ok "S38-AC-4: ... and that no profile is held (s38stop)" grep -qE 'N01.*[Hh]ang.*no profile' "$S/status.log"
dl first_is s38stop N01 a
t6ok "S38-AC-4: ... the unit restarts on a, the first eligible profile (s38stop)" first_is s38stop N01 a
hbwait "$S" 1
t6ok "S38-AC-4: ... no profile is in a cooldown or any hold, and no capacity.py hold was asked (s38stop)" no_hold
t6done
