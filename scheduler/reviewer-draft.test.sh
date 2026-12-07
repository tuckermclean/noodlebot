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

[ "$fails" -eq 0 ]
