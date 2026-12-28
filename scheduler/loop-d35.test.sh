#!/bin/bash
# D35-AC-2 (defect 1): a loop is alive while it asks for a turn, however long its tick took. turn.py leaves out a loop whose
# heartbeat is three of its ticks old or older (S07), the loop writes its heartbeat when a tick starts, and it asks for a turn
# when the tick's other work is done: a tick longer than three SCHED_TICKs must not make the asking loop stale to itself, or no
# waiting unit ever starts. Two real loops run side by side (the fixture of testdata/lib/loop-s23.sh) with the start queue on
# (SCHED_RAMP=1), SCHED_TICK=1 and one ready node, A01:
#   sc  the control: the same slow tick with a work scope (SCHED_SCOPE_ISSUES=7) that A01 is in (its spec says Resolves #7).
#   ns  no work scope.
# The slow tick does not rest on the machine's load: the run's own copy of usage.py, which the loop runs in the foreground once
# per tick before it asks for a turn (SCHED_THROTTLE=1), takes SLOW seconds (more than three SCHED_TICKs), then says open. It
# adds a line to <tag>/ticks when it is called, so a start counts only in a loop whose ticks were slow, and "no start" is
# judged after whole ticks (three of them, each with its ask), not after a time.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/D35" && S23=$tmp/D35 || exit 1

SLOW=4
# slow_ticks <tag>: the run's usage.py is the slow one.
slow_ticks() {
	: >"$S23/$1/ticks"
	cat >"$S23/$1/nb/scheduler/usage.py" <<EOT
import time
if __name__ == "__main__":
    with open("$S23/$1/ticks", "a") as f:
        f.write("tick\n")
    time.sleep($SLOW)
    print("open: the fake usage.py")
EOT
}
# started <tag>: the loop's slow step ran and its first session is node A01's.
started() { [ "$(polls "$S23/$1/ticks")" -ge 1 ] && s23called "$1" 1 && [ "$(s23arg "$1" 1 2)" = "/noodlebot:node A01" ]; }
# judged <tag>: A01 started, or three slow ticks are over (the fourth has begun) and it did not.
judged() { started "$1" || [ "$(polls "$S23/$1/ticks")" -ge 4 ]; }

s23new sc
s23new ns
slow_ticks sc
slow_ticks ns
mkdir -p "$S23/sc/work/nodes" && printf '# A01 node-a01\n\n**Resolves:** #7\n' >"$S23/sc/work/nodes/A01-node-a01.md"
s23graph sc A01 || fail "D35-AC-2: setup: the control's node spec is on main"
s23loop sc SCHED_RAMP=1 SCHED_THROTTLE=1 SCHED_SCOPE_ISSUES=7
lsc=$s23pid
s23loop ns SCHED_RAMP=1 SCHED_THROTTLE=1
lns=$s23pid

wait_until 60 judged sc
s23ok sc "D35-AC-2: control: with a work scope, a tick longer than three SCHED_TICKs before the turn ask still starts the ready node in it" started sc
wait_until 60 judged ns
s23ok ns "D35-AC-2: without a work scope, a tick longer than three SCHED_TICKs before the turn ask still starts the ready node" started ns

s23release sc
s23release ns
s23stop "$lsc"
s23stop "$lns"
loop_end
