#!/bin/sh
# S16: the reviewer (scheduler/reviewer.py). Slice B: S16-AC-4 and the draft half of S16-AC-9, `draft <job> <file>`.
#   sh scheduler/reviewer-draft.test.sh   (make test)
#
#   S16-AC-4  `draft` writes <job>/review.json (the input, unchanged) only for a valid review; otherwise exit 1, nothing
#             written, one message line per problem naming it: a verdict that does not follow the findings
#             (request_changes exactly with a blocker/major finding or an outstanding earlier thread), an anchor
#             (path, line) neither on a diff line (added or context line of a hunk) nor marked outside_diff, an earlier
#             thread of prior.json without a status, a failing CI job of ci.json named neither in `ci` nor by a
#             blocker/major finding's `job`, a failed check of checks.md (`exit:` not 0) without a blocker finding, and a
#             line beginning `Frozen lines approved` in the summary or a finding body.
#   S16-AC-9  (draft half) a failing job named in `ci` is one minor finding: approve is accepted for a review whose only
#             failing jobs are there (no blocker, major, outstanding thread), request_changes is rejected for it; a `ci`
#             entry lacking check, run id, job id or reason, or naming a job not failing in ci.json, is rejected.
# The job folder is a fixture (testdata/reviewer/draft-job/context): diff.patch, prior.json (+ prior-threads.json),
# ci.json (+ ci-failing.json), checks.md (+ checks-failed.md); each case copies it under $tmp/S16 and swaps files.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
for v in $(env | sed -n 's/^\(NOODLEBOT_FORGE[A-Za-z_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION FAKE_FORGE_CALLS FAKE_GH_DIR
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
G=$tmp/S16
mkdir -p "$G/home"
export HOME=$G/home XDG_CONFIG_HOME=$G/home GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0
rv=$src/reviewer.py
fx=$src/testdata/reviewer/draft-job
n=0

# mkjob [prior-file] [ci-file] [checks-file]: a fresh job folder in $job (names are files of the fixture's context)
mkjob() {
	n=$((n + 1)); job=$G/job$n
	mkdir -p "$job/context"
	cp "$fx/context/diff.patch" "$job/context/diff.patch"
	cp "$fx/context/${1:-prior.json}" "$job/context/prior.json"
	cp "$fx/context/${2:-ci.json}" "$job/context/ci.json"
	cp "$fx/context/${3:-checks.md}" "$job/context/checks.md"
	rev=$job/in.json
}
# run: draft the review in $rev against $job; $rc the exit status, $out the output (stdout and stderr)
run() {
	out=$(python3 "$rv" draft "$job" "$rev" 2>&1); rc=$?
}
has() { printf '%s\n' "$out" | grep -qF -- "$1"; }
# accept <name>: valid, review.json equals the input
accept() {
	run
	if [ "$rc" -eq 0 ] && [ -f "$job/review.json" ] && cmp -s "$job/review.json" "$rev"; then pass "$1"
	else fail "$1 (rc=$rc, review.json $([ -f "$job/review.json" ] && echo written || echo absent): $out)"; fi
}
# reject <name> <token>...: exit 1, no review.json, every token named in the message
reject() {
	_n=$1; shift
	run
	_ok=1
	[ "$rc" -eq 1 ] || _ok=0
	[ ! -e "$job/review.json" ] || _ok=0
	for _t in "$@"; do has "$_t" || _ok=0; done
	if [ "$_ok" -eq 1 ]; then pass "$_n"; else fail "$_n (rc=$rc, review.json $([ -e "$job/review.json" ] && echo written || echo absent), want naming: $*; got: $out)"; fi
}
# review <verdict> <summary> <findings> <threads> <ci>: write $rev
review() {
	printf '{"verdict": "%s", "summary": "%s", "findings": %s, "threads": %s, "frozen_lines_changed": 0, "owner_decision": [], "ci": %s}\n' \
		"$1" "$2" "$3" "$4" "$5" >"$rev"
}
MINOR='[{"severity": "minor", "path": "a.txt", "line": 2, "body": "a small note"}]'
BLOCKER='[{"severity": "blocker", "path": "a.txt", "line": 2, "body": "this breaks"}]'
CI1='{"check": "unit", "run": 501, "job": 7001, "reason": "timing-related, unrelated to the diff"}'
CI2='{"check": "e2e", "run": 501, "job": 7002, "reason": "timing-related, unrelated to the diff"}'

# --- acceptances
mkjob; review approve "Looks good." "$MINOR" '[]' '[]'
accept "S16-AC-4 a valid review is accepted and written as review.json, equal to the input"
mkjob; review approve "Looks good." '[]' '[]' '[]'
accept "S16-AC-4 an approve with no findings is accepted (informational checks.md sections are not failed checks)"
mkjob; review request_changes "Fix it." "$BLOCKER" '[]' '[]'
accept "S16-AC-4 request_changes with a blocker finding is accepted"
mkjob; review request_changes "Fix it." '[{"severity": "major", "body": "a general finding, no path"}]' '[]' '[]'
accept "S16-AC-4 request_changes with a general major finding (no path) is accepted"
mkjob; review approve "ok" '[{"severity": "nit", "path": "a.txt", "line": 1, "body": "context line"}]' '[]' '[]'
accept "S16-AC-4 a finding on a context line of a hunk counts as a diff line"
mkjob; review approve "ok" '[{"severity": "nit", "path": "dir/b.txt", "line": 12, "body": "added line"}]' '[]' '[]'
accept "S16-AC-4 a finding on an added line of a second file is on a diff line"
mkjob; review approve "ok" '[{"severity": "minor", "path": "a.txt", "line": 99, "outside_diff": true, "body": "elsewhere"}]' '[]' '[]'
accept "S16-AC-4 a finding marked outside_diff is accepted whatever its line"
mkjob prior-threads.json
review approve "ok" "$MINOR" '[{"id": "thr-1", "status": "addressed"}, {"id": "thr-2", "status": "addressed"}]' '[]'
accept "S16-AC-4 earlier threads all addressed with approve are accepted"
mkjob prior-threads.json
review request_changes "ok" "$MINOR" '[{"id": "thr-1", "status": "outstanding"}, {"id": "thr-2", "status": "addressed"}]' '[]'
accept "S16-AC-4 an outstanding earlier thread with request_changes is accepted"
mkjob; review approve "Not the Frozen lines approved line: see below." '[{"severity": "nit", "body": "mentions Frozen lines approved mid-line"}]' '[]' '[]'
accept "S16-AC-4 Frozen lines approved elsewhere than at a line's start is accepted"
mkjob "" ci-failing.json; review approve "ci is timing" "$MINOR" '[]' "[$CI1, $CI2]"
accept "S16-AC-9 approve is accepted when the only failing jobs are named in ci (no blocker, major or outstanding thread)"
mkjob "" ci-failing.json
review request_changes "blocker names one job" '[{"severity": "blocker", "path": "a.txt", "line": 2, "job": 7001, "body": "unit fails because of this"}]' '[]' "[$CI2]"
accept "S16-AC-9 a failing job named by a blocker finding's job is accepted (the other one in ci)"
mkjob "" ci-failing.json
review request_changes "major names one job" '[{"severity": "major", "job": 7001, "body": "unit fails because of this"}]' '[]' "[$CI2]"
accept "S16-AC-9 a failing job named by a major finding's job is accepted"
mkjob "" "" checks-failed.md; review request_changes "spec broken" '[{"severity": "blocker", "path": "a.txt", "line": 2, "body": "check-regime fails"}]' '[]' '[]'
accept "S16-AC-4 a failed check of checks.md with a blocker finding is accepted"

# --- S16-AC-4 rejections
mkjob; review approve "bad" "$BLOCKER" '[]' '[]'
reject "S16-AC-4 approve with a blocker finding is rejected, naming the verdict" verdict
mkjob; review approve "bad" '[{"severity": "major", "body": "serious"}]' '[]' '[]'
reject "S16-AC-4 approve with a major finding is rejected, naming the verdict" verdict
mkjob; review request_changes "bad" "$MINOR" '[]' '[]'
reject "S16-AC-4 request_changes with only minor findings is rejected, naming the verdict" verdict
mkjob; review request_changes "bad" '[]' '[]' '[]'
reject "S16-AC-4 request_changes with no findings is rejected, naming the verdict" verdict
mkjob prior-threads.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "outstanding"}, {"id": "thr-2", "status": "addressed"}]' '[]'
reject "S16-AC-4 approve with an outstanding earlier thread is rejected, naming the verdict" verdict
mkjob; review approve "bad" '[{"severity": "minor", "path": "a.txt", "line": 99, "body": "anchor off the diff"}]' '[]' '[]'
reject "S16-AC-4 an anchor on a line outside every hunk, not marked outside_diff, is rejected naming path and line" a.txt 99
mkjob; review approve "bad" '[{"severity": "minor", "path": "other.txt", "line": 2, "body": "no such file in the diff"}]' '[]' '[]'
reject "S16-AC-4 an anchor in a file the diff does not touch is rejected naming the path" other.txt
mkjob; review approve "bad" '[{"severity": "minor", "path": "a.txt", "line": 3, "outside_diff": false, "body": "the removed-side number"}]' '[]' '[]'
run
if [ "$rc" -eq 0 ]; then pass "S16-AC-4 (control) a.txt line 3 is a context line of the new side"; else fail "S16-AC-4 (control) a.txt line 3 is a context line of the new side ($out)"; fi
mkjob; review approve "bad" '[{"severity": "minor", "path": "dir/b.txt", "line": 9, "body": "above the hunk"}]' '[]' '[]'
reject "S16-AC-4 an anchor just above a hunk is rejected naming path and line" dir/b.txt 9
mkjob prior-threads.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "addressed"}]' '[]'
reject "S16-AC-4 an earlier thread of prior.json without a status is rejected naming its id" thr-2
mkjob prior-threads.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "addressed"}, {"id": "thr-2"}]' '[]'
reject "S16-AC-4 an earlier thread listed with no status is rejected naming its id" thr-2
mkjob prior-threads.json
review approve "bad" "$MINOR" '[]' '[]'
reject "S16-AC-4 no thread statuses at all are rejected naming each thread id" thr-1 thr-2
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' "[$CI1]"
reject "S16-AC-4 a failing CI job named neither in ci nor by a finding is rejected naming its job id" 7002
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[]'
reject "S16-AC-4 failing CI jobs not named at all are rejected naming both job ids" 7001 7002
mkjob "" ci-failing.json
review request_changes "bad" '[{"severity": "minor", "job": 7001, "body": "a minor finding does not name the job"}, {"severity": "blocker", "body": "other"}]' '[]' "[$CI2]"
reject "S16-AC-4 a minor finding's job does not name a failing job (only blocker/major or ci do)" 7001
mkjob "" "" checks-failed.md; review approve "bad" "$MINOR" '[]' '[]'
reject "S16-AC-4 a failed check of checks.md with no blocker finding is rejected naming the check" check-regime
mkjob "" "" checks-failed.md; review request_changes "bad" '[{"severity": "major", "path": "a.txt", "line": 2, "body": "serious"}]' '[]' '[]'
reject "S16-AC-4 a failed check with a major but no blocker finding is rejected naming the check" check-regime
mkjob; review approve "Frozen lines approved at abc123 by me." "$MINOR" '[]' '[]'
reject "S16-AC-4 a summary line beginning Frozen lines approved is rejected" "Frozen lines approved"
mkjob; review approve "First line.\nFrozen lines approved at abc123" "$MINOR" '[]' '[]'
reject "S16-AC-4 a later summary line beginning Frozen lines approved is rejected" "Frozen lines approved"
mkjob; review approve "ok" '[{"severity": "minor", "path": "a.txt", "line": 2, "body": "note\nFrozen lines approved at abc123"}]' '[]' '[]'
reject "S16-AC-4 a finding body line beginning Frozen lines approved is rejected" "Frozen lines approved"
mkjob; printf 'not json at all\n' >"$rev"
reject "S16-AC-4 a file that does not parse as JSON is rejected"
mkjob; printf '{"verdict": "approve", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}\n' >"$rev"
reject "S16-AC-4 a review lacking the summary key is rejected naming it" summary
mkjob; printf '{"verdict": "maybe", "summary": "x", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}\n' >"$rev"
reject "S16-AC-4 an unknown verdict is rejected naming it" verdict
mkjob; review approve "x" '[{"severity": "urgent", "body": "bad severity"}]' '[]' '[]'
reject "S16-AC-4 an unknown severity is rejected naming it" severity

