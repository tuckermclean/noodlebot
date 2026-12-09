#!/bin/sh
# Tests scheduler/report.py: the status issue's Usage section marks a no-throttle priority issue as
# '- **Priority:** #<n> (no-throttle, <units>); <k> started today while the throttle held', k counting the loop's
# "no-throttle start despite" lines as well as T05's "priority start despite" lines of today (T07-AC-8; T07 change 5).
#   sh scheduler/report-t07.test.sh   (make test)
# Scratch: $tmp/T07.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'kill $(cat "$tmp/T07/pids" 2>/dev/null) 2>/dev/null; rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
. "$fakegh_lib/report-sessions.sh"
TZ=UTC; export TZ   # the status issue is the day's: the same date for every run, and report.py's "today" is UTC
ustatus_init
t5=$tmp/T07
mkdir -p "$t5"
mkspec P01 prio-node '#41'
git -C "$uclone" add nodes && git -C "$uclone" -c user.name=t -c user.email=t@t commit -q -m t07specs &&
	git -C "$uclone" update-ref refs/remotes/origin/main HEAD
rs_script
usagejson() {
	printf '{"updated": 1800000000, "windows": {"five_hour": {"utilization": 0.62, "resetsAt": 1800000000, "status": "allowed"}, "seven_day": {"utilization": 0.4, "resetsAt": 1800500000, "status": "allowed"}}, "samples5h": [], "projected5h": 0.5, "weekElapsed": 0.5, "hold": false, "reason": "", "summary": "x", "limits": {"five_hour": 0.9, "seven_day_margin": 0.1}}\n' >"$1"
}
# body <case>: the status issue's body after a run over $t5/<case>/state/proj
body() {
	env PATH="$ubin:$PATH" python3 -I "$src/report.py" --repo owner/repo --state "$t5/$1/state/proj" --worktrees "$tmp/worktrees/repo" --clone "$uclone" --owner owner 2>"$t5/err-$1"
	uq "db['issues']['$ustatus']['body']" >"$t5/body-$1"
}
section() { awk '/^## Usage$/ {f=1; print; next} f && /^## / {exit} f' "$1"; }
today=$(date -u +%Y-%m-%d); yday=$(date -u -d yesterday +%Y-%m-%d)
mk() { # mk <case>: state folder with usage.json beside it, a node P01 resolving #41 with a live session
	mkdir -p "$t5/$1/state/proj/node/P01"
	usagejson "$t5/$1/state/usage.json"
	echo 41 >"$t5/$1/state/proj/node/P01/issue"
}
# nt1: priority.json lists #41 at the no-throttle level; P01 runs; one no-throttle start today (and one yesterday, one wait line today)
mk nt1
sh "$tmp/rs/run-session.sh" /w/nt1/P01 /noodlebot:node P01 &
echo $! >"$t5/pids"; echo $! >"$t5/nt1/state/proj/node/P01/session.pid"
rs_wait "$(cat "$t5/pids")"
printf '{"version": 1, "issues": [{"number": 41, "marked_at": "2026-11-30T09:00:00Z", "by": "label", "level": "no-throttle"}]}\n' >"$t5/nt1/state/proj/priority.json"
{
	printf '%s; P01: no-throttle start despite 5-hour window projected 95%%\n' "${yday}T08:00:00Z"
	printf '%s; P01: no-throttle start despite 5-hour window projected 95%%\n' "${today}T08:00:00Z"
	printf '%s; P02: priority start waits: the throttle holds (5-hour window projected 95%%)\n' "${today}T08:02:00Z"
	printf '%s; N09: started (node)\n' "${today}T08:03:00Z"
} >"$t5/nt1/state/proj/status.log"
body nt1
section "$t5/body-nt1" >"$t5/sec-nt1"
ok "T07-AC-8 setup: the report ran and the Usage section is found" test -s "$t5/sec-nt1"
ok "T07-AC-8 setup: the fixture's node P01 is a running session in the report" grep -qF "Sessions (1 running)" "$t5/body-nt1"
ok "T07-AC-8: a no-throttle issue #41, its unit P01 runs, one no-throttle start today: '- **Priority:** #41 (no-throttle, P01); 1 started today while the throttle held'" grep -qxF -- '- **Priority:** #41 (no-throttle, P01); 1 started today while the throttle held' "$t5/sec-nt1"
ok "T07-AC-8: there is exactly one Priority line in the status issue" sh -c "[ \"\$(grep -c -F -- '**Priority:**' '$t5/body-nt1')\" = 1 ]"

# nt2: the same state with one more line, a "priority start despite" of today: k = 2
mk nt2
sh "$tmp/rs/run-session.sh" /w/nt2/P01 /noodlebot:node P01 &
echo $! >>"$t5/pids"; echo $! >"$t5/nt2/state/proj/node/P01/session.pid"
rs_wait $!
cp "$t5/nt1/state/proj/priority.json" "$t5/nt2/state/proj/priority.json"
cp "$t5/nt1/state/proj/status.log" "$t5/nt2/state/proj/status.log"
printf '%s; t41: priority start despite 7-day window 75%% used\n' "${today}T08:04:00Z" >>"$t5/nt2/state/proj/status.log"
body nt2
section "$t5/body-nt2" >"$t5/sec-nt2"
ok "T07-AC-8 setup: the run with both kinds of start line has its Usage section" test -s "$t5/sec-nt2"
ok "T07-AC-8: a 'priority start despite' line of the same day counts as well: k = 2" grep -qxF -- '- **Priority:** #41 (no-throttle, P01); 2 started today while the throttle held' "$t5/sec-nt2"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
