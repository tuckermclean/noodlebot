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
# Units without an `issue` file of their own, as the loop leaves them (it writes none; report.py records a unit's home issue when
# it posts the unit's first milestone): a priority issue's own triage (state/issue/41, unit "#41") and the steps of an adoption
# (state/adopt/<step>, unit "adopt/<step>"; the loop's adopt_home gives every step the issue in adopt/scaffold/issue).
prio41() { printf '{"version": 1, "issues": [{"number": 41, "marked_at": "2026-11-30T09:00:00Z", "by": "label"}]}\n' >"$t5/$1/state/proj/priority.json"; }
# running triage of #41: a live session on issue/41, no question, no start line in the log
mk triage
prio41 triage
mkdir -p "$t5/triage/state/proj/issue/41"
sh "$tmp/rs/run-session.sh" /w/triage /noodlebot:triage 41 &
echo $! >>"$t5/pids"; echo $! >"$t5/triage/state/proj/issue/41/session.pid"
rs_wait $!
body triage
section "$t5/body-triage" >"$t5/sec-triage"
ok "T05-AC-9 setup: the run with a running triage has its Usage section" test -s "$t5/sec-triage"
ok "T05-AC-9: priority issue #41 with its triage running (a live session on issue/41): the line names the triage '#41' in its parentheses" grep -qxF -- '- **Priority:** #41 (#41); 0 started today while the throttle held' "$t5/sec-triage"
# running adoption step adopt/wrap; adopt/scaffold/issue names #41 (the scaffold itself has no session)
mk adopt
prio41 adopt
mkdir -p "$t5/adopt/state/proj/adopt/scaffold" "$t5/adopt/state/proj/adopt/wrap"
echo 41 >"$t5/adopt/state/proj/adopt/scaffold/issue"
sh "$tmp/rs/run-session.sh" /w/adopt /noodlebot:adopt adopt/wrap &
echo $! >>"$t5/pids"; echo $! >"$t5/adopt/state/proj/adopt/wrap/session.pid"
rs_wait $!
body adopt
section "$t5/body-adopt" >"$t5/sec-adopt"
ok "T05-AC-9 setup: the run with a running adoption step has its Usage section" test -s "$t5/sec-adopt"
ok "T05-AC-9: adopt/scaffold/issue names #41 and the step adopt/wrap runs (a live session): the line names 'adopt/wrap' in #41's parentheses" grep -qxF -- '- **Priority:** #41 (adopt/wrap); 0 started today while the throttle held' "$t5/sec-adopt"
# A spec-PR feedback session (unit "PR #12", state/pr/12 with a FEEDBACK.md and no `node` file) has no `issue` file; the loop's
# unit_home gives it the issue of its branch spec/triage-<N>-* (report.py's pr_home reads the branch from open-prs.tsv, else FEEDBACK.md's Branch: line).
# running feedback session on spec/triage-41-x, the branch from open-prs.tsv; no QUESTION.md
mk prfb
prio41 prfb
mkdir -p "$t5/prfb/state/proj/pr/12"
printf '12\tspec/triage-41-x\n' >"$t5/prfb/state/proj/open-prs.tsv"
printf 'Branch: spec/triage-41-x\n' >"$t5/prfb/state/proj/pr/12/FEEDBACK.md"
sh "$tmp/rs/run-session.sh" /w/prfb /noodlebot:feedback 12 &
echo $! >>"$t5/pids"; echo $! >"$t5/prfb/state/proj/pr/12/session.pid"
rs_wait $!
body prfb
section "$t5/body-prfb" >"$t5/sec-prfb"
ok "T05-AC-9 setup: the run with a running spec-PR feedback session has its Usage section" test -s "$t5/sec-prfb"
ok "T05-AC-9: priority issue #41, its spec PR 12 (branch spec/triage-41-x in open-prs.tsv) has a running feedback session: the line names 'PR #12' in #41's parentheses" grep -qxF -- '- **Priority:** #41 (PR #12); 0 started today while the throttle held' "$t5/sec-prfb"
# the same, the branch only in FEEDBACK.md's Branch: line (no open-prs.tsv row)
mk prfb2
prio41 prfb2
mkdir -p "$t5/prfb2/state/proj/pr/12"
printf 'Branch: spec/triage-41-x\n' >"$t5/prfb2/state/proj/pr/12/FEEDBACK.md"
sh "$tmp/rs/run-session.sh" /w/prfb2 /noodlebot:feedback 12 &
echo $! >>"$t5/pids"; echo $! >"$t5/prfb2/state/proj/pr/12/session.pid"
rs_wait $!
body prfb2
section "$t5/body-prfb2" >"$t5/sec-prfb2"
ok "T05-AC-9 setup: the run with a feedback session whose branch is only in FEEDBACK.md has its Usage section" test -s "$t5/sec-prfb2"
ok "T05-AC-9: the branch spec/triage-41-x only in FEEDBACK.md's Branch: line, session running: the line names 'PR #12' in #41's parentheses" grep -qxF -- '- **Priority:** #41 (PR #12); 0 started today while the throttle held' "$t5/sec-prfb2"
# A spec-PR feedback unit whose question waits (QUESTION.md, no ANSWER.md, no live session): loop.sh's unit_home resumes pr/* and gives
# it spec_home's issue: the scaffold issue for spec/adopt-*, the triage issue for spec/triage-<N>-*, nothing for any other spec branch.
mk adoptq
prio41 adoptq
mkdir -p "$t5/adoptq/state/proj/adopt/scaffold" "$t5/adoptq/state/proj/pr/13"
echo 41 >"$t5/adoptq/state/proj/adopt/scaffold/issue"
printf 'Branch: spec/adopt-core\n' >"$t5/adoptq/state/proj/pr/13/FEEDBACK.md"
printf 'Which way?\n' >"$t5/adoptq/state/proj/pr/13/QUESTION.md"
body adoptq
section "$t5/body-adoptq" >"$t5/sec-adoptq"
ok "T05-AC-9 setup: the run with a waiting adoption spec-PR question has its Usage section" test -s "$t5/sec-adoptq"
ok "T05-AC-9: adopt/scaffold/issue names #41, PR 13 (FEEDBACK.md branch spec/adopt-core) has a waiting question: the line names 'PR #13' in #41's parentheses" grep -qxF -- '- **Priority:** #41 (PR #13); 0 started today while the throttle held' "$t5/sec-adoptq"
# the reverse: a waiting feedback on spec/misc has no home (spec_home gives ''), so it is not named under a priority issue #12
mk miscq
printf '{"version": 1, "issues": [{"number": 12, "marked_at": "2026-11-30T09:00:00Z", "by": "label"}]}\n' >"$t5/miscq/state/proj/priority.json"
mkdir -p "$t5/miscq/state/proj/pr/12"
printf 'Branch: spec/misc\n' >"$t5/miscq/state/proj/pr/12/FEEDBACK.md"
printf 'Which way?\n' >"$t5/miscq/state/proj/pr/12/QUESTION.md"
body miscq
section "$t5/body-miscq" >"$t5/sec-miscq"
ok "T05-AC-9 setup: the run with a waiting question on an unrelated spec PR has its Usage section" test -s "$t5/sec-miscq"
ok "T05-AC-9: PR 12 on spec/misc (no home) has a waiting question: the line is '#12 (no unit running or waiting)', PR #12 not named" grep -qxF -- '- **Priority:** #12 (no unit running or waiting); 0 started today while the throttle held' "$t5/sec-miscq"
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