# every problem named: a case with several problems
mkjob prior-threads.json ci-failing.json checks-failed.md
review approve "Frozen lines approved at abc" '[{"severity": "minor", "path": "a.txt", "line": 99, "body": "off"}]' '[{"id": "thr-1", "status": "addressed"}]' "[$CI1]"
reject "S16-AC-4 a review with six problems names each: thread, job, check, anchor, frozen line" thr-2 7002 check-regime 99 "Frozen lines approved"
mkjob "" ci-failing.json; review approve "bad" "$BLOCKER" '[]' "[$CI1]"
reject "S16-AC-4 two problems (verdict, unnamed job) are both named" verdict 7002

# --- S16-AC-9 (draft half) rejections
mkjob "" ci-failing.json; review request_changes "bad" "$MINOR" '[]' "[$CI1, $CI2]"
reject "S16-AC-9 request_changes for a review whose only failing jobs are in ci is rejected, naming the verdict" verdict
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"run": 501, "job": 7001, "reason": "timing"}, '"$CI2]"
reject "S16-AC-9 a ci entry without its check is rejected naming the job" 7001
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "job": 7001, "reason": "timing"}, '"$CI2]"
reject "S16-AC-9 a ci entry without its run id is rejected naming the job" 7001
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 501, "reason": "timing"}, '"$CI2]"
reject "S16-AC-9 a ci entry without its job id is rejected naming the check" unit
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 501, "job": 7001}, '"$CI2]"
reject "S16-AC-9 a ci entry without its reason is rejected naming the job" 7001
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 501, "job": 7001, "reason": ""}, '"$CI2]"
reject "S16-AC-9 a ci entry with an empty reason is rejected naming the job" 7001
mkjob "" ci-failing.json
review approve "bad" "$MINOR" '[]' "[$CI1, $CI2, "'{"check": "build", "run": 501, "job": 7000, "reason": "timing"}]'
reject "S16-AC-9 a ci entry naming a job that is not failing (success in ci.json) is rejected naming it" 7000
mkjob; review approve "bad" "$MINOR" '[]' "[$CI1]"
reject "S16-AC-9 a ci entry when ci.json has no failing job is rejected naming the job" 7001
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 999, "job": 7001, "reason": "wrong run"}, '"$CI2]"
reject "S16-AC-9 a ci entry whose run id is not the failing job's run is rejected naming it" 999
mkjob prior-threads.json ci-failing.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "outstanding"}, {"id": "thr-2", "status": "addressed"}]' "[$CI1, $CI2]"
reject "S16-AC-9 approve with failing jobs in ci but an outstanding thread is rejected naming the verdict" verdict
mkjob "" ci-failing.json; review approve "bad" "$BLOCKER" '[]' "[$CI1, $CI2]"
reject "S16-AC-9 approve with failing jobs in ci but a blocker finding is rejected naming the verdict" verdict

