#!/bin/bash
# S23 model policy (slice 2): a policy file that is present but cannot be read holds new starts, with no fallback. The node
# spec's change 2 holds new starts on an invalid file "without a fallback"; models.py check exits 2 for a file it cannot
# read, and a present file the loop cannot use is not a file that is absent (absent: nothing changes). So with such a file
# the loop starts no new session for 3 loop ticks (counted by the loop's heartbeat, no wall-clock wait), its status log has
# one line that names the file and carries models.py's message (its stderr's first line, the reason: "Is a directory",
# "Permission denied"), and once the file can be read, and is valid, the very next tick starts the waiting node, with no
# further policy line. Two real loops run side by side in step, each with node A01 waiting and the file in place before its
# first tick:
#   fold  a link to a folder where the file belongs (unreadable whatever user runs the test; a link, not the folder itself,
#         so that the repair below is one rename and the file is never absent in between)
#   m000  a file of mode 000 (unreadable to every user but root: with root the run is left out, one note says so)
# The runs use the fake gh and claude of testdata/lib/loop-s23.sh.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"

declare -A why=() lp=() pol0=() label=([fold]="a link to a folder in the file's place" [m000]="a file of mode 000")
no_start() { local t=$1; s23ncalls "$t" 0 && ! grep -q 'started A01 ' "$(s23log "$t")" && [ ! -e "$(s23state "$t")/node/A01/session.pid" ]; }
a01_not_failed() { [ ! -e "$(s23state "$1")/node/A01/FAILED" ]; }
one_file_line() { [ "$(s23nfile "$1")" = 1 ]; }
# the reason is the end of models.py's message ("cannot read <path>: Is a directory")
line_has_why() { local w=${why[$1]##*: }; [ -n "$w" ] && s23has "$(s23fileline "$1" 1)" "$w"; }
message_names_file() { [ -n "${why[$1]}" ] && s23has "${why[$1]}" models.json; }
exits_2() { python3 -I "$src/models.py" check "$1" >/dev/null 2>&1; [ $? = 2 ]; }
started_a01() { grep -q 'started A01 ' "$(s23log "$1")" && [ -e "$(s23state "$1")/node/A01/session.pid" ]; }
# no_more_policy_line <tag>: the status log says no more of the policy than it did before the repair (pol0: the count then)
no_more_policy_line() { [ "$(s23polls "$1")" = "${pol0[$1]}" ]; }

echo "== S23-AC-3: a policy file that is present but cannot be read holds new starts (no fallback), and a readable valid file starts the node"
tags=(fold)
if [ "$(id -u)" = 0 ]; then
	echo "# note: this user reads a mode 000 file (it is root), so the m000 run is left out; the folder run stands for an unreadable file"
else
	tags+=(m000)
fi
for t in "${tags[@]}"; do s23new "$t"; done
fh=$S23/fold/home/.config/noodlebot mh=$S23/m000/home/.config/noodlebot
mkdir "$fh/a-folder" && ln -s a-folder "$fh/models.json" || exit 1
if [ "$(id -u)" != 0 ]; then
	cp "$mfx/valid.json" "$mh/models.json" && chmod 000 "$mh/models.json" || exit 1
fi
for t in "${tags[@]}"; do
	why[$t]=$(s23why "$S23/$t/home/.config/noodlebot/models.json")
	s23ok "$t" "S23-AC-3: setup: with ${label[$t]} at the file's path models.py check exits 2" exits_2 "$S23/$t/home/.config/noodlebot/models.json"
	s23ok "$t" "S23-AC-3: setup: models.py's message for ${label[$t]} is one line that names the file" message_names_file "$t"
done
for t in "${tags[@]}"; do
	s23loop "$t"
	lp[$t]=$s23pid
done
s23ticks 4 "${tags[@]}" || fail "S23-AC-3: setup: the loops went through four ticks"   # three whole ticks, the first at the loop's start
for t in "${tags[@]}"; do
	s23ok "$t" "S23-AC-3 (${label[$t]}): the loop says the unreadable file holds the starts, in a status-log line that names it" s23said "$t"
	s23ok "$t" "S23-AC-3 (${label[$t]}): the waiting node A01 is held: no start for 3 ticks (no fake claude call, no session, no start line)" no_start "$t"
	s23ok "$t" "S23-AC-3 (${label[$t]}): the held node A01 is not failed" a01_not_failed "$t"
	s23ok "$t" "S23-AC-3 (${label[$t]}): the status log has one line naming the policy file over those ticks" one_file_line "$t"
	s23ok "$t" "S23-AC-3 (${label[$t]}): that line carries the reason models.py gives (why the file cannot be read)" line_has_why "$t"
done
# the owner repairs the file: a valid file takes the link's place (one rename), the mode 000 file is made readable
for t in "${tags[@]}"; do pol0[$t]=$(s23polls "$t"); done
s23policy fold "$mfx/valid.json"
[ "$(id -u)" = 0 ] || chmod 644 "$mh/models.json"
s23ticks 2 "${tags[@]}" || fail "S23-AC-3: setup: the loops went through two more ticks after the repair"
for t in "${tags[@]}"; do
	s23ok "$t" "S23-AC-3 (${label[$t]}): once the file can be read, and is valid, the next tick starts the waiting node A01" started_a01 "$t"
	s23okw "$t" "S23-AC-3 (${label[$t]}): the node started after the repair has its fake claude called (the first call)" 15 s23ncalls "$t" 1
	s23ok "$t" "S23-AC-3 (${label[$t]}): the repair adds no policy line to the status log" no_more_policy_line "$t"
	s23release "$t"
done
for t in "${tags[@]}"; do s23stop "${lp[$t]}"; done
loop_end
