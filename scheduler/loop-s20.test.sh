#!/bin/bash
# S20 slice 2: the loop's work-scope gate (S20-AC-3, S20-AC-8, S20-AC-11). Part of the end-to-end test of
# scheduler/loop.sh (fixture: testdata/lib/loop-s20.sh).
#
# SCHED_SCOPE_ISSUES=319 over the fixture's graph: an in-scope node (Resolves #319), triage (#319), update (a
# CONFLICTING spec/triage-319-* PR), feedback (a node's PR) and adoption (scaffold issue #319) start; their
# out-of-scope counterparts (Resolves/Build issue #318, issue #318, spec/triage-318-*, a feedback PR), a node with no
# Resolves line and a RELEASE on an out-of-scope node do not start, take no turn, write no FAILED and keep their state,
# and one status line per unit says the scope holds it. A priority unit follows the same rule whether the throttle holds
# softly or the unit is ready. With the setting unset every unit starts as before; an empty or malformed setting holds
# every start with one line; a valid number beside an invalid token is used and the token ignored. S06's resume_idle
# obeys the scope with the start queue on (SCHED_RAMP=1) and off (SCHED_RAMP=0).
#
# Ten independent loops run at once, one repository each (the fixture's tags): the loop's slots, state and status log
# never touch another run. A condition waits for the thing it checks (wait_until, s20ticks); the "did not happen" checks
# run after two more ticks, not after a fixed sleep. All checks that must happen share one deadline, DL, so a missing
# subject fails each line quickly instead of waiting for every check.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
# the settings and runtime variables of a session (or a caller's shell) do not reach the loops (issue #393, as the S19 files)
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN

ck() { local name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }

# ---- the fixture: ten runs ----
for t in main hold ctl empty bad vx adin adout r1 r0; do s20new "$t"; done

# main: the in-scope and out-of-scope units of every kind, ready nodes and a node with no Resolves line (its Build issue
# is #319, which must not make it in scope). Branches: the feedback PRs' heads and the two CONFLICTING spec PRs.
s20repo main "I04:319 I01:319 O03:318 O02:318 N05:0" \
	"node/I01-first node/O02-followup-1 spec/triage-319-upd spec/triage-318-upd"
s20issue main 318 noodlebot
s20issue main 319 noodlebot
s20pr main 11 node/I01-first MERGEABLE
s20pr main 12 node/O02-followup-1 MERGEABLE
s20pr main 21 spec/triage-318-upd CONFLICTING
s20pr main 41 spec/triage-319-upd CONFLICTING
s20feedback main I01 11 node/I01-first
s20feedback main O02 12 node/O02-followup-1
M=$(s20state main)
mkdir -p "$M/node/N05" "$M/node/O03" "$M/issue/318" "$M/pr/21"
printf '319\n' >"$M/node/N05/issue"   # a node with no Resolves line: its recorded Build issue is out of scope
for p in node/N05 node/O03 node/O02 issue/318 pr/21; do echo kept >"$M/$p/kept"; done

# hold: a soft throttle hold, a priority issue in and out of scope, and a RELEASE on an out-of-scope node.
s20repo hold "P01:319 P02:318 O06:318"
s20issue hold 319 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
s20issue hold 318 noodlebot-priority 2026-11-30T08:00:00Z
H=$(s20state hold)
mkdir -p "$H/node/P02" "$H/node/O06"
echo kept >"$H/node/P02/kept"; echo kept >"$H/node/O06/kept"
date -u +%FT%TZ >"$H/node/O06/RELEASE"
# the soft hold: usage.py says hold, and usage.json says hard false, so a priority node may start
cat >"$S20/hold/nb/scheduler/usage.py" <<'EOF'
import json, os, sys
a = sys.argv
root = a[a.index("--state-root") + 1]
try:
	with open(os.path.join(root, "usage.json"), "w") as f:
		json.dump({"hold": True, "hard": False, "reason": "test holds"}, f)
except OSError:
	pass
print("hold: test holds")
EOF

# ctl: the unset control; vx: a valid number with an invalid token; empty/bad: a setting that holds everything.
s20repo ctl "I04:319 O03:318"
s20issue ctl 318 noodlebot
s20repo empty "I04:319"
s20repo bad "I04:319"
s20repo vx "I04:319 O03:318"
V=$(s20state vx)
mkdir -p "$V/node/O03"; echo kept >"$V/node/O03/kept"

# adin/adout: the adoption's scaffold unit in and out of scope (no graph on main: the scaffold step).
s20repo adin "" "" nograph
s20repo adout "" "" nograph
mkdir -p "$(s20state adin)/adopt/scaffold" "$(s20state adout)/adopt/scaffold"
printf '319\n' >"$(s20state adin)/adopt/scaffold/issue"
printf '318\n' >"$(s20state adout)/adopt/scaffold/issue"
echo kept >"$(s20state adout)/adopt/scaffold/kept"

