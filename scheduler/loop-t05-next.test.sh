#!/bin/bash
# T05 change 4 (review of slice 2, second round, finding 3): when a priority unit's start fails, the next priority unit keeps its
# place: it is tried before the units that are not priority, even ones that waited longer.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). One loop over o/nxt, nothing holds,
# SCHED_MAX large; graph N01 (resolves #20, not priority, waiting since 1000 s ago), P01 (resolves #11, priority labelled at
# 09:00, its worktree path is a plain file so its start fails every tick), P02 (resolves #12, priority labelled at 10:00).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

t=nxt
t5new $t "N01:20 P01:11 P02:12"
t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z
t5issue $t 12 noodlebot-priority 2026-11-30T10:00:00Z
t5issue $t 20 ""
mkdir -p "$T5/$t/data/worktrees/$t"
echo "in the way" >"$T5/$t/data/worktrees/$t/P01"
t5file $t node/N01/waiting "$(($(date +%s) - 1000))"
t5open $t
t5loop $t SCHED_MAX=10

t5both() { t5ran $1 N01 && t5ran $1 P02; }
t5first() { local a b; a=$(grep -n "$2" "$T5/$1/starts.log" | head -n1 | cut -d: -f1); b=$(grep -n "$3" "$T5/$1/starts.log" | head -n1 | cut -d: -f1); [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]; }
t5ok $t "T05-AC-8 setup: the loop ticks" wait_until 15 t5ticking $t
# a start under load can take longer than 15 s: CI run 48948183985 started P02 at +9 s and N01 was still not started at +20 s
t5ok $t "T05-AC-8 setup: N01 and P02 both start" wait_until 60 t5both $t
t5ok $t "T05-AC-8: P02, the next priority unit, starts before N01 although P01's start failed and N01 waited longer" t5first $t ' P02$' ' N01$'
t5ok $t "T05-AC-8: P01 itself never started (its worktree is in the way)" t5notran $t P01

loop_end