# nothing is written next to the job when it rejects: the job folder holds review.json only after an accepted draft
mkjob; review approve "x" "$BLOCKER" '[]' '[]'
run
extra=$(cd "$job" && ls | grep -v '^context$' | grep -v '^in.json$')
[ "$rc" -eq 1 ] && [ -z "$extra" ] && pass "S16-AC-4 a rejected draft (exit 1) writes nothing in the job folder" || fail "S16-AC-4 a rejected draft (exit 1) writes nothing in the job folder (rc=$rc, found: $extra)"

# --- round 2: stricter naming, old-side numbers, missing context files, line breaks, ci/thread/owner_decision rules
od=$src/testdata/reviewer/draft-job-old
# strict <name> <lines|any> <spec>...: exit 1, no review.json, no Traceback, exactly <lines> non-empty output lines, and for
# each spec one output line holding every `|`-separated part of it; a spec starting `!` must appear on no line at all
strict() {
	_n=$1; _c=$2; shift 2
	run
	_ok=1; _why=
	[ "$rc" -eq 1 ] || { _ok=0; _why="$_why rc=$rc;"; }
	[ ! -e "$job/review.json" ] || { _ok=0; _why="$_why review.json written;"; }
	if has Traceback; then _ok=0; _why="$_why Traceback;"; fi
	_got=$(printf '%s\n' "$out" | grep -c .)
	if [ "$_c" = any ]; then [ "$_got" -ge 1 ] || { _ok=0; _why="$_why no message line;"; }
	else [ "$_got" -eq "$_c" ] || { _ok=0; _why="$_why $_got lines, want $_c;"; }; fi
	for _s in "$@"; do
		case $_s in
		'!'*) if has "${_s#!}"; then _ok=0; _why="$_why names ${_s#!};"; fi ;;
		*)
			printf '%s\n' "$out" >"$G/cur"; _rest=$_s
			while :; do
				_p=${_rest%%|*}
				grep -F -- "$_p" "$G/cur" >"$G/cur.n"; mv "$G/cur.n" "$G/cur"
				[ "$_rest" != "$_p" ] || break
				_rest=${_rest#*|}
			done
			[ -s "$G/cur" ] || { _ok=0; _why="$_why no one line with $_s;"; } ;;
		esac
	done
	if [ "$_ok" -eq 1 ]; then pass "$_n"; else fail "$_n ($_why got: $out)"; fi
}
# rawrev <json>: write $rev as given. ownrev <owner_decision json>: a valid review with that owner_decision
rawrev() { printf '%s\n' "$1" >"$rev"; }
ownrev() { printf '{"verdict": "approve", "summary": "ok", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": %s, "ci": []}\n' "$1" >"$rev"; }
# mkjobold: a job folder whose diff is the old-side fixture (hunks -20,4 +20,2 and -40,2 +38,3)
mkjobold() { mkjob; cp "$od/context/diff.patch" "$job/context/diff.patch"; }
OKREV='{"verdict": "approve", "summary": "ok", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}'

