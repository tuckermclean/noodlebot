#!/bin/bash
# T05-AC-7/AC-8 (review of slice 2, finding 1; Purpose: "A priority unit whose start fails never holds back the loop's other
# units"): with the throttle open, a priority unit whose start fails before the launch every tick (its worktree path is a plain
# file) does not keep the loop's other units from starting. Part of the end-to-end test of scheduler/loop.sh (fixture:
# testdata/lib/loop-t05.sh). Two loops at once, each over its own repository o/<tag>: graph N01 (resolves #20, not priority) and
# P01 (resolves #11); the throttle is open; P01's worktree path is a plain file.
#   stl: #11 carries the owner's noodlebot-priority label      stc (control): #11 carries no label
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in stl stc; do
	t5new $t "N01:20 P01:11"
	[ $t = stl ] && t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z || t5issue $t 11 ""
	t5issue $t 20 ""
	mkdir -p "$T5/$t/data/worktrees/$t"
	echo "in the way" >"$T5/$t/data/worktrees/$t/P01"
	t5open $t
done
for t in stl stc; do t5loop $t; done

t5ok stc "T05-AC-8 control (no label): N01 starts although P01's start fails" wait_until 15 t5ran stc N01
t5ok stl "T05-AC-8 setup: the loop knows #11 is a priority issue (priority.json lists it)" wait_until 15 t5state_has stl '"number": 11'
t5ok stl "T05-AC-8 setup: the loop ticks" wait_until 15 t5ticking stl
t5ok stl "T05-AC-7/AC-8: N01, a unit that is not priority, starts within a few ticks although P01's start fails every tick" wait_until 15 t5ran stl N01
t5ok stl "T05-AC-8: P01 itself never started (its worktree is in the way)" t5notran stl P01

loop_end
