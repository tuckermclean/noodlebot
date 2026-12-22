#!/bin/bash
# S19 slice D (S19-AC-3, S19-AC-11, S19-AC-12, S19-AC-14, loop half): the end handling of a provider failure, the start timeout and
# the hang check, an unknown failure, and the balance and auth holds. One loop each, every loop with a root of its own, all running at
# the same time; the fake harness's script says what a session does (testdata/lib/loop-s19-error.sh, on loop-s19.sh and loop-t06.sh).
#   pr   a session ends rc 1 with a provider_error and no PR: `rate` (retry 600) on a, `timeout` (no hint) on pb (COOLDOWN=120): the start
#        is given back (starts unchanged, no FAILED), the profile is put in a cooldown (`capacity.py hold --profile a --kind cooldown
#        --until <now+600>`; `hold --profile pb --kind cooldown` with no --until, the record's cooldown ending within 150 s, not the
#        default 300), the unit restarts on the next profile (the start's status line names pb); two in a row, no FAILED
#   bl   a balance error on a, an auth error on ka (COOLDOWN=2): `hold --profile a --kind balance`; the unit moves a -> ka; ka stays
#        ineligible past its cooldown while its credential file's mtime is the one recorded at the failure; then `capacity.py refresh
#        --profile a` (no credential change) and a touch of ka's credential file: the unit starts on a, then on ka
#   uk   a session that ends rc 1 with no provider_error and no PR: an ordinary failed start (starts grows, the same profile is taken
#        again, no hold at all), the second writes FAILED
#   st   a start with no `start` event within SCHED_START_TIMEOUT (3 s): stopped, start given back, profile in a cooldown, unit on b
#   hg   a running session whose raw log is silent for SCHED_HANG (4 s) with no live child: stopped as infrastructure, same effects
#   hc   the same silent session with a live child (`sleep 777`): not a hang;  hr: a session whose log grows: not a hang
#   bs   a session running on a, a balance hold put on a while it runs, ends with a successful result: the hold is cleared
# The status lines the loop is pinned to: a start "started N01 ... profile <name>"; an end "session N01 ... provider error ... start not
# counted"; a start timeout "N01 ... (no start event|start timeout|SCHED_START_TIMEOUT)"; a hang "N01 ... hang" (any case of the h).
#   sh scheduler/loop-s19-error.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|S19_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"
. "$src/testdata/lib/loop-s19-error.sh"

NOW=$(date +%s)
s19profile a
s19profile b
s19profile pb COOLDOWN=120
s19profile_nocred ka COOLDOWN=2; t6key ka
s19script "$T06/e-rate.events" rate 600
s19script "$T06/e-timeout.events" timeout null
s19script "$T06/e-balance.events" balance null
s19script "$T06/e-auth.events" auth null
s19script "$T06/e-start.events"
: >"$T06/e-none.events"
never=$T06/never gate=$T06/gate-bs
RP=$(t6root p) RB=$(t6root b) RU=$(t6root u) RS=$(t6root s) RH=$(t6root h) RC=$(t6root c) RG=$(t6root g) RV=$(t6root v)

s19eloop "$RP" pr "$T06/e-rate.events" 1 SCHED_PROFILES=a,pb S19_SCRIPTS="a=$T06/e-rate.events,pb=$T06/e-timeout.events" USAGE_PROBE=0
s19eloop "$RB" bl "$T06/e-balance.events" 1 SCHED_PROFILES=a,ka S19_SCRIPTS="a=$T06/e-balance.events,ka=$T06/e-auth.events" USAGE_PROBE=0
s19eloop "$RU" uk "$T06/e-start.events" 1 SCHED_PROFILES=a,b USAGE_PROBE=0
s19eloop "$RS" st "$T06/e-none.events" 0 SCHED_PROFILES=a,b SCHED_START_TIMEOUT=3 T06_HOLD_START="$never" USAGE_PROBE=0
s19eloop "$RH" hg "$T06/e-start.events" 0 SCHED_PROFILES=a,b SCHED_HANG=4 T06_HOLD_START="$never" USAGE_PROBE=0
s19eloop "$RC" hc "$T06/e-start.events" 0 SCHED_PROFILES=a,b SCHED_HANG=4 T06_HOLD_START="$never" S19_CHILD=1 USAGE_PROBE=0
s19eloop "$RG" hr "$T06/e-start.events" 0 SCHED_PROFILES=a,b SCHED_HANG=4 T06_HOLD_START="$never" S19_GROW=1 USAGE_PROBE=0
s19loop "$RV" bs FAKE_HARNESS_SCRIPT="$T06/s-node.events" T06_HOLD_START="$gate" SCHED_PROFILES=a,b USAGE_PROBE=0
DL=$(($(date +%s) + 60))
SP=$(t6st "$RP" pr) SB=$(t6st "$RB" bl) SU=$(t6st "$RU" uk) SS=$(t6st "$RS" st) SH=$(t6st "$RH" hg)
SC=$(t6st "$RC" hc) SG=$(t6st "$RG" hr) SV=$(t6st "$RV" bs)
UP=$(s19unit "$RP" pr N01) UB=$(s19unit "$RB" bl N01) UU=$(s19unit "$RU" uk N01)
US=$(s19unit "$RS" st N01) UH=$(s19unit "$RH" hg N01) UC=$(s19unit "$RC" hc N01) UG=$(s19unit "$RG" hr N01) UV=$(s19unit "$RV" bs N01)

