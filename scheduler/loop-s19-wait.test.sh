#!/bin/bash
# S19 slice B (S19-AC-6, S19-AC-7, S19-AC-10): the loop with no profile to start on, a loop stopped and started again, and a
# loop that starts with an unavailable profile. Each loop has a root of its own and all run at the same time; the "nothing
# happened" checks wait for the ticks of all of them together (t6quiet). The fixture is testdata/lib/loop-s19.sh (on
# loop-t06.sh).
#   AC-6: every profile ineligible (a balance hold on each): five ticks, no unit started, no turn taken (turn.py ask or took),
#         `starts` unchanged, no FAILED, one status line for the streak naming each profile's reason, and the report's start
#         clause says the unit waits for an inference profile; then one profile is freed and the unit starts at its turn, on it.
#   AC-7: a loop stopped and started again while a unit runs takes the session over (not restarted, profile unchanged), and its
#         next start reads the persisted record: a cooldown set on a between the two loops still holds.
#   AC-10: SCHED_PROFILES=na,b with na's credential missing: the loop starts, says once that na is unavailable, marks it in the
#         record and starts on b; only SCHED_PROFILE=na with no credential exits 2; every profile unavailable: the loop starts and
#         holds, one status line with the reasons, and starts the unit once a credential is made.
#   sh scheduler/loop-s19-wait.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"

NOW=$(date +%s)
RW=$(t6root w) RR=$(t6root r) RN=$(t6root n) RU=$(t6root u) RE=$(t6root e)
s19profile a
s19profile b
s19profile_nocred na
s19profile_nocred nu1
s19profile_nocred nu2

t6cap "$RW" hold --profile a --kind balance 2>/dev/null
t6cap "$RW" hold --profile b --kind balance 2>/dev/null
s19loop "$RW" wt SCHED_PROFILES=a,b SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0
s19loop "$RN" nc SCHED_PROFILES=na,b USAGE_PROBE=0
s19loop "$RU" au SCHED_PROFILES=nu1,nu2 SCHED_RAMP=1 SCHED_START_GAP=1 USAGE_PROBE=0
s19exit "$RE" pin SCHED_PROFILE=na
# the restart: the unit N01 runs on b (a stand-in session), the first loop takes it over
s19live "$RR" rs N01 b
sess=$t6live_pid
s19loop "$RR" rs SCHED_PROFILES=a,b USAGE_PROBE=0
loop1=$t6pid
SW=$(t6st "$RW" wt) SN=$(t6st "$RN" nc) SU=$(t6st "$RU" au) SR=$(t6st "$RR" rs)
UW=$(s19unit "$RW" wt N01) UN=$(s19unit "$RN" nc N01) UU=$(s19unit "$RU" au N01) UR=$(s19unit "$RR" rs N01)

