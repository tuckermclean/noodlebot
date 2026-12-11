#!/bin/bash
# T09 (the last Risk: a paused session's capacity claim, T06, stays held across the pause, as across S06's resume): with a profile (SCHED_PROFILE, so
# capacity.py keeps a claim per session, keyed by the unit's state folder) and SCHED_MACHINE_MAX=2, plain nodes A01 and B01 run (B01 younger) and the
# owner labels the issue of N01 noodlebot-priority-no-throttle: B01 is paused and N01 starts. While A01 and N01 fill the machine budget, turn.py took
# refuses B01's resume (exit 3, "waits to resume ... (machine budget)"): B01 stays paused and its claim on the profile is still in the capacity
# record (capacities.json). When N01's session ends B01 is resumed, and the claim is still there.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh and loop-t09.sh). One loop over its own repository o/t9c.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
unset SCHED_MAX SCHED_MACHINE_MAX SCHED_PROFILE SCHED_PROFILES
. "$src/testdata/lib/loop-t09.sh"

t=t9c
t5new $t "A01:0 B01:0 N01:51"
t5issue $t 51 ""
t9claude $t
t5open $t
mkdir -p "$HOME/.config/noodlebot/profiles"
printf 'stand-in\n' >"$T9/key"
printf '%s\n' AUTH=api-key "TOKEN_FILE=$T9/key" BASE_URL=http://profile.invalid >"$HOME/.config/noodlebot/profiles/pc"
t5loop $t SCHED_MACHINE_MAX=2 SCHED_PROFILE=pc
sd=$(t5state $t); bsd=$(t9sd $t B01); asd=$(t9sd $t A01); nsd=$(t9sd $t N01)
cap=$T5/$t/data/state/capacities.json
# claimed <folder>: the capacity record holds a claim on profile pc under the folder's name (capacity.py's claim key is the unit's folder)
claimed() { python3 -I -c '
import json, sys
try: d = json.load(open(sys.argv[1]))
except (OSError, ValueError): sys.exit(1)
sys.exit(0 if sys.argv[2] in d.get("profiles", {}).get("pc", {}).get("claims", {}) else 1)' "$cap" "$1"; }

t5ok $t "T09 setup: A01's session runs" wait_until 15 t9have up.A01
t5ok $t "T09 setup: B01's session runs after A01's" wait_until 15 t9have up.B01
wait_ticks 2 "$sd"
t5ok $t "T09 setup: the machine budget (2) is full: N01 has not started" t5notran $t N01
t5ok $t "T09 setup: B01's session.pid is younger than A01's" test "$bsd/session.pid" -nt "$asd/session.pid"
t5ok $t "T09 setup: the capacity record holds B01's claim on pc while its session runs" claimed "$bsd"
t5ok $t "T09 setup: and A01's" claimed "$asd"

t9mark $t 51
t5ok $t "T09 setup: B01 is paused for N01 (its paused record names N01)" wait_until 20 sh -c "grep -q '^N01 ' '$bsd/paused' 2>/dev/null"
t5ok $t "T09 setup: B01's session processes are gone" wait_until 10 t9procs_gone B01
t5ok $t "T09 setup: N01's session starts" wait_until 10 t5ran $t N01
t5ok $t "T09 setup: the paused B01 still holds its claim on pc" claimed "$bsd"
# a refused resume: A01 and N01 fill the budget, so turn.py took refuses B01's resume (exit 3); the loop says it waits
t5ok $t "T09 setup: the loop's resume of B01 is refused by the machine budget (a 'waits to resume' line)" wait_until 15 sh -c "grep -q 'session B01 paused for N01 waits to resume.*machine budget' '$(t5log $t)'"
wait_ticks 3 "$sd"
t5ok $t "T09 setup: B01 is still paused and has no session" sh -c "[ -e '$bsd/paused' ] && [ ! -e '$bsd/session.pid' ] && [ ! -e '$T9/args.B01.2' ]"
t5ok $t "T09: B01's refused resume leaves its claim on pc in the capacity record (the claim stays held across the pause)" claimed "$bsd"

# the later resume still works, and the claim is still there
touch "$T9/end.N01"
t5ok $t "T09 setup: N01's session ends" wait_until 15 test -e "$nsd/session.rc"
t5ok $t "T09: B01 is resumed (claude --resume sid-B01) once the budget has room" wait_until 20 t9have args.B01.2 resumed-up.B01
t5ok $t "T09: node/B01/paused is gone" sh -c "[ ! -e '$bsd/paused' ] && [ -e '$bsd/paused.last' ]"
t5ok $t "T09: the capacity record still holds B01's claim on pc after the resume" claimed "$bsd"

loop_end
