#!/bin/bash
# T05-AC-7 (machine budget): a priority unit counts toward SCHED_MAX and is refused by a full machine budget: with either full it does not start,
# the status log says it waits once, and it starts at the first tick after a slot frees, ahead of non-priority waiting units.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh), split from one file by the per-file time
# budget. One loop over its own repository o/mach: graph N01 (resolves #20, not priority), P01 (#11, labelled at 09:00), P02 (#12, labelled at 10:00).
#   mach: SCHED_MACHINE_MAX=1, the 7-day pace holds; the loop's turn.py is a wrapper in front of the real one that answers
#         `took` with exit 3 ("1 of 1 sessions running on the machine", as a full budget does) while $T5/mach/full exists
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in mach; do
	t5new $t "N01:20 P01:11 P02:12"
	t5issue $t 11 noodlebot-priority-no-throttle 2026-11-30T09:00:00Z
	t5issue $t 12 noodlebot-priority-no-throttle 2026-11-30T10:00:00Z
	t5issue $t 20 ""
done
t5soft7 mach
cp "$T5/mach/nb/scheduler/turn.py" "$T5/mach/turn.real.py"
sed "s|@D@|$T5/mach|g" >"$T5/mach/nb/scheduler/turn.py" <<'EOF2'
import os, subprocess, sys
d = "@D@"
a = sys.argv[1:]
if a and a[0] == "took" and os.path.exists(d + "/full"):
    sys.stderr.write("1 of 1 sessions running on the machine\n")
    sys.exit(3)
sys.exit(subprocess.call(["python3", "-I", d + "/turn.real.py"] + a))
EOF2
: >"$T5/mach/full"
t5loop mach SCHED_MACHINE_MAX=1

# t5waits <tag> <ID>: how many status lines of the unit (its own text) say, naming priority, that it waits (not that it started)
t5waits() { t5own "$1" "$2" | grep -i 'priority' | grep -iE 'wait|SCHED_MAX|machine budget|not started' | grep -vic 'start despite'; }
t5waits_ge1() { [ "$(t5waits "$@")" -ge 1 ]; }
t5ended() { grep -q "session $2 ended" "$(t5log "$1")" 2>/dev/null; }
# the machine budget, the throttle holding (soft)
t5ok mach "T05-AC-7 (machine budget) setup: the throttle engages" wait_until 15 grep -q 'throttle engaged' "$(t5log mach)"
t5ok mach "T05-AC-7 (machine budget) setup: the loop knows #11 is a priority issue" wait_until 15 t5state_has mach '"number": 11'
wait_until 15 t5waits_ge1 mach P01
wait_ticks 3 "$(t5state mach)"
t5ok mach "T05-AC-7 (machine budget): with the budget full (took exit 3) the first priority node does not start (no session of P01)" t5notran mach P01
t5ok mach "T05-AC-7 (machine budget): nor does any other node" sh -c "[ \"\$(wc -l <'$T5/mach/starts.log')\" = 0 ]"
t5ok mach "T05-AC-7 (machine budget): the status log says P01 waits, once, over those ticks" test "$(t5waits mach P01)" = 1
rm -f "$T5/mach/full"
t5after=$(t5ticks mach)   # ticks begun once the slot is free; the first tick that begins after it is tick t5after+1
t5ok mach "T05-AC-7 (machine budget): at the first tick after a slot frees, P01 starts" wait_until 15 t5ran mach P01
t5ok mach "T05-AC-7 (machine budget): its start is a no-throttle start" wait_until 15 t5nt_has mach P01 '7-day window'
t5ok mach "T05-AC-7 (machine budget), in ticks: P01 starts no later than the first tick after the slot frees (tick $t5after+1; started in tick $(t5startick mach P01))" t5tick_le mach P01 $((t5after + 1))

loop_end