# ---- wait: everything under its refusal for five ticks
t6quiet wt 5; t6quiet au 5; t6quiet nc 5; t6quiet rs 3
nostart() { [ "$(t6starts "$1")" = 0 ] && [ "$(cat "$2/starts" 2>/dev/null || echo 0)" = 0 ] && [ -z "$(ls "$3"/node/*/FAILED 2>/dev/null)" ]; }
noturn() { [ "$(s19turns "$1")" = 0 ] && [ ! -e "$1/state/starts.json" ]; }
oneline() { [ "$(t6logn "$1" "$2")" = 1 ]; }   # oneline STATE REGEX: one status line for the streak has all the reasons (the wording is the loop's)
w_nostart=0 w_noturn=0 w_oneline=0 w_clause=0 u_nostart=0 u_oneline=0 u_alive=0 n_once=0
nostart wt "$UW" "$SW" && w_nostart=1
noturn "$RW" && w_noturn=1
oneline "$SW" '\ba\b.*balance hold.*\bb\b.*balance hold' && w_oneline=1
s19clause "$RW" wt N01 | grep -q 'inference profile' && w_clause=1
nostart au "$UU" "$SU" && [ "$(s19turns "$RU")" = 0 ] && u_nostart=1
oneline "$SU" 'nu1.*credential.*nu2.*credential' && u_oneline=1
t6logq "$SU" 'loop started' && u_alive=1
[ "$(t6logn "$SN" '\bna\b.*unavailable|unavailable.*\bna\b')" = 1 ] && n_once=1
# a is held, b is freed: the unit starts at its turn, on b
t6cap "$RW" refresh --profile b 2>/dev/null
# the restart: the first loop is stopped, a cooldown is held on a, the loop is started again
r_took1=0
[ "$(t6starts rs)" = 0 ] && kill -0 "$sess" 2>/dev/null && [ "$(cat "$UR/profile" 2>/dev/null)" = b ] && [ "$(cat "$UR/session.pid")" = "$sess" ] && r_took1=1
s19stop "$loop1"
t6cap "$RR" hold --profile a --kind cooldown --until $((NOW + 7200)) 2>/dev/null
s19loop "$RR" rs SCHED_PROFILES=a,b USAGE_PROBE=0
hbwait "$SR" 3
r_took2=0
[ "$(t6starts rs)" = 0 ] && kill -0 "$sess" 2>/dev/null && [ "$(cat "$UR/profile" 2>/dev/null)" = b ] && [ "$(cat "$UR/session.pid")" = "$sess" ] && r_took2=1
kill "$sess" 2>/dev/null   # the session ends: the loop starts the unit again, from the record (a is cooling)
t6key nu1
# DL is a limit, not a sleep: each start check below ends as soon as its start is seen. One bound of 60 s is counted from the
# last state change of the group (nu1's credential, here): the starts of wt (b freed, the refresh above), rs (the session ends,
# the kill above), nc and au wait under it. The five-tick waits above take 30 s or more under load, so a bound set before them (+40 at the top
# of the file) left these starts 0-10 s (S19 #380). The deadline is one for all four starts: au gets 60 s after its state change,
# and the measured starts of wt (22-41 s after its loop start under load) fit well inside it.
DL=$(($(date +%s) + 60))
ge1() { [ "$(t6starts "$1")" -ge 1 ]; }
onlyb() { ! grep -E " start [^ ]*/state/$1/node/" "$T06/$1.calls" | awk '{print $4}' | grep -qvx b; }
first_is() { [ "$(s19first "$1" "$2")" = "$3" ]; }      # first_is NAME ID PROFILE
unit_on_used() { unit_on "$1" "$2" && used "$1"; }
nc_started() { t6logq "$SN" 'loop started' && dl first_is nc N01 b; }
au_holds() { [ "$u_alive" = 1 ] && [ "$u_nostart" = 1 ]; }
au_line() { [ "$u_oneline" = 1 ]; }
unit_on() { [ "$(cat "$1/profile" 2>/dev/null)" = "$2" ] && [ "$(awk '{print $2}' "$1/profiles" 2>/dev/null | head -n 1)" = "$2" ]; }
used() { [ "$(cat "$1/starts" 2>/dev/null || echo 0)" -ge 1 ]; }
pin_exit() { [ "$(s19rc pin)" = 2 ] && grep -q 'na' "$T06/pin.out"; }
rc_ready() { [ -n "$(s19rc pin)" ]; }

echo "== S19-AC-6: no eligible profile: no start, no turn, one line, the report says so; a freed profile starts the unit"
t6ok "S19-AC-6: both profiles under a balance hold: five ticks start no unit, use no start and write no FAILED (wt)" [ "$w_nostart" = 1 ]
t6ok "S19-AC-6: no turn is taken (no turn.py ask or took, no start record) while no profile is eligible (wt)" [ "$w_noturn" = 1 ]
t6ok "S19-AC-6: five ticks with no eligible profile leave one status line, which names each profile with its reason (a, b: balance hold) (wt)" [ "$w_oneline" = 1 ]
t6ok "S19-AC-6: the report's start clause for the unit says it waits for an inference profile (wt)" [ "$w_clause" = 1 ]
t6ok "S19-AC-6: once b is freed (capacity.py refresh) the unit starts at its turn (wt)" dl ge1 wt
t6ok "S19-AC-6: the unit starts on b, the profile freed: the harness call (wt)" first_is wt N01 b
t6ok "S19-AC-6: the unit's profile and its profiles record say b, and its start is counted (wt)" unit_on_used "$UW" b

