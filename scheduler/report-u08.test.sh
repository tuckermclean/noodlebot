#!/bin/sh
# Tests scheduler/report.py: each open PR's review state in the status issue (U08-AC-1), the reviewer's items under
# "Waiting on you" (U08-AC-2) and the reviewer's own line (U08-AC-3).
#   sh scheduler/report-u08.test.sh
#
# THE CONTRACT these checks fix (with review-u08.test.sh).
# Inputs, all under the loop's state folder state/<name> (NOODLEBOT_DATA's state/ is its parent):
#   - review/<N>/<head sha>/record.json   the reviewer's record (reviewer.py post): outcome, verdict, event, first_line.
#   - review/<N>/candidate                the S17 snapshot: ONE line `<head sha> <state>`, <state> being reviewer.py
#                                         candidates' word verbatim (eligible, settling, CI running, session live, ...),
#                                         written by rename, never for a PR outside the work scope. It counts only when
#                                         its sha is the PR's current head.
#   - feedback/<N>.held                   G13: `head <sha>` / `rounds <count>`.
#   - review.log                          notices `<UTC time> <text>`; only those at or after the newest
#                                         `<UTC time> loop started for ...` line of status.log apply.
# Outputs:
#   - status issue body, outside "Waiting on you": a line with `PR #<N>` holding `reviewed at <7 chars>: approved`,
#     `reviewed at <7 chars>: changes requested`, or (a head with no record) `waiting for a review` and the reason
#     (`settling`, `CI running`, `session live`, `queued`; eligible or no snapshot of this head is `queued`); for a
#     head newer than a reviewed one the words are `waiting for a review of its new head`;
#   - report.json "review": object keyed by PR number (string), each entry with "state": a string holding that text.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fakegh_lib=$src/testdata/lib
. "$fakegh_lib/report-fakegh.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
ok() { name=$1; shift; if "$@"; then pass "$name"; else fail "$name"; fi; }
pyc_setup
. "$fakegh_lib/report-units.sh"
ustatus_init

NOODLEBOT_DATA=$tmp/root
export NOODLEBOT_DATA
state=$tmp/root/state/repo
mkdir -p "$state/feedback"
start='2026-12-01T10:00:00Z loop started for owner/repo, version abc1234'
echo "$start" >"$state/status.log"

sha() { printf '%s%03d%035d' "$1" "$2" 0; } # <2 hex chars> <PR>: a 40-character sha
cur() { sha ab "$1"; }
old() { sha cd "$1"; }
s7() { cur "$1" | cut -c1-7; }
record() { # <N> <sha> <outcome> <verdict|null> <event> <first line>
	mkdir -p "$state/review/$1/$2"
	v=$4
	[ "$v" = null ] || v="\"$v\""
	printf '{"outcome": "%s", "verdict": %s, "event": "%s", "first_line": "%s"}\n' "$3" "$v" "$5" "$6" >"$state/review/$1/$2/record.json"
}
approved() { record "$1" "$2" posted approve APPROVE "Approved at $2."; }
changes() { record "$1" "$2" posted request_changes REQUEST_CHANGES "Changes requested at $2."; }
comment() { record "$1" "$(cur "$1")" posted approve COMMENT "$2"; } # <N> <first line>
cand() { mkdir -p "$state/review/$1"; printf '%s %s\n' "$2" "$3" >"$state/review/$1/candidate"; }
held() { printf 'head %s\nrounds %s\n' "$2" "$3" >"$state/feedback/$1.held"; }

approved 601 "$(cur 601)"
changes 602 "$(cur 602)"
for n in 603 604 605 606 607; do approved "$n" "$(old "$n")"; done
cand 603 "$(cur 603)" settling
cand 604 "$(cur 604)" 'CI running'
cand 605 "$(cur 605)" 'session live'
cand 606 "$(cur 606)" eligible
cand 607 "$(old 607)" 'CI running' # the snapshot of an older head: ignored
comment 609 "Ready at $(cur 609) apart from the owner's approval of its frozen test lines."
comment 610 "Needs the owner's decision at $(cur 610): drop the old flag; change the default."
record 610 "$(cur 610)" posted request_changes COMMENT "Needs the owner's decision at $(cur 610): drop the old flag; change the default." # F3
comment 611 "Not approved at $(cur 611): the base's AGENTS.md names no frozen paths, so the frozen-line count could not be made."
comment 612 "Not approved at $(cur 612): the review's frozen-line count could not be read."
comment 613 "Not approved at $(cur 613): the frozen-line count of its last Fresh review could not be read."
record 614 "$(cur 614)" 'no verdict' null COMMENT "No verdict at $(cur 614): the review session gave no valid review; this head is left to the owner."
changes 615 "$(cur 615)"
held 615 "$(cur 615)" 3
approved 616 "$(cur 616)"
held 616 "$(old 616)" 3 # a hold of an older head
record 617 "$(old 617)" posted approve COMMENT "Ready at $(old 617) apart from the owner's approval of its frozen test lines."

