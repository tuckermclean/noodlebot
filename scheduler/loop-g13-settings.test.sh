#!/bin/bash
# G13-AC-5 (settings, owner review of PR 326): a SCHED_REVIEW_ROUNDS that is not a non-negative integer (here `two`) uses the default 3 and the loop writes one status.log line naming the value, once however many feedback.py runs follow; the reviewer's and the owner's feedback still start sessions. A login file whose first line ends in a CR or in spaces still names the reviewer (the loop strips them before --reviewer). Part of the end-to-end test of scheduler/loop.sh (fixture: testdata/lib/loop-g13.sh).
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-g13.sh"

rl6 0.01 $(($(date +%s) + 7200))
g13_login
# G13-AC-5 (settings): the loop's feedback.py listings are logged by a python3 that comes first on the fake PATH ("start <pid> <arguments>",
# a hand-over's mark runs not logged), as in loop-g13-hold.test.sh, to pin the cap the listings are given.
FBLOG=$G13/feedback-log
REALPY=$(command -v python3) && [ -x "$REALPY" ] || exit 1
export FBLOG REALPY
: >"$FBLOG"
cat >"$tmp/bin6/python3" <<'EOF2'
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
EOF2
chmod +x "$tmp/bin6/python3"
# fbrun_has <n> <text>: a listing that started after the first <n> lines has <text> among its arguments.
fbrun_has() { awk -v n="$1" -v t="$2" 'NR > n && $1 == "start" && index($0, t) { f = 1 } END { exit !f }' "$FBLOG"; }
SCHED_REVIEW_ROUNDS=two loop6
ok "G13 setup: the first tick records the open PRs' feedback" g03_first
x=$state/node/X01
y=$state/node/X02
# g13_rev <PR> <id> <run> <unit dir>: the head moves, the reviewer requests changes at the new head; session <run> of the PR starts and ends.
g13_rev() {
	g13_move "$1"
	waitf 10 g13_seen_head "$1" "$(g13_head "$1")" || return 1
	g13_cr "$1" "$2" "finding $2"
	waitf 15 runsis "fbnode.$1" "$3" && waitf 10 g13_done "$4"
}
# G13 Change 2: SCHED_REVIEW_ROUNDS=two is not a count: the default cap 3 applies, and both the reviewer's and the owner's feedback work
ok "G13-AC-5 (settings): with SCHED_REVIEW_ROUNDS=two the reviewer's REQUEST_CHANGES starts a feedback session" g13_rev 11 801 1 "$x"
fbadd 12 conversation 802 'the owner wants this too'
ok "G13-AC-5 (settings): ... and an owner comment on another PR starts one" waitf 15 runsis fbnode.12 1
ok "G13-AC-5 (settings): ... holding the owner's comment" g03_seen fbnode.12.1 12 conversation 802
waitf 10 g13_done "$y"
wait_ticks 3
ok "G13-AC-5 (settings): the bad value is named in one status.log line, once after several feedback.py runs" test "$(count '\btwo\b')" = 1
# G13 Change 2: a SCHED_REVIEW_ROUNDS that is not a count passes exactly the default 3 as --rounds-max (not any other number)
ok "G13-AC-5 (settings): with SCHED_REVIEW_ROUNDS=two the listings ran with --reviewer rev-app[bot] --rounds-max 3" fbrun_has 0 '--reviewer rev-app[bot] --rounds-max 3'
ok "G13-AC-5 (settings): ... and none ran with another --rounds-max" sh -c '! grep -E "^start .*--rounds-max" "$1" | grep -qvE -e "--rounds-max 3( |\$)"' x "$FBLOG"

# G13 Change 2: the login file's first line may end in a CR or in spaces; the loop strips them before --reviewer
printf 'rev-app[bot]\r\n' >"$HOME/.config/noodlebot/reviewer-login"
ok "G13-AC-3 (settings): a login file ending in a CR still names the reviewer: its REQUEST_CHANGES starts a feedback session" g13_rev 11 803 2 "$x"
printf 'rev-app[bot]  \n' >"$HOME/.config/noodlebot/reviewer-login"
ok "G13-AC-3 (settings): a login file ending in spaces still names the reviewer: its REQUEST_CHANGES starts a feedback session" g13_rev 12 804 2 "$y"
wait_ticks 2
ok "G13-AC-5 (settings): the bad value is still named in one status.log line after all the runs" test "$(count '\btwo\b')" = 1
g03_stop
loop_end