echo "== S19-AC-7: a loop stopped and started again takes the running session over and selects from the record"
t6ok "S19-AC-7: the first loop takes over the stand-in session of the unit: no start, the session lives, its profile is b (rs)" [ "$r_took1" = 1 ]
t6ok "S19-AC-7: the loop started again takes the session over: no start, the same session, its profile still b (rs)" [ "$r_took2" = 1 ]
t6ok "S19-AC-7: once the session ends the unit starts again (rs)" dl ge1 rs
t6ok "S19-AC-7: every start after the restart takes b: the cooldown on a, held before the restart, still holds (rs)" onlyb rs

echo "== S19-AC-10: an unavailable profile does not stop the loop; a pinned one does; all unavailable holds with the reasons"
t6ok "S19-AC-10: SCHED_PROFILES=na,b with na's credential missing: the loop starts and the unit starts on b (nc)" nc_started
t6ok "S19-AC-10: the loop says once that na is unavailable (nc)" [ "$n_once" = 1 ]
t6ok "S19-AC-10: na is marked unavailable in the capacity record (credential) (nc)" s19rec "$RN" na 'credential|unavailable'
wait_until 10 rc_ready
t6ok "S19-AC-10: only SCHED_PROFILE=na with no credential exits 2 as today, naming na (pin)" pin_exit
t6ok "S19-AC-10: every profile unavailable: the loop starts (it does not exit) and starts no unit (au)" au_holds
t6ok "S19-AC-10: it holds the unit with one status line that names each profile's reason (au)" au_line
t6ok "S19-AC-10: once nu1's credential is made the unit starts, on nu1 (au)" dl first_is au N01 nu1

# ---- slice B rework: the unavailable line leaks no credential; a stale capacity record is no order; a name listed twice is said once
# One more loop (sd), started here and waited for once; the stale-record case (sr) calls report.py on a state folder made by hand.
RD=$(t6root d) RS=$(t6root s)
s19profile sk TOKEN_FILE=sk-S19-SECRETVALUE-4711   # a key pasted where a path belongs: the profile reader cannot read it as a path
s19profile_nocred sp                               # a path that cannot be read: $T06/key-sp
s19loop "$RD" sd SCHED_PROFILES=sk,sk,sp,b USAGE_PROBE=0
SD=$(t6st "$RD" sd)
t6cap "$RS" hold --profile a --kind balance 2>/dev/null
t6cap "$RS" hold --profile b --kind balance 2>/dev/null
mkdir -p "$RS/state/sr"
sr_clause=$(s19clause "$RS" sr N01)
# DL is a limit, not a sleep: the sd unit's start ends the wait as soon as it is seen (6-8 s under load); 40 s leaves room on a
# loaded runner (S19 #380).
DL=$(($(date +%s) + 40))
dl first_is sd N01 b   # the loop started and its unit runs on b: the unavailable lines were written before
hbwait "$SD" 2
said() { [ "$(t6logn "$SD" "\\b$1\\b.*unavailable|unavailable.*\\b$1\\b")" -ge 1 ]; }   # the line exists: a leak check cannot pass for want of a line
once() { [ "$(t6logn "$SD" "\\b$1\\b.*unavailable|unavailable.*\\b$1\\b")" = 1 ]; }
nosecret() { said sk && ! grep -qF -e SECRETVALUE -e sk-S19 "$SD/status.log" "$T06/sd.out"; }
nopath() { said sp && ! grep -qF -e key-sp "$SD/status.log" "$T06/sd.out"; }
stale_quiet() { [ -n "$sr_clause" ] && ! printf '%s\n' "$sr_clause" | grep -q 'inference profile'; }
echo "== S19 slice B rework: no credential in the unavailable line, no clause from a stale record, one line a name"
t6ok "S19-AC-10: SCHED_PROFILES=sk,sk,sp,b: the loop starts and the unit starts on b (sd)" first_is sd N01 b
t6ok "S19-AC-10/principle 4: no credential text, as a path or a value, is in the status log or the output when sk's key is unreadable as a path (sd)" nosecret
t6ok "S19-AC-10/principle 4: the unavailable line for sp names the profile and a reason, not the path of its credential file (sd)" nopath
t6ok "S19-AC-10: a profile listed twice (sk,sk) is said unavailable once (sd)" once sk
t6ok "S19-AC-10: sp, listed once, is said unavailable once (sd)" once sp
t6ok "S19-AC-6: a stale capacity record (every profile refused) beside a loop with no SCHED_PROFILE or SCHED_PROFILES gives no 'inference profile' clause (sr)" stale_quiet
t6done
