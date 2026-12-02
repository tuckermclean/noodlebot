#!/bin/bash
# T05 change 4 (owner-approved amendment bed182b): the loop starts `priority.py sync` in the background at the end of each tick (at
# most one in flight, 30 s at most) and does not wait for it; the label is ensured once per loop run; with SCHED_RAMP=0 there is no
# sync at all. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Three loops at once, SCHED_TICK=1:
#   bgs: every priority issue list takes 3 s (T5_SLOW=3): the ticks keep their pace (5 ticks within 8 s), a later mark still arrives
#   lab: nothing slow, 5 or more ticks: the forge sees the label list (and any create) at most once
#   rmp: SCHED_RAMP=0, 3 or more ticks: the forge sees no priority issue list and no label call
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in bgs ctl lab rmp; do
	t5new $t "N01:20 P01:11"
	t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z
	t5issue $t 20 ""
	t5open $t
done
# lab and rmp: the repository has all five labels already, so the label step (labels.py, once at the loop's start: one list call)
# creates nothing, and every other label list or create call is the priority sync's
for t in lab rmp; do
	echo '[{"name":"noodlebot"},{"name":"noodlebot-triaged"},{"name":"noodlebot-status"},{"name":"noodlebot-unit"},{"name":"noodlebot-priority"}]' >"$T5/$t/forge/labels.json"
done
t5loop bgs T5_SLOW=3; t5loop ctl; t5loop lab; t5loop rmp SCHED_RAMP=0

t5mark() {   # <tag> <n>: the owner labels issue n noodlebot-priority now
	python3 -I -c '
import json, sys
f, n = sys.argv[1], sys.argv[2]
iss = json.load(open(f + "/issues.json")); ev = json.load(open(f + "/events.json"))
iss.append({"number": int(n), "state": "open", "labels": ["noodlebot-priority"]})
ev[n] = [{"event": "labeled", "label": {"name": "noodlebot-priority"}, "actor": {"login": "o"}, "created_at": "2026-11-30T11:00:00Z"}]
json.dump(iss, open(f + "/issues.json", "w")); json.dump(ev, open(f + "/events.json", "w"))' "$T5/$1/forge" "$2"
}
t5ticks_ge() { [ "$(t5ticks "$1")" -ge "$2" ]; }
# the fake forge's calls: the label list and create (the repository's labels, not an issue's), and the priority issue list
t5labelcalls() { grep -cE '^GET [^ ]*/labels([?][^ ]*)?$' "$T5/$1/forge/calls.log" 2>/dev/null; }   # the label list
t5createcalls() { grep -cE '^POST [^ ]*/labels$' "$T5/$1/forge/calls.log" 2>/dev/null; }
t5listcalls() { grep -c 'labels=noodlebot-priority' "$T5/$1/forge/calls.log" 2>/dev/null; }

# bgs: pace. Tick 1 may sync first (no priority.json yet), so the count starts from tick 2.
t5ok bgs "T05-AC-4 (slow sync) setup: the loop ticks" wait_until 15 t5ticks_ge bgs 2
n0=$(t5ticks bgs)
t5ok ctl "T05-AC-4 (slow sync) setup: the control loop (fast sync, same graph) ticks" wait_until 15 t5ticks_ge ctl 2
n0=$(t5ticks bgs); c0=$(t5ticks ctl)
wait_until 20 t5ticks_ge ctl $((c0 + 6))
nb=$(( $(t5ticks bgs) - n0 )); nc=$(( $(t5ticks ctl) - c0 ))
t5ok bgs "T05-AC-4 (slow sync, change 4): the ticks keep their pace: over the control's next 6 ticks with every sync 3 s, at least 4 ticks and at least the fast-sync control's minus 2 (saw $nb, control $nc)" sh -c "[ $nb -ge 4 ] && [ $nb -ge $((nc - 2)) ]"
t5mark bgs 12
t5ok bgs "T05-AC-2 (slow sync, change 4): a mark added later still reaches priority.json within 15 s" wait_until 15 t5state_has bgs '"number": *12'

# lab: the label once per run
t5ok lab "T05-AC-1 (label once) setup: 6 ticks" wait_until 15 t5ticks_ge lab 6
wait_ticks 1 "$(t5state lab)"
t5ok lab "T05-AC-1 (change 4): over 6 or more ticks the forge sees the sync's label list at most once: 2 list calls with the label step's (saw $(t5labelcalls lab))" test "$(t5labelcalls lab)" -le 2
t5ok lab "T05-AC-1 (change 4): and no label create (saw $(t5createcalls lab))" test "$(t5createcalls lab)" = 0
t5ok lab "T05-AC-1 (change 4): and at least one sync ran (the priority issue list was asked for)" test "$(t5listcalls lab)" -ge 1

# rmp: SCHED_RAMP=0
t5ok rmp "T05-AC-4 (SCHED_RAMP=0) setup: 4 ticks" wait_until 15 t5ticks_ge rmp 4
t5ok rmp "T05-AC-4 (SCHED_RAMP=0, change 4): no priority issue list over 3 or more ticks (saw $(t5listcalls rmp))" test "$(t5listcalls rmp)" = 0
t5ok rmp "T05-AC-4 (SCHED_RAMP=0, change 4): no label list beyond the label step's one (saw $(t5labelcalls rmp)), and no create (saw $(t5createcalls rmp))" sh -c "[ $(t5labelcalls rmp) -le 1 ] && [ $(t5createcalls rmp) = 0 ]"
t5ok rmp "T05-AC-4 (SCHED_RAMP=0, change 4): no priority.json is written" test ! -e "$(t5state rmp)/priority.json"

loop_end
