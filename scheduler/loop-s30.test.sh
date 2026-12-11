#!/bin/bash
# S30 model catalog (slice 2): the loop's hold on an invalid ~/.config/noodlebot/catalog.json. Covers S30-AC-3.
# Case A (an invalid catalog holds, the fixed one starts the waiting node): a session is running (a fake claude that stays
# alive until the test releases it) when catalog.json turns invalid; two ticks later a second node becomes ready; for 3 loop
# ticks (counted by the loop's heartbeat, one write per tick: no wall-clock wait) no new session starts, the status log has
# exactly one line that names the file (catalog.json) and carries the first problem line `catalog.py check` prints for it
# (not said again while the problem is unchanged), the node is held and not failed, and the running session goes on; when
# the file is fixed the very next tick starts the waiting node, and the status log gets no further catalog line.
# Case B (a valid catalog and no policy file changes nothing): the fake claude's argv and environment are the base's (the
# argv of loop-s23-none, no --model, no --effort, no policy variable, the base's added names only) and the status log has
# no catalog line.
# The wording of the line is the loop's: the test needs it to say catalog.json and to hold the first problem line. When the
# loop says it is not specified: the test counts the lines over the whole run. The runs are real loops (queue off) with the
# fake gh and claude of testdata/lib/loop-s23.sh, run side by side in step; their folders are under $tmp/S30.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S30" && S23=$tmp/S30 || exit 1
cfx=$src/testdata/catalog

# s30catalog <tag> <file>: the file becomes the run's catalog.json (written beside it, renamed into place: a loop never reads
# half a file, and never a moment with no file).
s30catalog() {
	local h=$S23/$1/home/.config/noodlebot
	cp "$2" "$h/catalog.json.tmp" && mv -fT "$h/catalog.json.tmp" "$h/catalog.json"
}
# s30pools <tag>: the fixture profiles the valid catalog names (meter: metered; cxfile: unmetered, codex)
s30pools() { s23profile "$1" meter AUTH=api-key METERED=1 && s23profile "$1" cxfile HARNESS=codex; }
s30first() { HOME="$S23/$1/home" python3 -I "$src/catalog.py" check "$2" 2>/dev/null | head -n 1; }
s30ncat() { s23nlines "$1" 'catalog\.json'; }

alive_pid() { case $1 in '' | *[!0-9]*) return 1 ;; esac; [ "$1" -gt 1 ] && kill -0 "$1" 2>/dev/null && ! grep -q ') Z' "/proc/$1/stat" 2>/dev/null; }
declare -A a01=() fake1=() first=() cat0=()
a01_runs() { local t=$1; alive_pid "${a01[$t]}" && alive_pid "${fake1[$t]}" && [ ! -e "$(s23state "$t")/node/A01/session.rc" ] && ! grep -qE 'stopped session A01|session A01 (ended|stopped)' "$(s23log "$t")"; }
no_new_start() { local t=$1; s23ncalls "$t" 1 && ! grep -q 'started A06 ' "$(s23log "$t")" && [ ! -e "$(s23state "$t")/node/A06/session.pid" ]; }
a06_not_failed() { [ ! -e "$(s23state "$1")/node/A06/FAILED" ]; }
one_cat_line() { [ "$(s30ncat "$1")" = 1 ]; }
line_has_first() { [ -n "${first[$1]}" ] && s23has "$(grep -F -- 'catalog.json' "$(s23log "$1")" | sed -n 1p)" "${first[$1]}"; }
started_after_fix() { local t=$1; grep -q 'started A06 ' "$(s23log "$t")" && [ -e "$(s23state "$t")/node/A06/session.pid" ]; }
call_after_fix() { s23ncalls "$1" 2; }
no_more_cat_line() { [ "$(s30ncat "$1")" = "${cat0[$1]}" ]; }
nofile() { [ ! -e "$1" ]; }
nomodelvars() { ! s23set "$1" "$2" NOODLEBOT_MODELS && ! s23set "$1" "$2" NOODLEBOT_MODEL_ROLE; }
catalog_valid() { HOME="$S23/$1/home" python3 -I "$src/catalog.py" check "$2" >/dev/null 2>&1; }
base_added=$(printf '%s\n' CLAUDE_CODE_OAUTH_TOKEN CLAUDE_CODE_PRINT_BG_WAIT_CEILING_MS NOODLEBOT_FORGE NOODLEBOT_FORGE_REPO NOODLEBOT_VERSION TMPDIR)
bad=$cfx/invalid-unknown-pool.json

