#!/bin/bash
# G13-AC-3, the QUESTION.md hold, checked once the loop's listing has run for the PR: a reviewer REQUEST_CHANGES at a bot PR's current head, found by the listing (feedback/<N>.md names it), is held by a waiting QUESTION.md of the PR's unit: no session starts, nothing is handed over and the record does not advance past it. G13 Change 2, without ~/.config/noodlebot/reviewer-login nothing changes: the listings that run then pass neither --reviewer nor --rounds-max and the same review starts no session; with the file back a listing passes --reviewer. Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

# The loop's feedback.py listings are logged: a python3 that comes first on the fake PATH writes "start <pid> <arguments>"
# when a listing starts and "end <pid> <status>" when it ends (a hand-over's mark runs are not logged), and runs the real
# python3 with the same arguments.
FBLOG=$G13/feedback-log
REALPY=$(command -v python3) && [ -x "$REALPY" ] || exit 1
export FBLOG REALPY
: >"$FBLOG"
cat >"$tmp/bin6/python3" <<'EOF'
#!/bin/sh
case " $* " in
*"/feedback.py "*" mark "*) ;;
*"/feedback.py "*)
	echo "start $$ $*" >>"$FBLOG"
	"$REALPY" "$@"; rc=$?
	echo "end $$ $rc" >>"$FBLOG"
	exit "$rc" ;;
esac
exec "$REALPY" "$@"
EOF
chmod +x "$tmp/bin6/python3"
# fblog_lines: the log's line count. fbdone_since <n> [<text>]: a listing that started after the first <n> lines, with <text>
# among its arguments when given, has ended with status 0: its output is ready, and the tick after its end reads it.
fblog_lines() { wc -l <"$FBLOG"; }
fbdone_since() {
	awk -v n="$1" -v t="${2:-}" 'NR > n && $1 == "start" && (t == "" || index($0, t)) { s[$2] = 1 }
		NR > n && $1 == "end" && $3 == 0 && ($2 in s) { f = 1 }
		END { exit !f }' "$FBLOG"
}
# fbrun_has <n> <text>: a listing that started after the first <n> lines has <text> among its arguments.
fbrun_has() { awk -v n="$1" -v t="$2" 'NR > n && $1 == "start" && index($0, t) { f = 1 } END { exit !f }' "$FBLOG"; }
fbrun_lacks() { ! fbrun_has "$@"; }
# listed_since <n> <PR> <kind> <id>: a listing that ran after the first <n> lines has ended, and the PR's feedback/<N>.md names the item.
listed_since() { fbdone_since "$1" && grep -qF "$(fburl "$2" "$3" "$4")" "$state/feedback/$2.md" 2>/dev/null; }

rl6 0.01 $(($(date +%s) + 7200))
g13_login
loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first

# G13-AC-3: a waiting QUESTION.md of the PR's unit holds the reviewer's REQUEST_CHANGES at the PR's head, once a listing has found it
y=$state/node/X02
echo "Q1: which one?" >"$y/QUESTION.md"
g03_hold fbnode.12
g13_cr 12 521 'the follow-up misses a test'
na=$(fblog_lines)
ok "G13-AC-3 (setup): a listing that ran after the review has ended, and found it (feedback/12.md names it)" waitf 15 listed_since "$na" 12 review 521
wait_ticks 2
ok "G13-AC-3: a waiting QUESTION.md holds the reviewer's REQUEST_CHANGES at the head: no session starts" runsis fbnode.12 0
ok "G13-AC-3: and nothing is handed over meanwhile" test ! -e "$y/FEEDBACK.md"
ok "G13-AC-3: and the record does not advance past the review" grep -qx 'review 0' "$state/feedback/12"
g03_release fbnode.12

# G13 Change 2 (G13-AC-3): without ~/.config/noodlebot/reviewer-login nothing changes: the listings pass neither --reviewer
# nor --rounds-max, and the same review starts no session
g13_nologin
g03_hold fbnode.11
g13_cr 11 511 'rename the module'
nb=$(fblog_lines)
ok "G13-AC-3 (Change 2, setup): a listing that ran after the review has ended" waitf 15 fbdone_since "$nb"
wait_ticks 2
ok "G13-AC-3 (Change 2): without the file the listing passes no --reviewer" fbrun_lacks "$nb" --reviewer
ok "G13-AC-3 (Change 2): and no --rounds-max (it goes with --reviewer)" fbrun_lacks "$nb" --rounds-max
ok "G13-AC-3 (Change 2): without ~/.config/noodlebot/reviewer-login a reviewer REQUEST_CHANGES starts nothing" runsis fbnode.11 0
# the control: with the file back a listing passes --reviewer LOGIN, so the checks above can see it
g13_login
nc=$(fblog_lines)
ok "G13-AC-3 (Change 2, control): with the file back a listing that ran after it passes --reviewer rev-app[bot]" waitf 15 fbdone_since "$nc" "--reviewer rev-app[bot]"
g03_release fbnode.11
g03_stop
loop_end
