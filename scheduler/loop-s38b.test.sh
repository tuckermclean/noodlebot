#!/bin/bash
# S38 slice 3 (S38-AC-3): a hang whose log holds a provider_error keeps that kind's handling and names the provider (the
# start given back, the profile in a cooldown, the unit moved on), a node session with an open PR and no Fresh review
# stopped as a hang restarts on S38-AC-2's rule (its start counted, no profile held, a second hang in a row FAILED with
# no third start), and a PR with a Fresh review at its head is left as it is (stopped, its end 'with a PR', no stranded
# marker, no restart, no hold, no FAILED). The fixtures are loop-s19-error.sh's fake harness (T06_HOLD_START keeps each
# session running silent), loop-s19.sh's s19strand/s19sfk world and loop-s38.sh's s38stuck.
#   sh scheduler/loop-s38b.test.sh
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
NEVER=$T06/never   # a gate nobody opens: a session restarted under T06_HOLD_START stays running and silent

profs_pre() { case "$(s19profs "$1") " in "$2 "*) return 0 ;; esac; return 1; }   # profs_pre NAME "a b": its first starts ran under those
first_is() { [ "$(s19first "$1" "$2")" = "$3" ]; }   # first_is NAME ID PROFILE: the first fake-harness start of the unit ran under PROFILE
held_call() { s19holdcalls "$1" | grep -qxF -- "$2"; }   # held_call ROOT "hold --profile a --kind cooldown": that capacity.py hold was asked
no_until() { ! s19holdcalls "$1" | grep -q -- '--until'; }
no_hold() {   # no_hold ROOT: no cooldown or balance hold of a or b, no auth hold, no capacity.py hold call
	! s19rec "$1" a '"cooldown_until": [0-9]' && ! s19rec "$1" a '"balance_hold": true' &&
	! s19rec "$1" b '"cooldown_until": [0-9]' && ! s19rec "$1" b '"balance_hold": true' &&
	[ ! -e "$1/state/auth-hold/a" ] && [ ! -e "$1/state/auth-hold/b" ] &&
	! grep -qF -- "$1 hold " "$T06/cap.log" 2>/dev/null
}

# ---- S38-AC-3 (1): a hang whose log holds a provider_error (kind server, then silence) keeps S19-AC-3's handling. The
# fake harness replays a start and a provider_error on each start, then waits silent for a gate nobody opens; SCHED_HANG
# (3 s) stops it as a hang. Its kind's handling gives the start back, holds a in a cooldown and moves the unit to b.
s19script "$T06/s38b-perr.events" server null
R1=$(t6root s38perr)
s19eloop "$R1" s38perr "$T06/s38b-perr.events" 0 SCHED_PROFILES=a,b SCHED_HANG=3 T06_HOLD_START="$NEVER" USAGE_PROBE=0
U1=$(s19unit "$R1" s38perr N01) S1=$(t6st "$R1" s38perr)
premise1() { [ "$(s19profs s38perr | cut -d' ' -f1)" = a ] && grep -q '"type":"provider_error","kind":"server"' "$U1/events.jsonl" 2>/dev/null; }
wait_until 20 premise1
t6ok "S38-AC-3: premise: the session started on a and its log holds a provider_error of kind server (s38perr)" premise1

# ---- S38-AC-3 (2): a node session with an open PR and no Fresh review (s19strand normal, none), its dead session
# replaced by a live stand-in on a with a start-only log backdated 300 s (s38stuck hang), is stopped as a hang. Its start
# stays counted, no profile is held, and it restarts on a, the first eligible profile. The restarted session replays a
# start alone and waits silent, so a second hang in a row writes FAILED and no third start follows.
s19script "$T06/s38b-start.events"
R2=$(t6root s38pr)
s38stuck "$R2" s38pr hang
U2=$s38_unit P2=$s38_live_pid S2=$(t6st "$R2" s38pr)
s19sloop "$R2" s38pr SCHED_HANG=3 T06_HOLD_START="$NEVER" FAKE_HARNESS_SCRIPT="$T06/s38b-start.events" USAGE_PROBE=0
premise2() { [ -n "$P2" ] && kill -0 "$P2" 2>/dev/null && [ ! -e "$U2/session.rc" ] && [ ! -e "$U2/FAILED" ] &&
	! grep -q '"type":"result"' "$U2/session.jsonl" 2>/dev/null && ! grep -q provider_error "$U2/events.jsonl" 2>/dev/null; }
hang_lines() {   # the first hang: the loop says a hang, its start counted and no profile held
	grep -qE 'N01.*[Hh]ang.*[Ss]tart (is |stays )?counted' "$S2/status.log" 2>/dev/null &&
	grep -qE 'N01.*[Hh]ang.*no profile' "$S2/status.log" 2>/dev/null; }
first_restart() { [ "$(cat "$U2/starts" 2>/dev/null)" = 2 ] && [ ! -e "$U2/FAILED" ]; }
wait_until 20 premise2
t6ok "S38-AC-3: premise: a live session of N01, silent, no final result and no provider_error in its log (s38pr)" premise2