# r1/r0: the same limit-idle sessions, resumed with the start queue on and off. I07's spec on main resolves #319 (a
# Resolves home: in scope); a triage's home is its issue. B09 has no spec on main, so its home is its recorded Build
# issue #319: it is listed, but a Build home is always out of scope (S20-AC-2), so its session is not resumed. The
# sessions are live before the loops start.
s20repo r1 "I07:319"
s20repo r0 "I07:319"
for t in r1 r0; do
	ST=$(s20state "$t")
	mkdir -p "$ST/node/O08" "$ST/issue/318" "$ST/node/I07" "$ST/issue/319" "$ST/node/B09"
	printf '318\n' >"$ST/node/O08/issue"
	printf '319\n' >"$ST/node/I07/issue"   # recorded Build issue; the Resolves line on main wins
	printf '319\n' >"$ST/node/B09/issue"   # no spec on main: the listed Build issue must not make it in scope
	for p in node/O08 issue/318 node/I07 issue/319 node/B09; do echo kept >"$ST/$p/kept"; done
done
for t in r1 r0; do
	ck "S20 (harness): $t: the out-of-scope node O08 session is idle by the usage limit" s20idle "$t" node O08
	ck "S20 (harness): $t: the out-of-scope triage #318 session is idle by the usage limit" s20idle "$t" issue 318
	ck "S20 (harness): $t: the in-scope node I07 session is idle by the usage limit" s20idle "$t" node I07
	ck "S20 (harness): $t: the in-scope triage #319 session is idle by the usage limit" s20idle "$t" issue 319
	ck "S20 (harness): $t: the no-Resolves node B09 session is idle by the usage limit" s20idle "$t" node B09
done
R1=$(s20state r1) R0=$(s20state r0)
r1_o08=$(cat "$R1/node/O08/session.pid") r1_i318=$(cat "$R1/issue/318/session.pid")
r0_o08=$(cat "$R0/node/O08/session.pid") r0_i318=$(cat "$R0/issue/318/session.pid")
r1_b09=$(cat "$R1/node/B09/session.pid") r0_b09=$(cat "$R0/node/B09/session.pid")

for t in main hold r1; do s20watch_starts "$t"; done

s20loop main SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0
s20loop hold SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1
s20loop ctl SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop empty SCHED_SCOPE_ISSUES= SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop bad SCHED_SCOPE_ISSUES=abc SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop vx SCHED_SCOPE_ISSUES=319,abc SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop adin SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop adout SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0
s20loop r1 SCHED_SCOPE_ISSUES=319 SCHED_RAMP=1 SCHED_START_GAP=1 SCHED_THROTTLE=0
s20loop r0 SCHED_SCOPE_ISSUES=319 SCHED_RAMP=0 SCHED_THROTTLE=0

s20all_ticking() {
	local t
	for t in main hold ctl empty bad vx adin adout r1 r0; do
		[ -s "$(s20state "$t")/heartbeat" ] || return 1
	done
}
s20ticking_missing() {
	local t out=''
	for t in main hold ctl empty bad vx adin adout r1 r0; do
		[ -s "$(s20state "$t")/heartbeat" ] || out="$out $t"
	done
	[ -z "$out" ] || echo "      no heartbeat:$out"
	[ -z "$out" ]
}
if wait_until 20 s20all_ticking; then
	pass "S20 (harness): all ten runs' loops started and ticked"
else
	fail "S20 (harness): all ten runs' loops started and ticked"
	s20ticking_missing || :
fi

# One deadline for the things that must happen: a missing subject fails each later check at once.
# A queued in-scope start takes its own tick (one start a tick, as without a scope), and ten loops make a tick slow.
# Under load the first start, I04, took 40 s (a loaded base run, S19 #380), so the bound is 90 s; each check below still ends
# as soon as its line is seen.
DL=$(($(date +%s) + 90))
dl() { local left=$((DL - $(date +%s))); [ "$left" -ge 0 ] || left=0; wait_until "$left" "$@"; }

# ---- S20-AC-3: the main run, SCHED_SCOPE_ISSUES=319 ----
ck "S20-AC-3: the in-scope node I04 (Resolves #319) starts" dl s20started main '/fake:node I04$'
ck "S20-AC-3: the triage of the in-scope issue #319 starts" dl s20started main '/fake:triage 319$'
ck "S20-AC-3: the update of the in-scope spec PR #41 starts" dl s20started main '/fake:triage --update 41$'
ck "S20-AC-3: the feedback session of the in-scope node I01 starts" dl s20started main '/fake:node --feedback 11$'