# one line per problem, naming it; a problem of one kind names nothing of another
mkjob; review approve "bad" "$BLOCKER" '[]' '[]'
strict "S16-AC-4 a verdict-only problem is one line naming the verdict, no thread id nor path" 1 verdict '!thr-' '!a.txt' '!Frozen lines approved'
mkjob; review request_changes "bad" "$MINOR" '[]' '[]'
strict "S16-AC-4 request_changes with a minor finding: one verdict line, no path nor job" 1 verdict '!a.txt' '!thr-' '!7001'
mkjob prior-threads.json; review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "addressed"}]' '[]'
strict "S16-AC-4 a thread-only problem is one line naming thread and its id, never verdict nor Frozen lines approved" 1 'thread|thr-2' '!verdict' '!Frozen lines approved' '!thr-1'
mkjob; review approve "bad" '[{"severity": "minor", "path": "a.txt", "line": 99, "body": "off"}]' '[]' '[]'
strict "S16-AC-4 an anchor-only problem is one line holding path and line together, never verdict" 1 'a.txt|99' '!verdict' '!Frozen lines approved' '!thr-'
mkjob; review approve "bad" '[{"severity": "minor", "path": "a.txt", "line": 98, "body": "off"}, {"severity": "nit", "path": "dir/b.txt", "line": 99, "body": "off"}]' '[]' '[]'
strict "S16-AC-4 two off-diff anchors are two lines, each with its own path and line" 2 'a.txt|98' 'dir/b.txt|99' '!verdict'
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' "[$CI1]"
strict "S16-AC-4 a job-only problem is one line naming job and its id, never verdict" 1 'job|7002' '!verdict' '!Frozen lines approved' '!7001' '!thr-'
mkjob "" "" checks-failed.md; review approve "bad" "$MINOR" '[]' '[]'
strict "S16-AC-4 a check-only problem is one line naming check and its name, never verdict" 1 'check|check-regime' '!verdict' '!Frozen lines approved' '!check-coverage'
mkjob; review approve "Frozen lines approved at abc1234" "$MINOR" '[]' '[]'
strict "S16-AC-4 a Frozen-lines-only problem is one line naming it, never verdict nor thread" 1 'Frozen lines approved' '!verdict' '!thr-' '!a.txt'
mkjob; review approve "ok" '[{"severity": "minor", "path": "a.txt", "line": 2, "body": "note\nFrozen lines approved at abc1234"}]' '[]' '[]'
strict "S16-AC-4 a Frozen line in a finding body is one line, not naming the verdict" 1 'Frozen lines approved' '!verdict'
mkjob prior-threads.json ci-failing.json checks-failed.md
review approve "Frozen lines approved at abc" '[{"severity": "minor", "path": "a.txt", "line": 99, "body": "off"}]' '[{"id": "thr-1", "status": "addressed"}]' "[$CI1]"
strict "S16-AC-4 five problems are five lines, each naming its own kind and identifier" 5 'thread|thr-2' 'job|7002' 'check|check-regime' 'a.txt|99' 'Frozen lines approved' '!verdict'
mkjob "" ci-failing.json; review approve "bad" "$BLOCKER" '[]' "[$CI1]"
strict "S16-AC-4 two problems are two lines: the verdict and the unnamed job" 2 verdict 'job|7002' '!thr-'
mkjob prior-threads.json; review approve "mentions thr-2 and check-regime and 7002 in prose" "$BLOCKER" '[{"id": "thr-1", "status": "addressed"}, {"id": "thr-2", "status": "addressed"}]' '[]'
strict "S16-AC-4 identifiers echoed from the input do not make a verdict-only line name a thread, check or job" 1 verdict '!thr-' '!check-regime' '!7002'
mkjob; review approve "bad" '[{"severity": "minor", "path": "a\nb.txt", "line": 99, "body": "off"}]' '[]' '[]'
strict "S16-AC-4 a path holding a line break still gives one line for its one problem" 1 '99'