publish() {
	pulls=
	: >"$state/open-prs.tsv"
	for n in 601 602 603 604 605 606 607 608 609 610 611 612 613 614 615 616 617; do
		pulls="$pulls${pulls:+, }$(upull "$n" "feat/p$n" "$(cur "$n")")"
		printf '%s\tfeat/p%s\t%s\tfalse\tMERGEABLE\n' "$n" "$n" "$(cur "$n")" >>"$state/open-prs.tsv"
	done
	usetpulls "[$pulls]"
}
go() { # one report run; $tmp/body, $tmp/wait ("Waiting on you") and $tmp/rest (everything else)
	urun "$state" || fail "report.py exits 0: $(tail -n 3 "$tmp/uerr")"
	uq "sorted((i for i in db['issues'].values() if 'noodlebot-status' in i['labels'] and i['title'].startswith('noodlebot log')), key=lambda i: i['number'])[-1]['body']" >"$tmp/body"
	awk '/^## Waiting on you/ {f=1; next} /^## / {f=0} f' "$tmp/body" >"$tmp/wait"
	awk '/^## Waiting on you/ {f=1; next} /^## / {f=0} !f' "$tmp/body" >"$tmp/rest"
}
line() { grep -E "PR #$1([^0-9]|\$)" "$2"; }
shows() { # <N> <text...>: one status line of PR N outside "Waiting on you" has every text
	n=$1
	shift
	l=$(line "$n" "$tmp/rest") || return 1
	for t in "$@"; do l=$(printf '%s\n' "$l" | grep -F -- "$t") || return 1; done
}
noreason() { n=$1; shift; line "$n" "$tmp/rest" >"$tmp/l" && ! grep -qE -- "$1" "$tmp/l"; }
jstate() { # <N>: report.json's review state of PR N
	pyc "import json,sys; print(((json.load(open(sys.argv[1])).get('review') or {}).get(sys.argv[2]) or {}).get('state', 'ABSENT'))" "$state/report.json" "$1"
}
jhas() { jstate "$1" | grep -qF -- "$2"; }
waits() { line "$1" "$tmp/wait" | grep -qF -- "PR #$1: $2"; }
unlisted() { ! line "$1" "$tmp/wait" >/dev/null; }
says() { grep -qF -- "$1" "$tmp/body"; }
nostates() { ! grep -qE 'reviewed at|waiting for a review' "$tmp/rest"; }
noline() { ! grep -q 'Reviewer:' "$tmp/body"; }

publish
go

echo "== U08-AC-1: the review state of each open PR"
ok "U08-AC-1: approved at the current head" shows 601 "reviewed at $(s7 601): approved"
ok "U08-AC-1: changes requested at the current head" shows 602 "reviewed at $(s7 602): changes requested"
ok "U08-AC-1: a new head that is settling" shows 603 'waiting for a review of its new head' settling
ok "U08-AC-1: a new head with CI running" shows 604 'waiting for a review of its new head' 'CI running'
ok "U08-AC-1: a new head with a session live" shows 605 'waiting for a review of its new head' 'session live'
ok "U08-AC-1: an eligible new head is queued" shows 606 'waiting for a review of its new head' queued
ok "U08-AC-1: a snapshot of an older head is ignored: queued" shows 607 'waiting for a review of its new head' queued
ok "U08-AC-1: the older head's snapshot reason is not shown" noreason 607 'CI running'
ok "U08-AC-1: a head with no record and no snapshot is queued" shows 608 'waiting for a review' queued
ok "U08-AC-1: report.json holds the approved state" jhas 601 "reviewed at $(s7 601): approved"
ok "U08-AC-1: report.json holds the changes-requested state" jhas 602 "reviewed at $(s7 602): changes requested"
ok "U08-AC-1: report.json holds the waiting state and its reason" jhas 604 'CI running'
ok "U08-AC-1: report.json holds the queued state" jhas 608 queued
ok "U08-AC-1: a posted COMMENT with verdict approve shows approved" shows 609 "reviewed at $(s7 609): approved"
ok "U08-AC-1: a posted COMMENT with verdict request_changes shows changes requested" shows 610 "reviewed at $(s7 610): changes requested"
ok "U08-AC-1: report.json holds the COMMENT's verdict" jhas 609 "reviewed at $(s7 609): approved"
before=$(for n in 601 604 608; do jstate "$n"; done)