# the held units must also have had later ticks to show a repeated line
ck "S20 (harness): the scope runs ticked twice more (the later-tick checks)" s20ticks 2 main hold empty bad vx adout r1 r0
ck "S20-AC-3: the out-of-scope node O03 (Resolves #318) takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok main '/fake:node O03$' O03 "$M/node/O03"
ck "S20-AC-3: one status line says the scope holds the out-of-scope node O03 (and no more over later ticks)" \
	test "$(s20heldn main 'O03([^0-9]|$)')" = 1
ck "S20-AC-3: the triage of the out-of-scope issue #318 takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok main '/fake:triage 318$' '#318' "$M/issue/318"
ck "S20-AC-3: one status line says the scope holds the out-of-scope triage #318" \
	test "$(s20heldn main '#318([^0-9]|$)')" = 1
ck "S20-AC-3: the update of the out-of-scope spec PR #21 takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok main '/fake:triage --update 21$' 'PR#21' "$M/pr/21"
ck "S20-AC-3: one status line says the scope holds the update of the out-of-scope PR #21" \
	test "$(s20heldn main 'PR #21([^0-9]|$)')" = 1
ck "S20-AC-3: the feedback session of the out-of-scope node O02 takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok main '/fake:node --feedback 12$' O02 "$M/node/O02"
ck "S20-AC-3: one status line says the scope holds the feedback of the out-of-scope node O02" \
	test "$(s20heldn main 'O02([^0-9]|$)')" = 1
ck "S20-AC-3: the node N05 with no Resolves line (its Build issue is #319) takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok main '/fake:node N05$' N05 "$M/node/N05"
ck "S20-AC-3: one status line says the scope holds the node N05 with no Resolves line" \
	test "$(s20heldn main 'N05([^0-9]|$)')" = 1

# ---- S20-AC-3: priority and RELEASE under a soft hold ----
ck "S20-AC-3: the in-scope priority node P01 (Resolves #319) starts under the soft hold" dl s20started hold '/fake:node P01$'
ck "S20-AC-3: P01 starts on the no-throttle path ('P01: no-throttle start despite')" dl s20line hold 'P01: no-throttle start despite'
ck "S20-AC-3: the out-of-scope priority node P02 (Resolves #318) takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok hold '/fake:node P02$' P02 "$H/node/P02"
ck "S20-AC-3: one status line says the scope holds the out-of-scope priority node P02" \
	test "$(s20heldn hold 'P02([^0-9]|$)')" = 1
ck "S20-AC-3: a RELEASE marker on the out-of-scope node O06 is left in place (not removed/consumed)" test -e "$H/node/O06/RELEASE"
ck "S20-AC-3: the released out-of-scope node O06 is not acted on (no start, no turn, no FAILED, state kept)" \
	s20held_ok hold '/fake:node O06$' O06 "$H/node/O06"
ck "S20-AC-3: one status line says the scope holds the released out-of-scope node O06 (said once)" \
	test "$(s20heldn hold 'O06([^0-9]|$)')" = 1

# ---- S20-AC-3: the in-scope and out-of-scope adoption units ----
ck "S20-AC-3: the in-scope adoption unit (scaffold issue #319) starts" dl s20started adin '/fake:adopt '
ck "S20-AC-3: the in-scope adoption start is in the status log" dl s20line adin 'started adopt/scaffold'
ck "S20-AC-3: the out-of-scope adoption unit (scaffold issue #318) takes no start, no turn and no FAILED, and keeps its state" \
	s20held_ok adout '/fake:adopt ' adopt-scaffold "$(s20state adout)/adopt/scaffold"
ck "S20-AC-3: one status line says the scope holds the out-of-scope adoption unit adopt/scaffold" \
	test "$(s20heldn adout 'adopt/scaffold')" = 1

# ---- S20-AC-8: unset, empty, malformed and a valid number with an invalid token ----
ck "S20-AC-8: with the setting unset, the ready node I04 starts as before" dl s20started ctl '/fake:node I04$'
ck "S20-AC-8: with the setting unset, the ready node O03 starts as before" dl s20started ctl '/fake:node O03$'
ck "S20-AC-8: with the setting unset, the triage of #318 starts as before" dl s20started ctl '/fake:triage 318$'
ck "S20-AC-8: with the setting unset, no status line names SCHED_SCOPE_ISSUES" \
	test "$(s20own ctl | grep -ci 'SCHED_SCOPE_ISSUES')" = 0

ck "S20-AC-8: a setting present but empty holds every start (the fake harness is asked for no start)" \
	test "$(s20nstartlines empty)" = 0
ck "S20-AC-8: a setting present but empty holds every start with one line naming SCHED_SCOPE_ISSUES" \
	test "$(s20own empty | grep -c 'SCHED_SCOPE_ISSUES')" = 1