# no output of draft holds a Traceback, whatever the shape of the review or the context
mkjob "" ci-failing.json; rawrev '{"verdict": "request_changes", "summary": "s", "findings": [{"severity": "blocker", "job": [1], "body": "x"}], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": []}'
strict "S16-AC-4 a finding whose job is a list is rejected without a Traceback" any
mkjob "" ci-failing.json; rawrev '{"verdict": "approve", "summary": "s", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": [{"check": "unit", "run": 501, "job": [1], "reason": "r"}]}'
strict "S16-AC-9 a ci entry whose job is a list is rejected without a Traceback" any
mkjob "" ci-failing.json; rawrev '{"verdict": "approve", "summary": "s", "findings": [], "threads": [], "frozen_lines_changed": 0, "owner_decision": [], "ci": [{"check": "unit", "run": 501, "job": {"a": 1}, "reason": "r"}]}'
strict "S16-AC-9 a ci entry whose job is an object is rejected without a Traceback" any
mkjob; rawrev '{"verdict": "approve", "summary": "s", "findings": [null, 3], "threads": [1, null], "frozen_lines_changed": [], "owner_decision": [], "ci": [1, "x"]}'
strict "S16-AC-4 entries of the wrong type are rejected without a Traceback" any
mkjob; head -c 100000 /dev/zero | tr '\0' '[' >"$rev"
strict "S16-AC-4 a deeply nested JSON is rejected without a Traceback" any
mkjob; review approve "ok" '[]' '[]' '[]'; printf '{"head": "abc123", "runs": [], "failing": [{"check": "unit", "run": 501, "job": [1]}]}\n' >"$job/context/ci.json"
strict "S16-AC-4 a ci.json whose failing job id is a list is rejected without a Traceback" any ci.json

