#!/bin/sh
# Tests scheduler/report.py: the status issue's Usage section has a Priority line after the Throttle line when
# priority.json lists an issue, and none when it lists none (T05-AC-9).
#   sh scheduler/report-t05.test.sh   (make test)
# Assumption (the node's spec leaves it open): <k>, "started today while the throttle held", is the number of lines of
# the state folder's status.log whose stamp is today's date (local time) and whose text has "priority start despite"
# (the loop's line "<unit>: priority start despite <hold reason>"); "priority start waits" lines and earlier days' lines
# do not count. The units of an issue are the nodes whose state folder has an `issue` file naming it (as the loop's
# fixtures and report.py's U01 mapping have), listed when running (a live session) or waiting (a QUESTION.md with no ANSWER.md).
# Scratch: $tmp/T05.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'kill $(cat "$tmp/T05/pids" 2>/dev/null) 2>/dev/null; rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
. "$fakegh_lib/report-sessions.sh"
TZ=UTC; export TZ   # the status issue is the day's: the same date for every run, and report.py's "today" is UTC
ustatus_init
t5=$tmp/T05
mkdir -p "$t5"
mkspec P01 prio-node '#41'
git -C "$uclone" add nodes && git -C "$uclone" -c user.name=t -c user.email=t@t commit -q -m t05specs &&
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
# with: priority.json lists #41; P01 runs; two priority starts today, one yesterday, one wait line today
mk with
sh "$tmp/rs/run-session.sh" /w/with/P01 /noodlebot:node P01 &
echo $! >"$t5/pids"; echo $! >"$t5/with/state/proj/node/P01/session.pid"
rs_wait "$(cat "$t5/pids")"
printf '{"version": 1, "issues": [{"number": 41, "marked_at": "2026-11-30T09:00:00Z", "by": "label"}]}\n' >"$t5/with/state/proj/priority.json"
{
	printf '%s; P01: priority start despite 7-day window 75%% used\n' "${yday}T08:00:00Z"
	printf '%s; P01: priority start despite 7-day window 75%% used\n' "${today}T08:00:00Z"
	printf '%s; t41: priority start despite 5-hour window projected 95%%\n' "${today}T08:01:00Z"
	printf '%s; P02: priority start waits: SCHED_MAX\n' "${today}T08:02:00Z"
	printf '%s; N09: started (node)\n' "${today}T08:03:00Z"
} >"$t5/with/state/proj/status.log"
body with
section "$t5/body-with" >"$t5/sec-with"
ok "T05-AC-9 setup: the report ran and the Usage section is found" test -s "$t5/sec-with"
ok "T05-AC-9 setup: the fixture's node P01 is a running session in the report" grep -qF "Sessions (1 running)" "$t5/body-with"
ok "T05-AC-9: priority.json lists #41, its unit P01 runs, two priority starts today: the Usage section has '- **Priority:** #41 (P01); 2 started today while the throttle held'" grep -qxF -- '- **Priority:** #41 (P01); 2 started today while the throttle held' "$t5/sec-with"
ok "T05-AC-9: the line has the form '- **Priority:** #<n> (...); <k> started today while the throttle held'" grep -qE -- '^- \*\*Priority:\*\* #41 \(.+\); [0-9]+ started today while the throttle held$' "$t5/sec-with"
ok "T05-AC-9: the line comes right after the Throttle line" sh -c "grep -A1 -F -- '- **Throttle:**' '$t5/sec-with' | tail -n 1 | grep -q -- '^- \*\*Priority:\*\*'"
ok "T05-AC-9: there is exactly one Priority line in the status issue" sh -c "[ \"\$(grep -c -F -- '**Priority:**' '$t5/body-with')\" = 1 ]"

# without: the same state, priority.json lists no issue; and a state with no priority.json at all
mk none
cp "$t5/with/state/proj/status.log" "$t5/none/state/proj/status.log"
printf '{"version": 1, "issues": []}\n' >"$t5/none/state/proj/priority.json"
body none
section "$t5/body-none" >"$t5/sec-none"
ok "T05-AC-9 setup: the Usage section of the run with no priority issue is found" test -s "$t5/sec-none"
ok "T05-AC-9: priority.json lists no issue: no Priority line (even with priority starts in the log)" sh -c "! grep -q -F -- '**Priority:**' '$t5/body-none'"
mk nofile
cp "$t5/with/state/proj/status.log" "$t5/nofile/state/proj/status.log"
body nofile
ok "T05-AC-9: no priority.json: no Priority line" sh -c "! grep -q -F -- '**Priority:**' '$t5/body-nofile'"
ok "T05-AC-9: outside its one line the Usage section is the same with and without a priority issue" sh -c "grep -v -F -- '**Priority:**' '$t5/sec-with' | cmp -s - '$t5/sec-none'"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
