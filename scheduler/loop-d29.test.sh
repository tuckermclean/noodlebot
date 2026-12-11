#!/bin/bash
# D29: the fake claude of the G01 fixture (testdata/lib/loop-g01.sh) appends a run's claude.log line before it writes that run's runs.<key> count. A unit case of the fake: no loop is started.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g01.sh"

# claude.log and runs.101 are FIFOs, so the fake blocks at whichever of the two it writes first (opening a FIFO to write waits for a reader).
rm -f "$GD/claude.log" "$GD/runs.101" "$GD/hold.101"
mkfifo "$GD/claude.log" "$GD/runs.101" || { fail "D29-AC-1: mkfifo failed"; loop_end; exit 1; }
mkdir -p "$tmp/cwd29"
prompt='/noodlebot:triage --update 101'

# The fake reads the count (runs.101) first: feed it 0, from a background writer that waits for the fake's open.
( echo 0 >"$GD/runs.101" ) &
feeder=$!; pids+=("$feeder")
( cd "$tmp/cwd29" && exec "$tmp/bin6/claude" -p "$prompt" >/dev/null 2>&1 ) &
fake=$!; pids+=("$fake")

# Its claude.log line must come first: read it under a bound, then the count.
line=$(timeout 5 head -n 1 "$GD/claude.log")
count=$(timeout 5 cat "$GD/runs.101")
starts() { [ "${line#"$1"}" != "$line" ]; }
ok "D29-AC-1: the fake's claude.log line is there before its count is written (update 101 run 1 <prompt> |)" starts "update 101 run 1 $prompt | "
ok "D29-AC-1: the line carries the fake's cwd" starts "update 101 run 1 $prompt | $(cd "$tmp/cwd29" && pwd -P) | "
ok "D29-AC-1: the count it then writes is 1" test "$count" = 1

# end the case: only the two processes this file started
kill "$feeder" "$fake" 2>/dev/null
wait "$feeder" "$fake" 2>/dev/null

loop_end