# S16-AC-4 old-side line numbers are not diff lines (hunk -20,4 +20,2: new lines 20-21; second hunk new 38-40)
mkjobold; review approve "ok" '[{"severity": "nit", "path": "old.txt", "line": 20, "body": "ctx"}, {"severity": "nit", "path": "old.txt", "line": 21, "body": "ctx"}, {"severity": "nit", "path": "old.txt", "line": 39, "body": "added"}, {"severity": "nit", "path": "old.txt", "line": 40, "body": "ctx"}]' '[]' '[]'
accept "S16-AC-4 (control) new-side lines 20, 21 of the shrinking hunk and 39, 40 of the next hunk are diff lines"
mkjobold; review approve "bad" '[{"severity": "minor", "path": "old.txt", "line": 22, "body": "removed on the old side"}]' '[]' '[]'
strict "S16-AC-4 a line that exists only on the old side (22, past the new range) is rejected naming path and line on one line" 1 'old.txt|22'
mkjobold; review approve "bad" '[{"severity": "minor", "path": "old.txt", "line": 23, "body": "old keep23"}]' '[]' '[]'
strict "S16-AC-4 old-side line 23 (the context line keep23 of the old numbering) is rejected naming path and line" 1 'old.txt|23'
mkjobold; review approve "bad" '[{"severity": "minor", "path": "old.txt", "line": 41, "body": "old-numbered keep41"}]' '[]' '[]'
strict "S16-AC-4 line 41, beyond the second hunk's new range, is rejected naming path and line" 1 'old.txt|41'
mkjobold; review approve "bad" '[{"severity": "minor", "path": "old.txt", "line": 30, "body": "between hunks"}]' '[]' '[]'
strict "S16-AC-4 a line between the two hunks is rejected naming path and line" 1 'old.txt|30'