profs_pre() { case "$(s19profs "$1") " in "$2 "*) return 0 ;; esac; return 1; }   # profs_pre NAME "a b": its first node starts ran under those
ncalls_ge() { [ "$(s19ncalls "$1")" -ge "$2" ]; }
perr_ends() { [ "$(grep -cE 'session N01 .*provider error.*start not counted' "$1/status.log" 2>/dev/null)" -ge "$2" ]; }   # perr_ends STATE N
cooling() { s19cooling "$1" "$2"; }
not_cooling() { ! cooling "$1" "$2"; }   # not_cooling ROOT PROFILE: the record has no cooldown for PROFILE
nofailed() { [ ! -e "$1/FAILED" ]; }
nostarts() { [ "$(cat "$1/starts" 2>/dev/null || echo 0)" = 0 ]; }
unit_pid() { cat "$1/session.pid" 2>/dev/null; }
pid_alive() { [ -n "$2" ] && [ "$(unit_pid "$1")" = "$2" ] && kill -0 "$2" 2>/dev/null; }   # pid_alive UNIT PID
until_ok() { s19holdcalls "$1" | awk -v p="$2" -v lo="$3" -v hi="$4" '$2 == "--profile" && $3 == p && $4 == "--kind" && $5 == "cooldown" && $6 == "--until" && $7 >= lo && $7 <= hi { f = 1 } END { exit !f }'; }
held_call() { s19holdcalls "$1" | grep -qxF -- "$2"; }   # held_call ROOT "hold --profile a --kind balance"
no_until() { ! s19holdcalls "$1" | grep -q -- '--until'; }
started_on() { t6logq "$1" "started N01 .*profile $2( |,|\$)"; }
gap_ge() { awk -v g="$(s19gap "$1" 1)" -v m="$2" 'BEGIN { exit !(g != "" && g + 0 >= m) }'; }
ncalls_is() { [ "$(s19ncalls "$1")" = "$2" ]; }
clean_unit() { nostarts "$1" && nofailed "$1"; }   # clean_unit UNIT: no start used, no FAILED
short_cooling() { python3 -I -c 'import json, sys, time
try:
    v = json.load(open(sys.argv[1] + "/state/capacities.json"))["profiles"][sys.argv[2]]["cooldown_until"]
except Exception:
    sys.exit(1)
sys.exit(0 if isinstance(v, (int, float)) and int(sys.argv[3]) <= v <= time.time() + 150 else 1)' "$1" "$2" "$NOW"; }   # short_cooling ROOT PROFILE: a cooldown set, ending within 150 s (not the default 300)
any_cooling() { grep -qE '"cooldown_until": [0-9]' "$1/state/capacities.json" 2>/dev/null; }
clean_st() { clean_unit "$US" && ncalls_is st 2; }
clean_hg() { [ -e "$UH/FAILED" ] && nostarts "$UH" && ncalls_is hg 2; }   # the second hang writes FAILED (starts reset to 0), no third start
quiet_hc() { ncalls_is hc 1 && nofailed "$UC" && ! any_cooling "$RC"; }
quiet_hr() { ncalls_is hr 1 && nofailed "$UG" && ! any_cooling "$RG"; }
no_cooling_u() { ! any_cooling "$RU"; }
no_hold_calls() { ! grep -qF -- "$1 hold " "$T06/cap.log" 2>/dev/null; }

# ---- the waits: every loop runs meanwhile, all share the one limit DL
wait_until 20 test -s "$UC/session.pid"; wait_until 20 test -s "$UG/session.pid"   # the sessions that must never be stopped: their pids now
pid_c=$(unit_pid "$UC") pid_g=$(unit_pid "$UG") size_g=$(stat -c %s "$UG/session.jsonl" 2>/dev/null || echo 0)
dl profs_pre bs "a"
# the balance hold put on a running session's profile; the session then ends with a result
t6cap "$RV" hold --profile a --kind balance >/dev/null 2>&1
hbwait "$SV" 2
bs_held=0
s19rec "$RV" a '"balance_hold": true' && pid_alive "$UV" "$(unit_pid "$UV")" && bs_held=1
t6gate "$gate"
dl profs_pre pr "a pb"; dl perr_ends "$SP" 2; dl cooling "$RP" pb
dl profs_pre bl "a ka"; dl perr_ends "$SB" 2
hbwait "$SB" 4   # past ka's cooldown (2 s): only its credential file can hold it now
bl_held=0
[ "$(s19ncalls bl)" = 2 ] && [ "$(s19profs bl)" = "a ka" ] && clean_unit "$UB" && bl_held=1
t6cap "$RB" refresh --profile a >/dev/null 2>&1   # the owner replenished: no credential changed
touch -d "@$(($(stat -c %Y "$T06/key-ka") + 100))" "$T06/key-ka"   # the credential file of ka changed
dl ncalls_ge bl 4
dl test -e "$UU/FAILED"; hbwait "$SU" 3
dl profs_pre st "a b"; dl cooling "$RS" b; hbwait "$SS" 2
dl profs_pre hg "a a"; dl test -e "$UH/FAILED"; hbwait "$SH" 2
# the sessions that must not be stopped: running on a since their first start, past twice the hang window
dl profs_pre hc "a"; dl profs_pre hr "a"
late() { [ "$(date +%s)" -ge $(($(s19first_at hc) + 11)) ]; }
s19first_at() { local t; t=$(grep -E " start [^ ]*/state/$1/node/N01 " "$T06/$1.calls" 2>/dev/null | head -n 1 | cut -d' ' -f1); echo "${t%.*}"; }
wait_until 25 late
dl s19rec "$RV" a '"balance_hold": false'

echo "== S19-AC-3: a provider error ends a session that made no PR or question: start given back, no FAILED, a cooldown, the next profile"
t6ok "S19-AC-3: rate with retry 600 on a: the first start ran on a, the next on pb (pr)" profs_pre pr "a pb"
t6ok "S19-AC-3: the second start's status line names profile pb (pr)" started_on "$SP" pb
t6ok "S19-AC-3: the end line says provider error and that the start is not counted (pr)" perr_ends "$SP" 1
t6ok "S19-AC-3: a is put in a cooldown until the retry hint: hold --profile a --kind cooldown --until <now+600> (pr)" until_ok "$RP" a $((NOW + 595)) $((NOW + 700))
t6ok "S19-AC-3: a hint-less error (timeout on pb): hold --profile pb --kind cooldown with no --until (COOLDOWN decides) (pr)" held_call "$RP" "hold --profile pb --kind cooldown"
t6ok "S19-AC-3: pb's cooldown in the record ends within its COOLDOWN of 120 s, not the default 300 (pr)" short_cooling "$RP" pb
t6ok "S19-AC-3: the capacity record has the cooldown of a (pr)" cooling "$RP" a
t6ok "S19-AC-3: two provider errors in a row write no FAILED and use no start: starts is 0 (pr)" clean_unit "$UP"
t6ok "S19-AC-3: an auth error on ka: the unit moved from a to ka (bl)" profs_pre bl "a ka"
t6ok "S19-AC-3: ka stays ineligible past its 2 s cooldown while its credential file is unchanged: no third start, no FAILED, starts 0 (bl)" [ "$bl_held" = 1 ]
t6ok "S19-AC-3: once ka's credential file changes the unit starts on ka again (bl)" profs_pre bl "a ka a ka"

echo "== S19-AC-11: an insufficient balance, a request timeout, a start with no start event, a hang: no start used, profile marked, unit moved"
t6ok "S19-AC-11: balance: hold --profile a --kind balance, and the unit's next start is on ka (bl)" held_call "$RB" "hold --profile a --kind balance"
t6ok "S19-AC-11: balance: the first start ran on a, the next on ka (bl)" profs_pre bl "a ka"
t6ok "S19-AC-11: balance: no FAILED, no start used (bl)" [ "$bl_held" = 1 ]
t6ok "S19-AC-11: timeout: the start on pb after a's rate error, pb marked with a cooldown call, no start used (pr)" profs_pre pr "a pb" && held_call "$RP" "hold --profile pb --kind cooldown" && clean_unit "$UP"
t6ok "S19-AC-11: start timeout: the first start ran on a and the next on b (st)" profs_pre st "a b"
t6ok "S19-AC-11: start timeout: the session was left its 3 s (the next start came 2.2 s or more after the first) (st)" gap_ge st 2.2
t6ok "S19-AC-11: start timeout: a and b are in a cooldown in the capacity record (st)" cooling "$RS" a
t6ok "S19-AC-11: start timeout: b too (st)" cooling "$RS" b
t6ok "S19-AC-11: start timeout: the status line says so (st)" t6logq "$SS" 'N01.*([Ss]tart timeout|no start event|SCHED_START_TIMEOUT)'
t6ok "S19-AC-11: start timeout: both starts given back (starts 0), no FAILED, and no third start (st)" clean_st
t6ok "S19-AC-11: hang: the first start ran on a and the next on a, the same first eligible profile (hg)" profs_pre hg "a a"
t6ok "S19-AC-11: hang: the session was left its SCHED_HANG of 4 s (the next start came 3.5 s or more after the first) (hg)" gap_ge hg 3.5
t6ok "S19-AC-11: hang: a is in no cooldown in the capacity record: the hang holds no profile (hg)" not_cooling "$RH" a
t6ok "S19-AC-11: hang: b too (hg)" not_cooling "$RH" b
t6ok "S19-AC-11: hang: the status line says so (hg)" t6logq "$SH" 'N01.*[Hh]ang'
t6ok "S19-AC-11: hang: the first start stays counted and the second hang writes FAILED (starts reset 0), no third start (hg)" clean_hg
t6ok "S19-AC-11: not a hang, a live child (premise): the silent session has a live sleep as a descendant (hc)" s19desc "$pid_c"
t6ok "S19-AC-11: a session with a live child is not a hang: still the same running session past twice SCHED_HANG (hc)" pid_alive "$UC" "$pid_c"
t6ok "S19-AC-11: a session with a live child: one start on a only, no cooldown, no FAILED (hc)" quiet_hc
t6ok "S19-AC-11: not a hang, a log that grew (premise): the raw log is bigger at the end than when the first start was seen (hr)" [ "$(stat -c %s "$UG/session.jsonl" 2>/dev/null || echo 0)" -gt "$size_g" ]
t6ok "S19-AC-11: a session whose log grew within the window is not a hang: still the same running session (hr)" pid_alive "$UG" "$pid_g"
t6ok "S19-AC-11: a session whose log grew: one start on a only, no cooldown, no FAILED (hr)" quiet_hr

echo "== S19-AC-12: a failure matching no provider kind is an ordinary failed start"
t6ok "S19-AC-12: the first failed start is ordinary: its end line says 'may start again' (uk)" t6logq "$SU" 'session N01 ended \(rc 1\).*no PR, no QUESTION.md; may start again'
t6ok "S19-AC-12: the unit is started again on a, the profile is not marked: both starts on a (uk)" profs_pre uk "a a"
t6ok "S19-AC-12: no cooldown or hold of any kind is asked of capacity.py (uk)" no_hold_calls "$RU"
t6ok "S19-AC-12: the record has no cooldown for a (uk)" no_cooling_u
t6ok "S19-AC-12: the second one writes FAILED (uk)" test -e "$UU/FAILED"
t6ok "S19-AC-12: and no third start follows (uk)" ncalls_is uk 2

echo "== S19-AC-14: a balance hold ends after refresh or a successful session; an auth hold waits for its credential file"
t6ok "S19-AC-14: after capacity.py refresh --profile a the unit starts on a again, with no credential changed (bl)" profs_pre bl "a ka a"
t6ok "S19-AC-14: an auth hold does not end by itself: ka waited past its cooldown, and started again once its credential file changed (bl)" [ "$bl_held" = 1 ] && profs_pre bl "a ka a ka"
t6ok "S19-AC-14: a balance hold put on a running session's profile is kept while it runs (bs)" [ "$bs_held" = 1 ]
t6ok "S19-AC-14: the session ends with a successful result: the hold on its profile is cleared (bs)" s19rec "$RV" a '"balance_hold": false'
t6done