# ---- S38-AC-3 (2b): the same PR world with a Fresh review at the PR's head (s19sfk head) is left as it is: the loop
# stops the hang, its end is a PR's end (no stranded marker), and it restarts nothing and holds nothing. A behaviour
# that already holds, so it passes before and after the change.
R3=$(t6root s38rev)
s38stuck "$R3" s38rev hang
U3=$s38_unit P3=$s38_live_pid HEAD3=$s19head
s19sfk s38rev head   # a `Fresh review (approve) at <N01's head>` comment on PR #30
s19sloop "$R3" s38rev SCHED_HANG=3 T06_HOLD_START="$NEVER" FAKE_HARNESS_SCRIPT="$T06/s38b-start.events" USAGE_PROBE=0
S3=$(t6st "$R3" s38rev)
review_at_head() { grep -q 'Fresh review' "$T06/fk/s38rev/comments.json" 2>/dev/null && grep -q "$HEAD3" "$T06/fk/s38rev/comments.json" 2>/dev/null; }
t6ok "S38-AC-3: premise: the PR's comments hold a Fresh review at its head (s38rev)" review_at_head

DL=$(($(date +%s) + 40))

# ---- S38-AC-3 (1)'s waits and checks
dl profs_pre s38perr "a b"
t6ok "S38-AC-3: a hang with a provider_error in its log: the first start ran on a and the next on b (s38perr)" profs_pre s38perr "a b"
t6ok "S38-AC-3: ... a is put in a cooldown: a hold --profile a --kind cooldown call with no --until (s38perr)" held_call "$R1" "hold --profile a --kind cooldown"
t6ok "S38-AC-3: ... no hold call carries --until (the error names no retry) (s38perr)" no_until "$R1"
two_ends() { [ "$(grep -cE 'N01.*([Hh]ang|provider error)' "$S1/status.log" 2>/dev/null)" -ge 2 ]; }
dl two_ends
t6ok "S38-AC-3: the end of the hang names the provider error (server), as S19-AC-3's provider end does (s38perr)" \
	grep -qE 'N01.*provider[_ ]error.*server' "$S1/status.log"
t6ok "S38-AC-3: the start is given back: starts is 0 (s38perr)" [ "$(cat "$U1/starts" 2>/dev/null)" = 0 ]
t6ok "S38-AC-3: no FAILED is written (s38perr)" [ ! -e "$U1/FAILED" ]

# ---- S38-AC-3 (2)'s waits and checks
dl first_is s38pr N01 a
wait_until 20 first_restart   # starts 2 before the second hang, which resets it when it writes FAILED
t6ok "S38-AC-3: a hang of a PR with no Fresh review: the status line says a hang, its start counted and no profile held (s38pr)" hang_lines
t6ok "S38-AC-3: ... the unit restarts on a, the first eligible profile (s38pr)" first_is s38pr N01 a
t6ok "S38-AC-3: ... the status log says it started on profile a (s38pr)" t6logq "$S2" 'started N01 .*profile a'
t6ok "S38-AC-3: ... the old start stays counted: starts is 2 after the restart, not 1 (s38pr)" first_restart
t6ok "S38-AC-3: ... no profile is in a cooldown or any hold, and no capacity.py hold was asked (s38pr)" no_hold "$R2"
dl test -e "$U2/FAILED"
hbwait "$S2" 1   # one more tick: a third start, were one coming, would show by now
t6ok "S38-AC-3: ... a second hang in a row writes FAILED, as S38-AC-2's rule has it (s38pr)" test -e "$U2/FAILED"
t6ok "S38-AC-3: ... and no third start follows: one fake-harness start only (s38pr)" [ "$(s19ncalls s38pr)" = 1 ]

# ---- S38-AC-3 (2b)'s waits and checks
end_with_pr() { grep -qE 'session N01 ended \(rc [^)]*\) with a PR' "$S3/status.log" 2>/dev/null; }
dl end_with_pr
hbwait "$S3" 2   # two more ticks: a restart or a hold the end might still make would show by now
t6ok "S38-AC-3: a PR with a Fresh review at its head, stopped as a hang: the end is 'ended ... with a PR' (s38rev)" end_with_pr
t6ok "S38-AC-3: ... no stranded marker and no stopped marker: the PR's end removes them (s38rev)" [ ! -e "$U3/stranded" ] && [ ! -e "$U3/stopped" ]
t6ok "S38-AC-3: ... the loop stopped the session it left as it is: its session.pid is cleared (s38rev)" [ ! -e "$U3/session.pid" ]
t6ok "S38-AC-3: ... the unit is not started again: no fake-harness start (s38rev)" [ "$(s19ncalls s38rev)" = 0 ]
t6ok "S38-AC-3: ... no profile is held: no cooldown or balance hold for a or b, no auth hold, no capacity.py hold call (s38rev)" no_hold "$R3"
t6ok "S38-AC-3: ... no FAILED (s38rev)" [ ! -e "$U3/FAILED" ]
t6done