# S16-AC-4 a missing or unparseable context file is a rejection naming the file
for f in ci.json prior.json checks.md diff.patch; do
	mkjob; rm "$job/context/$f"; rawrev "$OKREV"
	strict "S16-AC-4 a job folder without $f is rejected, naming the file on one line" 1 "$f"
done
for f in ci.json prior.json; do
	mkjob; printf 'not json {\n' >"$job/context/$f"; rawrev "$OKREV"
	strict "S16-AC-4 a $f that is not JSON is rejected, naming the file on one line" 1 "$f"
done
mkjob; rm -r "$job/context"; rawrev "$OKREV"
strict "S16-AC-4 a job folder without its context folder is rejected without a Traceback" any

# S16-AC-4 every line break splits a line, as feedback.py (splitlines) does
mkjob; review approve 'x\rFrozen lines approved at abc1234' "$MINOR" '[]' '[]'
strict "S16-AC-4 a summary line after a CR line break beginning Frozen lines approved is rejected" 1 'Frozen lines approved'
mkjob; review approve 'x\r\nFrozen lines approved at abc1234' "$MINOR" '[]' '[]'
strict "S16-AC-4 a summary line after a CRLF beginning Frozen lines approved is rejected" 1 'Frozen lines approved'
for u in u000b u000c u001c u0085 u2028 u2029; do
	mkjob; review approve "x\\${u}Frozen lines approved at abc1234" "$MINOR" '[]' '[]'
	strict "S16-AC-4 a summary line after the line break \\$u beginning Frozen lines approved is rejected" 1 'Frozen lines approved'
done
mkjob; review approve "ok" '[{"severity": "minor", "path": "a.txt", "line": 2, "body": "note\rFrozen lines approved at abc1234"}]' '[]' '[]'
strict "S16-AC-4 a finding body line after a CR line break beginning Frozen lines approved is rejected" 1 'Frozen lines approved'

# S16-AC-9 / S16-AC-4 ci entries, thread ids and owner_decision
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit-other", "run": 501, "job": 7001, "reason": "timing"}, '"$CI2]"
strict "S16-AC-9 a ci entry whose check differs from the failing job's check is rejected naming the job and the check" 1 '7001|check'
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 501, "job": 7001, "reason": "   "}, '"$CI2]"
strict "S16-AC-9 a ci entry whose reason is only spaces is rejected naming the job and the reason" 1 '7001|reason'
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' '[{"check": "unit", "run": 501, "job": 7001, "reason": "\t"}, '"$CI2]"
strict "S16-AC-9 a ci entry whose reason is only a tab is rejected naming the job and the reason" 1 '7001|reason'
mkjob prior-threads.json; review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "addressed"}, {"id": "thr-2", "status": "addressed"}, {"id": "thr-9", "status": "addressed"}]' '[]'
strict "S16-AC-4 a threads entry whose id is not in prior.json is rejected naming thread and its id" 1 'thread|thr-9' '!verdict' '!thr-1' '!thr-2'
mkjob; review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "addressed"}]' '[]'
strict "S16-AC-4 a threads entry is rejected when prior.json holds no thread at all" 1 'thread|thr-1'
mkjob; ownrev '["a reason the owner must decide"]'
accept "S16-AC-4 (control) an owner_decision entry that is non-empty text is accepted"
for od1 in '[""]' '["   "]' '[1]' '[null]' '[["x"]]' '[{"a": 1}]' '["ok", ""]'; do
	mkjob; ownrev "$od1"
	strict "S16-AC-4 owner_decision $od1 (not non-empty text only) is rejected naming owner_decision" 1 owner_decision '!verdict'
