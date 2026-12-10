#!/bin/bash
# S19 slice B (S19-AC-1, S19-AC-8): the settings and the selection before every start. Every loop has a root of its own and all
# run at the same time; the fixture is testdata/lib/loop-s19.sh (on loop-t06.sh).
#   AC-1: with both settings SCHED_PROFILE must be the first entry of SCHED_PROFILES, else the loop exits 2 with a message that
#         names both settings; an unknown name in either setting exits 2 naming it; with only SCHED_PROFILE the order is that one
#         profile (no failover: a held a starts nothing on b); every start takes the first eligible profile of the order, records
#         it in the unit's `profile` and in the last line of `profiles` ("<time> <profile>"), runs under it (the fake harness's
#         call log) and names it in the start's status line ("..., profile a").
#   AC-8: with neither setting a unit starts on the built-in profile as today: run-session.sh is given no SCHED_PROFILE and
#         capacity.py is never called. (The priority pair, a priority unit passing a soft hold and not a hard one, is T06's:
#         loop-t06*.test.sh and capacity.test.sh; no helper makes it cheap here.)
#   sh scheduler/loop-s19-failover.test.sh
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"

R1=$(t6root o1) R2=$(t6root o2) R3=$(t6root o3) R4=$(t6root o4) R5=$(t6root o5) RX1=$(t6root x1) RX2=$(t6root x2) RX3=$(t6root x3)
s19profile a
s19profile b
s19profile c
t6cap "$R2" hold --profile a --kind balance 2>/dev/null
t6cap "$R3" hold --profile a --kind balance 2>/dev/null
t6cap "$R3" hold --profile b --kind balance 2>/dev/null
t6cap "$R4" hold --profile a --kind balance 2>/dev/null

s19loop "$R1" fo1 SCHED_PROFILE=a SCHED_PROFILES=a,b,c USAGE_PROBE=0
s19loop "$R2" fo2 SCHED_PROFILES=a,b,c USAGE_PROBE=0
s19loop "$R3" fo3 SCHED_PROFILES=a,b,c USAGE_PROBE=0
s19loop "$R4" fo4 SCHED_PROFILE=a USAGE_PROBE=0
s19loop "$R5" fo5
s19exit "$RX1" bad1 SCHED_PROFILE=b SCHED_PROFILES=a,b
s19exit "$RX2" bad2 SCHED_PROFILES=a,nosuch
s19exit "$RX3" bad3 SCHED_PROFILE=nosuch
DL=$(($(date +%s) + 40))

t6quiet fo4 5
# fo4: SCHED_PROFILE=a alone, a held: nothing starts on b (no failover); then a is freed and the unit starts on a
f4_quiet=0
[ "$(t6starts fo4)" = 0 ] && f4_quiet=1
t6cap "$R4" refresh --profile a 2>/dev/null

ge1() { [ "$(t6starts "$1")" -ge 1 ]; }
first_is() { [ "$(s19first "$1" "$2")" = "$3" ]; }   # first_is NAME ID PROFILE
unit_on() {   # unit_on ROOT NAME PROFILE: the unit's profile file, the last line of its profiles and its start's status line say PROFILE
	local u; u=$(s19unit "$1" "$2" N01)
	[ "$(cat "$u/profile" 2>/dev/null)" = "$3" ] && [ "$(s19lastprof "$u")" = "$3" ] &&
		grep -qE "started N01 .*, profile $3([;,]|\$)" "$(t6st "$1" "$2")/status.log"
}
bad_exit() {   # bad_exit NAME: exit 2 (the loop ended)
	[ -n "$(s19rc "$1")" ] || return 1
	[ "$(s19rc "$1")" = 2 ]
}
names() { grep -Eq -- "$2" "$T06/$1.out"; }   # names NAME REGEX: the loop's output matches
rc_ready() { [ -n "$(s19rc "$1")" ]; }
all_rc() { rc_ready bad1 && rc_ready bad2 && rc_ready bad3; }

echo "== S19-AC-1: the first eligible profile of the order takes every start"
t6ok "S19-AC-1: SCHED_PROFILES=a,b,c with SCHED_PROFILE=a (its first entry): the loop runs and the unit starts on a (fo1)" dl first_is fo1 N01 a
t6ok "S19-AC-1: that start's unit profile file, last profiles line and status line name a (fo1)" unit_on "$R1" fo1 a
t6ok "S19-AC-1: a held on a balance hold: the next start takes b (fo2)" dl first_is fo2 N01 b
t6ok "S19-AC-1: ... and its profile file, profiles line and status line name b (fo2)" unit_on "$R2" fo2 b
t6ok "S19-AC-1: a and b held: the next start takes c (fo3)" dl first_is fo3 N01 c
t6ok "S19-AC-1: ... and its profile file, profiles line and status line name c (fo3)" unit_on "$R3" fo3 c
t6ok "S19-AC-1: only SCHED_PROFILE=a, a held: five ticks start nothing on b (no failover) (fo4)" [ "$f4_quiet" = 1 ]
t6ok "S19-AC-1: ... and once a is free the unit starts on a (fo4)" dl first_is fo4 N01 a
echo "== S19-AC-1: a setting that does not fit exits 2 with a message"
wait_until 10 all_rc   # the loops that refuse their settings exit at once; one that runs on is not waited for longer
t6ok "S19-AC-1: SCHED_PROFILE=b with SCHED_PROFILES=a,b (b is not the first entry) exits 2 (bad1)" bad_exit bad1
t6ok "S19-AC-1: ... the message names SCHED_PROFILES (bad1)" names bad1 'SCHED_PROFILES'
t6ok "S19-AC-1: ... and names SCHED_PROFILE as well (bad1)" names bad1 'SCHED_PROFILE([^S]|$)'
t6ok "S19-AC-1: an unknown name in SCHED_PROFILES (a,nosuch) exits 2 (bad2)" bad_exit bad2
t6ok "S19-AC-1: ... the message names nosuch (bad2)" names bad2 'nosuch'
t6ok "S19-AC-1: an unknown SCHED_PROFILE exits 2, naming it (bad3)" sh -c "[ \"\$(cat '$T06/bad3.rc')\" = 2 ] && grep -q nosuch '$T06/bad3.out'"

echo "== S19-AC-8: with neither setting the unit starts on the built-in profile as today"
t6ok "S19-AC-8: no SCHED_PROFILE and no SCHED_PROFILES: the unit starts, with no SCHED_PROFILE (fo5)" dl first_is fo5 N01 -
t6ok "S19-AC-8: ... and capacity.py is never called (fo5)" t6capless "$R5"
t6done