ck "S20-AC-8: a malformed setting with no valid number holds every start" test "$(s20nstartlines bad)" = 0
ck "S20-AC-8: a malformed setting says so in one line naming SCHED_SCOPE_ISSUES" \
	test "$(s20own bad | grep -c 'SCHED_SCOPE_ISSUES')" = 1
ck "S20-AC-8: a valid number beside an invalid token is used: the in-scope node I04 starts" dl s20started vx '/fake:node I04$'
ck "S20-AC-8: a valid number beside an invalid token holds the out-of-scope node O03" \
	s20held_ok vx '/fake:node O03$' O03 "$V/node/O03"
ck "S20-AC-8: the ignored malformed token gets one line naming SCHED_SCOPE_ISSUES" \
	test "$(s20own vx | grep -c 'SCHED_SCOPE_ISSUES')" = 1

# ---- S20-AC-11: resume_idle obeys the scope, SCHED_RAMP=1 and SCHED_RAMP=0 ----
ck "S20-AC-11: with the start queue on, the in-scope node I07 (Resolves #319 on main) is resumed" dl s20resumed r1 "$R1/node/I07"
ck "S20-AC-11: with the start queue on, the in-scope triage #319 is resumed" dl s20resumed r1 "$R1/issue/319"
ck "S20-AC-11: with the start queue on, resuming I07 is S06's: a status line names it and the usage limit" \
	dl s20line r1 'resuming session I07 .*after the usage limit'
ck "S20-AC-11: with the start queue on, the I07 resume has S06's resume prompt and reset marker" \
	test -s "$R1/node/I07/resume-prompt.md" -a -s "$R1/node/I07/resumed"
ck "S20-AC-11: with the start queue on, the out-of-scope node O08 is not resumed and its session is untouched" \
	s20untouched r1 'O08$' O08 "$R1/node/O08" "$r1_o08"
ck "S20-AC-11: with the start queue on, the out-of-scope triage #318 is not resumed and its session is untouched" \
	s20untouched r1 '318$' '#318' "$R1/issue/318" "$r1_i318"
ck "S20-AC-11: with the start queue on, one status line says the scope holds the idle node O08" \
	test "$(s20heldn r1 'O08([^0-9]|$)')" = 1
ck "S20-AC-11: with the start queue on, one status line says the scope holds the idle triage #318" \
	test "$(s20heldn r1 '#318([^0-9]|$)')" = 1
ck "S20-AC-11: with the start queue on, the no-Resolves node B09 is not resumed: its Build issue #319 is listed, but a Build home is always out of scope (S20-AC-2), so its session is untouched" \
	s20untouched r1 'B09$' B09 "$R1/node/B09" "$r1_b09"
ck "S20-AC-11: with the start queue on, one status line says the scope holds the idle no-Resolves node B09" \
	test "$(s20heldn r1 'B09([^0-9]|$)')" = 1

ck "S20-AC-11: with the start queue off, the in-scope node I07 (Resolves #319 on main) is resumed" dl s20resumed r0 "$R0/node/I07"
ck "S20-AC-11: with the start queue off, the in-scope triage #319 is resumed" dl s20resumed r0 "$R0/issue/319"
ck "S20-AC-11: with the start queue off, resuming I07 is S06's: a status line names it and the usage limit" \
	dl s20line r0 'resuming session I07 .*after the usage limit'
ck "S20-AC-11: with the start queue off, the I07 resume has S06's resume prompt and reset marker" \
	test -s "$R0/node/I07/resume-prompt.md" -a -s "$R0/node/I07/resumed"
ck "S20-AC-11: with the start queue off, the out-of-scope node O08 is not resumed and its session is untouched" \
	s20untouched r0 'O08$' O08 "$R0/node/O08" "$r0_o08"
ck "S20-AC-11: with the start queue off, the out-of-scope triage #318 is not resumed and its session is untouched" \
	s20untouched r0 '318$' '#318' "$R0/issue/318" "$r0_i318"
ck "S20-AC-11: with the start queue off, one status line says the scope holds the idle node O08" \
	test "$(s20heldn r0 'O08([^0-9]|$)')" = 1
ck "S20-AC-11: with the start queue off, one status line says the scope holds the idle triage #318" \
	test "$(s20heldn r0 '#318([^0-9]|$)')" = 1
ck "S20-AC-11: with the start queue off, the no-Resolves node B09 is not resumed: its Build issue #319 is listed, but a Build home is always out of scope (S20-AC-2), so its session is untouched" \
	s20untouched r0 'B09$' B09 "$R0/node/B09" "$r0_b09"
ck "S20-AC-11: with the start queue off, one status line says the scope holds the idle no-Resolves node B09" \
	test "$(s20heldn r0 'B09([^0-9]|$)')" = 1

loop_end