done

# round 3 (S16-AC-9): a ci entry without its job id is rejected on its own, every failing job of ci.json properly named
mkjob "" ci-failing.json; review approve "bad" "$MINOR" '[]' "[$CI1, $CI2, "'{"check": "unit", "run": 501, "reason": "timing"}]'
strict "S16-AC-9 an extra ci entry without its job id (every failing job named properly) is rejected on one line naming the entry and the job" 1 'ci entry|job' '!verdict' '!failing CI job'

# round 3 (S16-AC-4, S16-AC-9): a ci.json without a usable failing list does not read as "no failing job" (fail open), and a
# thread id listed twice is not settled by the last status
for cj in '{"head": "abc123", "runs": []}' '{"head": "abc123", "runs": [], "failing": null}' '{"head": "abc123", "runs": [], "failing": "none"}'; do
	mkjob; review approve "ok" '[]' '[]' '[]'; printf '%s\n' "$cj" >"$job/context/ci.json"
	strict "S16-AC-9 an approve is rejected when ci.json is $cj (failing absent, null or not a list), on one line naming ci.json and failing" 1 'ci.json|failing' '!verdict'
done
mkjob prior-threads.json
review approve "ok" "$MINOR" '[{"id": "thr-1", "status": "outstanding"}, {"id": "thr-1", "status": "addressed"}, {"id": "thr-2", "status": "addressed"}]' '[]'
strict "S16-AC-4 a thread id listed twice (outstanding then addressed) is rejected on a line naming the thread and its id, not thr-2" any 'thread|thr-1' '!thr-2'
if printf '%s\n' "$out" | grep -qiE 'repeat|twice|duplicate|more than once|again'; then pass "S16-AC-4 the thread line says the id is repeated"
else fail "S16-AC-4 the thread line says the id is repeated (want repeat|twice|duplicate|more than once|again; got: $out)"; fi
mkjob prior-threads.json
review approve "ok" "$MINOR" '[{"id": "thr-1", "status": "addressed"}, {"id": "thr-1", "status": "addressed"}, {"id": "thr-2", "status": "addressed"}]' '[]'
strict "S16-AC-4 a thread id listed twice with the same status is rejected on one line naming the thread and its id, not thr-2" 1 'thread|thr-1' '!thr-2' '!verdict'


# round 4 (S16-AC-4): a thread status other than the two words is rejected whatever its type, a hunk header without a count
# (git's one-line range) counts one line, and outside_diff is the boolean true only
mkjob prior-threads.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": "Outstanding"}, {"id": "thr-2", "status": "addressed"}]' '[]'
strict "S16-AC-4 a thread status of another spelling (Outstanding) is rejected on one line naming the thread and its id, not the verdict" 1 'thread|thr-1' '!verdict' '!thr-2'
mkjob prior-threads.json
review approve "bad" "$MINOR" '[{"id": "thr-1", "status": true}, {"id": "thr-2", "status": "addressed"}]' '[]'
strict "S16-AC-4 a thread status that is not text (true) is rejected on one line naming the thread and its id, not the verdict" 1 'thread|thr-1' '!verdict' '!thr-2'
mkjob; printf 'diff --git a/c.txt b/c.txt\nindex 1111111..2222222 100644\n--- a/c.txt\n+++ b/c.txt\n@@ -1 +1 @@\n-old\n+new\n' >"$job/context/diff.patch"
review approve "ok" '[{"severity": "nit", "path": "c.txt", "line": 1, "body": "the one added line of a hunk without counts"}]' '[]' '[]'
accept "S16-AC-4 a finding on line 1 of a hunk headed @@ -1 +1 @@ (no counts) is on a diff line"
mkjob; review approve "bad" '[{"severity": "minor", "path": "a.txt", "line": 99, "outside_diff": "false", "body": "text is not the boolean true"}]' '[]' '[]'
strict "S16-AC-4 outside_diff given as the text false does not excuse an anchor off the diff: one line holding path and line" 1 'a.txt|99' '!verdict'


[ "$fails" -eq 0 ]