echo "== S30-AC-3: an invalid catalog holds new starts for 3 ticks, a fixed one starts the waiting node; a valid one with no policy file changes nothing"
s23new hold
s23new valid
s30pools hold
s30pools valid
s23ok valid "S30-AC-3 (B): the run has a valid catalog and no policy file" test ! -e "$S23/valid/home/.config/noodlebot/models.json"
s30catalog valid "$cfx/valid.json"
s23ok valid "S30-AC-3 (B): setup: the catalog is valid (catalog.py check)" catalog_valid valid "$S23/valid/home/.config/noodlebot/catalog.json"
s23loop hold
pid_hold=$s23pid
s23loop valid
pid_valid=$s23pid
s23okw hold "S30-AC-3 (A): setup: with no catalog the loop starts node A01 and its fake claude stays alive (a running session)" 20 s23called hold 1
a01[hold]=$(cat "$(s23state hold)/node/A01/session.pid" 2>/dev/null) fake1[hold]=$(cat "$S23/hold/rec/1/pid" 2>/dev/null)
s23ok hold "S30-AC-3 (A): setup: node A01's session and its fake claude are alive" a01_runs hold
first[hold]=$(s30first hold "$bad")
s23ok hold "S30-AC-3 (A): setup: the invalid file has a first problem line (catalog.py check)" test -n "${first[hold]}"
s23ok hold "S30-AC-3 (A): setup: the valid fixture is valid in this run's home" catalog_valid hold "$cfx/valid.json"
s30catalog hold "$bad"
s23ticks 2 hold valid || fail "S30-AC-3: setup: the loops went through two more ticks after the file turned invalid"
s23graph hold A01 A06 || fail "S30-AC-3 (A): setup: node A06 was added to the graph"
s23ticks 4 hold valid || fail "S30-AC-3: setup: the loops went through four more ticks"   # three whole ticks after A06 is in the graph
s23ok hold "S30-AC-3 (A): with the invalid catalog no new session starts for 3 ticks (A06 is ready, the fake claude was called once, A06 has no session)" no_new_start hold
s23ok hold "S30-AC-3 (A): the held node A06 is not failed" a06_not_failed hold
s23ok hold "S30-AC-3 (A): the status log has one line naming catalog.json over those ticks" one_cat_line hold
s23ok hold "S30-AC-3 (A): that line carries the file's first problem" line_has_first hold
s23ok hold "S30-AC-3 (A): the running session continues (A01's process and its fake claude are alive, A01 is not stopped)" a01_runs hold
cat0[hold]=$(s30ncat hold)
s30catalog hold "$cfx/valid.json"
s23ticks 2 hold || fail "S30-AC-3: setup: the loop went through two more ticks after the fix"
s23ok hold "S30-AC-3 (A): once the owner fixes the file the next tick starts the waiting node A06 (started, with its session)" started_after_fix hold
s23okw hold "S30-AC-3 (A): the node started after the fix has its fake claude called (the second call, the first was A01's)" 15 call_after_fix hold
s23ok hold "S30-AC-3 (A): the fix adds no catalog line to the status log" no_more_cat_line hold
s23ok hold "S30-AC-3 (A): the running session still continues after the fix" a01_runs hold

s23okw valid "S30-AC-3 (B): with a valid catalog and no policy file the loop starts node A01 (its fake claude is called)" 20 s23called valid 1
s23okw valid "S30-AC-3 (B): the status log says A01 started" 10 s23hasline valid 'started A01 '
s23ok valid "S30-AC-3 (B): the node's argv is the base's: -p, the node skill, --plugin-dir, the permission and stream flags, the prompt (13 arguments)" s23base_argv valid 1 A01
s23ok valid "S30-AC-3 (B): the node's argv has no --model and no --effort" s23noflag valid 1
s23ok valid "S30-AC-3 (B): the node's environment has neither NOODLEBOT_MODELS nor NOODLEBOT_MODEL_ROLE" nomodelvars valid 1
s23ok valid "S30-AC-3 (B): the node's environment adds to the loop's own the base's variables and no other" test "$(s23added valid 1)" = "$base_added"
s23ok valid "S30-AC-3 (B): the node's credential is the base's (the OAuth token of the built-in profile)" test "$(s23env valid 1 CLAUDE_CODE_OAUTH_TOKEN)" = "$S23_OAUTH"
s23ok valid "S30-AC-3 (B): the status log has no catalog line" test "$(s30ncat valid)" = 0
s23ok valid "S30-AC-3 (B): the loop started the node once (one call)" s23ncalls valid 1
s23release hold
s23release valid
s23stop "$pid_hold"
s23stop "$pid_valid"
loop_end
