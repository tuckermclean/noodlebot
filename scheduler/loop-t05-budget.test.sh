#!/bin/bash
# T05-AC-7: a priority unit counts toward SCHED_MAX and is refused by a full machine budget: with either full it does not start,
# the status log says it waits once, and it starts at the first tick after a slot frees, ahead of non-priority waiting units.
# Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-t05.sh). Three loops at once, each over its own
# repository: graph N01 (resolves #20, not priority), P01 (#11, labelled at 09:00), P02 (#12, labelled at 10:00).
#   caph: SCHED_MAX=1, the 7-day pace holds     capo: SCHED_MAX=1, nothing holds
#   mach: SCHED_MACHINE_MAX=1, the 7-day pace holds; the loop's turn.py is a wrapper in front of the real one that answers
#         `took` with exit 3 ("1 of 1 sessions running on the machine", as a full budget does) while $T5/mach/full exists
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-t05.sh"

for t in caph capo mach; do
	t5new $t "N01:20 P01:11 P02:12"
	t5issue $t 11 noodlebot-priority 2026-11-30T09:00:00Z
	t5issue $t 12 noodlebot-priority 2026-11-30T10:00:00Z
	t5issue $t 20 ""
done
t5soft7 caph; t5open capo; t5soft7 mach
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
t5loop caph SCHED_MAX=1; t5loop capo SCHED_MAX=1; t5loop mach SCHED_MACHINE_MAX=1

# t5waits <tag> <ID>: how many status lines of the unit (its own text) say, naming priority, that it waits (not that it started)
t5waits() { t5own "$1" "$2" | grep -i 'priority' | grep -iE 'wait|SCHED_MAX|machine budget|not started' | grep -vic 'start despite'; }
t5waits_ge1() { [ "$(t5waits "$@")" -ge 1 ]; }
t5ended() { grep -q "session $2 ended" "$(t5log "$1")" 2>/dev/null; }

# SCHED_MAX, the throttle holding (soft)
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: the first priority node starts (P01)" wait_until 15 t5ran caph P01
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: its start is a priority start" wait_until 3 t5prio_has caph P01 '7-day window'
wait_ticks 3 "$(t5state caph)"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the second priority node does not start with SCHED_MAX 1 full (no session of P02)" t5notran caph P02
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): nor does the node whose issue is not priority" t5notran caph N01
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the status log says P02 waits, once, over those ticks" test "$(t5waits caph P02)" = 1
touch "$T5/caph/end.P01"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding) setup: P01's session ends and the loop sees it" wait_until 6 t5ended caph P01
wait_ticks 2 "$(t5state caph)"
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): at the first tick after the slot frees, P02 starts" t5ran caph P02
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): its start is a priority start" t5prio_has caph P02 '7-day window'
t5ok caph "T05-AC-7 (SCHED_MAX, throttle holding): the node whose issue is not priority still has not started" t5notran caph N01

# SCHED_MAX, the throttle open: the freed slot goes to the priority node, not to N01 (first in the graph)
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open) setup: the priority node labelled first starts, ahead of N01 (P01 only)" wait_until 6 t5ran capo P01
wait_ticks 3 "$(t5state capo)"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): with SCHED_MAX 1 full neither P02 nor N01 starts" sh -c "! grep -q ' P02\$' '$T5/capo/starts.log' && ! grep -q ' N01\$' '$T5/capo/starts.log' && [ \"\$(wc -l <'$T5/capo/starts.log')\" = 1 ]"
touch "$T5/capo/end.P01"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open) setup: P01's session ends and the loop sees it" wait_until 6 t5ended capo P01
wait_ticks 2 "$(t5state capo)"
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): at the first tick after the slot frees, the waiting priority node P02 starts" t5ran capo P02
t5ok capo "T05-AC-7 (SCHED_MAX, throttle open): ahead of N01, which waited (and comes first in the graph) and has not started" t5notran capo N01

# the machine budget, the throttle holding (soft)
t5ok mach "T05-AC-7 (machine budget) setup: the throttle engages" wait_until 8 grep -q 'throttle engaged' "$(t5log mach)"
t5ok mach "T05-AC-7 (machine budget) setup: the loop knows #11 is a priority issue" wait_until 8 t5state_has mach '"number": 11'
wait_until 8 t5waits_ge1 mach P01
wait_ticks 3 "$(t5state mach)"
t5ok mach "T05-AC-7 (machine budget): with the budget full (took exit 3) the first priority node does not start (no session of P01)" t5notran mach P01
t5ok mach "T05-AC-7 (machine budget): nor does any other node" sh -c "[ \"\$(wc -l <'$T5/mach/starts.log')\" = 0 ]"
t5ok mach "T05-AC-7 (machine budget): the status log says P01 waits, once, over those ticks" test "$(t5waits mach P01)" = 1
rm -f "$T5/mach/full"
t5ok mach "T05-AC-7 (machine budget): at the first tick after a slot frees, P01 starts" wait_until 6 t5ran mach P01
t5ok mach "T05-AC-7 (machine budget): its start is a priority start" wait_until 3 t5prio_has mach P01 '7-day window'

loop_end