echo "== U08-AC-2: the reviewer's items under Waiting on you"
ready='ready apart from your approval of its frozen test lines'
unread='its frozen-line count could not be made; your approval of its frozen test lines is needed'
ok "U08-AC-2: a frozen-line COMMENT at the head" waits 609 "reviewed at $(s7 609), $ready"
ok "U08-AC-2: an owner-decision COMMENT names its reasons" sh -c "grep -E 'PR #610: .*needs your decision: drop the old flag; change the default' '$tmp/wait'"
for n in 611 612 613; do
	ok "U08-AC-2: ($n) a count that could not be made or read has its own wording" waits "$n" "reviewed at $(s7 "$n"), $unread"
	ok "U08-AC-2: ($n) and is listed without the 'ready apart from' wording" sh -c "grep -F 'PR #$n:' '$tmp/wait' >'$tmp/l' && ! grep -qF 'ready apart from' '$tmp/l'"
done
ok "U08-AC-2: a no-verdict note at the head" waits 614 "the reviewer gave no verdict at $(s7 614)"
ok "U08-AC-2: a hold at the head names the rounds" waits 615 "changes requested at $(s7 615) after 3 rework rounds; your comment or review starts the next"
ok "U08-AC-2: an approved PR is not listed" unlisted 601
ok "U08-AC-2: a hold of an older head is not listed" unlisted 616
ok "U08-AC-2: a COMMENT at an older head is not listed" unlisted 617

rm -f "$state/feedback/615.held"
go
ok "U08-AC-2: once the hold is gone the PR is not listed" unlisted 615
ok "U08-AC-1: a run with no new record keeps report.json's review state" test "$(for n in 601 604 608; do jstate "$n"; done)" = "$before"
ok "U08-AC-1: and that kept state is a review state, not absent" jhas 601 'reviewed at'

echo "== U08-AC-3: the reviewer's own line"
note() { echo "2026-12-01T10:00:02Z $1" >"$state/review.log"; }
for m in 'no reviewer App token; nothing reviewed' 'no reviewer App login; nothing reviewed'; do
	note "$m"
	go
	ok "U08-AC-3: says 'Reviewer: $m'" says "Reviewer: $m"
	ok "U08-AC-3: ($m) no PR has a review state" nostates
done
# review a1 F2: a token or login notice removes the review states only; what waits on the owner stays listed
held 615 "$(cur 615)" 3
for m in 'no reviewer App token; nothing reviewed' 'no reviewer App login; nothing reviewed'; do
	note "$m"
	go
	ok "U08-AC-2: ($m) the frozen-line COMMENT is still listed" waits 609 "reviewed at $(s7 609), $ready"
	ok "U08-AC-2: ($m) the no-verdict note is still listed" waits 614 "the reviewer gave no verdict at $(s7 614)"
	ok "U08-AC-2: ($m) the rounds hold is still listed" waits 615 "changes requested at $(s7 615) after 3 rework rounds; your comment or review starts the next"
	ok "U08-AC-2: ($m) and still no PR has a review state" nostates
done
rm -f "$state/feedback/615.held"
note "no bot login; only the owner's PRs are reviewed"
go
ok "U08-AC-3: says there is no bot login and only the owner's PRs are reviewed" says "Reviewer: no bot login (~/.config/noodlebot/login); only the owner's PRs are reviewed"
ok "U08-AC-3: with no bot login a PR still has its review state" shows 601 "reviewed at $(s7 601): approved"

# a notice of an earlier loop start no longer applies
echo '2026-12-01T11:00:00Z loop started for owner/repo, version abc1234' >>"$state/status.log"
note 'no reviewer App token; nothing reviewed'
go
ok "U08-AC-3: an earlier loop start's notice says nothing" noline
ok "U08-AC-3: after it the PRs have their review states again" shows 601 "reviewed at $(s7 601): approved"

rm -f "$state/review.log"
: >"$tmp/root/state/review.stop"
go
ok "U08-AC-3: with review.stop it says 'Reviewer: paused'" says 'Reviewer: paused'
rm -f "$tmp/root/state/review.stop"

rm -rf "$state/review" "$state/feedback" "$state/report.json"
go
ok "U08-AC-3: with no review records at all there is no Reviewer line" noline
ok "U08-AC-3: with no review records at all no PR has a review state" nostates

[ "$fails" = 0 ] || { echo "FAIL: $fails check(s) failed"; exit 1; }
echo "PASS: report-u08"
