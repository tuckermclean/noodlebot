#!/bin/bash
# S17 review-loop (slice 2): S17-AC-3 wait conditions (draft, settle, CI running, a live session on the PR's unit;
# SCHED_REVIEW_SETTLE default 600), S17-AC-2 one pass / one PR / a pass not started twice and the throttle hold, and
# S17-AC-5 the pause file $NOODLEBOT_DATA/state/review.stop stopping the reviewer alone. Fixture: testdata/lib/loop-s17.sh.
# Worlds (each a loop on its own fake forge):
#   se     a head within a small SCHED_REVIEW_SETTLE=1: candidates sees it first then prepares nothing until the
#          settle time ends and the review follows
#   sexp   SCHED_REVIEW_SETTLE unset: candidates gets --settle 600; review/51/seen seeded 590 s ago waits settling,
#          review/52/seen seeded 610 s ago is reviewed; PR 53 is a draft and PR 54 has CI running (both seeded seen
#          610 s ago, so once released they are eligible at once)
#   live   a bot PR on branch node/S51-alpha with a live node session (node/S51/session.pid) and a PR with a live
#          feedback session (pr/15/session.pid): neither is reviewed while its session runs; each is reviewed once it ends
#   one    two eligible PRs 21, 22; the first pass's candidates is held (wrapper in the scratch copy): later ticks start
#          no second pass and prepare nothing; released, each pass prepares one PR (21, then 22), one review each
#   th     SCHED_THROTTLE=1 with a rejected five-hour window: the review waits; once the window is allowed it is reviewed
#   pause  review.stop exists: node A01 and triage #90 start, the reviewer does not; removing review.stop reviews PR 31
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
unset TMPDIR USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s17.sh"

log_count() { local n; n=$(grep -cE -- "$2" "$(s17log "$1")" 2>/dev/null || true); echo "${n:-0}"; }
log_has() { [ "$(log_count "$1" "$2")" -ge 1 ]; }
cand_called() { [ "$(s17rev_n "$1" candidates)" -ge 1 ]; }
no_review_dir() { [ ! -e "$(s17state "$1")/review/$2" ] && [ "$(s17review_n "$1" "$2")" = 0 ]; }
reviewed_ok() { s17review_one "$1" "$2" "$3" "$S17_REV" APPROVED; }
pass_count() { local n; n=$(grep -cF -- "$2" "$S17/$1/pass.log" 2>/dev/null || true); echo "${n:-0}"; }
pass_has() { grep -qF -- "$2" "$S17/$1/pass.log" 2>/dev/null; }
candidate_pass_done() { cand_called "$1" && flock -n "$(s17state "$1")/review/pass.lock" true; }
se_seen() {
	candidate_pass_done se && grep -Fxq "$C11 $settle_now" "$(s17state se)/review/16/seen" 2>/dev/null
}
se_waits() { [ "$(s17calls se)" = 0 ] && [ "$(s17rev_n se prepare)" = 0 ] && [ "$(s17review_n se 16)" = 0 ]; }
live_waits() { [ "$(s17calls live)" = 0 ] && [ "$(s17rev_n live prepare)" = 0 ] && [ "$(s17review_n live 14)" = 0 ] && [ "$(s17review_n live 15)" = 0 ]; }
live_15_waits() { [ "$(s17review_n live 15)" = 0 ] && [ "$(s17review_n live 14)" = 1 ] && [ "$(s17calls live)" = 1 ]; }
one_pass_running_once() {
	[ "$(pass_count one candidates-start)" = 1 ] && [ "$(pass_count one candidates-end)" = 0 ] &&
		[ "$(pass_count one 'prepare ')" = 0 ] && [ "$(s17calls one)" = 0 ] && [ "$(s17review_n one 21)" = 0 ] &&
		[ "$(s17review_n one 22)" = 0 ]
}
one_prepare_per_pass() {
	awk '
	$1 == "candidates-start" { if (started && prep > 1) bad = 1; started = 1; prep = 0; starts++; next }
	$1 == "candidates-end" { ends++; next }
	$1 == "prepare" { prep++; preps++; ord = ord $2 " " }
	END { if (started && prep > 1) bad = 1; exit !(bad == 0 && starts >= 2 && starts - ends <= 1 && preps == 2 && ord == "21 22 ") }
	' "$S17/one/pass.log"
}
both_one() { s17review_one one 21 "$C21" "$S17_REV" APPROVED && s17review_one one 22 "$C22" "$S17_REV" APPROVED; }
start_review_once() { [ "$(log_count "$1" "started review/$2 ")" = 1 ]; }
sexp_ok() {
	[ "$(s17review_n sexp 51)" = 0 ] && [ "$(s17review_n sexp 52)" = 1 ] && [ "$(s17calls sexp)" = 1 ] &&
		[ "$(s17rev_n sexp prepare)" = 1 ] && [ ! -e "$(s17state sexp)/review/51/session.pid" ]
}
sexp_waits_draft_ci() {
	[ "$(s17review_n sexp 53)" = 0 ] && [ "$(s17review_n sexp 54)" = 0 ] && [ "$(s17rev_n sexp prepare)" = 1 ] &&
		[ ! -e "$(s17state sexp)/review/53/session.pid" ] && [ ! -e "$(s17state sexp)/review/54/session.pid" ]
}
sexp_reviews_ok() { reviewed_ok sexp 53 "$C53" && reviewed_ok sexp 54 "$C54"; }
th_pending() {
	local pr sha rest
	IFS=$'\t' read -r pr sha rest 2>/dev/null <"$(s17state th)/review/pending" &&
		[ "$pr" = 17 ] && [ "$sha" = "$C17" ]
}
th_waits() {
	th_pending &&
	[ "$(s17calls th)" = 0 ] && [ "$(s17review_n th 17)" = 0 ] && [ ! -e "$(s17state th)/review/17/session.pid" ]
}
pause_stopped() {
	[ "$(s17rev_n pause candidates)" = 0 ] && no_review_dir pause 31 && [ "$(s17rev_n pause prepare)" = 0 ]
}
batch_ready() {
	reviewed_ok live 14 "$C14" && both_one && reviewed_ok th 17 "$C17" && reviewed_ok pause 31 "$C3A" && sexp_reviews_ok
}

# Keep the fixture's call logger and run the real CLI with a clock local to reviewer eligibility.
# prepare calls candidates again, so both commands must use the same clock as the seen files.
clock_reviewer() {
	local d=$S17/$1/nb/scheduler
	mv "$d/reviewer-real.py" "$d/reviewer-clocked.py" || return 1
	cat >"$d/reviewer-real.py" <<'PYTHON'
import importlib.util
from pathlib import Path
import sys
from types import SimpleNamespace

here = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("reviewer", here / "reviewer-clocked.py")
reviewer = importlib.util.module_from_spec(spec)
spec.loader.exec_module(reviewer)
if sys.argv[1:2] in (["candidates"], ["prepare"]):
    now = int((here / "reviewer.now").read_text(encoding="utf-8"))
    reviewer.time = SimpleNamespace(time=lambda: now)
sys.exit(reviewer.main(sys.argv[1:]))
PYTHON
}
set_reviewer_clock() {
	local clock=$S17/$1/nb/scheduler/reviewer.now
	printf '%s\n' "$2" >"$clock.tmp" && mv -f "$clock.tmp" "$clock"
}
live_sessions_ready() {
	grep -qF -- "$livesh" "/proc/$l1/cmdline" 2>/dev/null &&
		grep -qF -- "$livesh" "/proc/$l2/cmdline" 2>/dev/null
}

for w in se sexp live one th pause; do s17new "$w" || { echo "FAIL: setup: $w run"; exit 1; }; done
# no S12 units in these worlds: their review PRs share numbers with loop-s17.test.sh and with each other (the S12 scope is asserted in loop-s17.test.sh's main world)
for w in se sexp live one th pause; do rm -f "$S17/$w/home/.config/noodlebot/units"; done
C11=$(s17branch se feat/p16 p16.txt 'p16' 'add p16')
C21=$(s17branch one feat/p21 p21.txt 'p21' 'add p21')
C22=$(s17branch one feat/p22 p22.txt 'p22' 'add p22')
C14=$(s17branch live node/S51-alpha p14.txt 'p14' 'add p14')
C15=$(s17branch live feat/p15 p15.txt 'p15' 'add p15')
C51=$(s17branch sexp feat/p51 p51.txt 'p51' 'add p51')
C52=$(s17branch sexp feat/p52 p52.txt 'p52' 'add p52')
C53=$(s17branch sexp feat/p53 p53.txt 'p53' 'add p53')
C54=$(s17branch sexp feat/p54 p54.txt 'p54' 'add p54')
C17=$(s17branch th feat/p17 p17.txt 'p17' 'add p17')
C3A=$(s17branch pause feat/p31 p31.txt 'p31' 'add p31')
[ -n "$C11" ] && [ -n "$C21" ] && [ -n "$C22" ] && [ -n "$C14" ] && [ -n "$C15" ] && [ -n "$C51" ] && [ -n "$C52" ] &&
	[ -n "$C53" ] && [ -n "$C54" ] && [ -n "$C17" ] && [ -n "$C3A" ] || { echo "FAIL: setup: branch commits"; exit 1; }

s17pr se 16 feat/p16 "$C11" "$S17_BOT" 1
s17ci se 8016 feat/p16 "$C11"
s17pr sexp 51 feat/p51 "$C51" "$S17_BOT" 1
s17pr sexp 52 feat/p52 "$C52" "$S17_BOT" 1
s17pr sexp 53 feat/p53 "$C53" "$S17_BOT" 1 1
s17pr sexp 54 feat/p54 "$C54" "$S17_BOT" 1
s17ci sexp 8031 feat/p51 "$C51"
s17ci sexp 8032 feat/p52 "$C52"
s17ci sexp 8033 feat/p53 "$C53"
s17ci sexp 8034 feat/p54 "$C54" in_progress ""
s17pr live 14 node/S51-alpha "$C14" "$S17_BOT" 1
s17pr live 15 feat/p15 "$C15" "$S17_BOT" 1
s17ci live 8014 node/S51-alpha "$C14"
s17ci live 8015 feat/p15 "$C15"
s17pr one 21 feat/p21 "$C21" "$S17_BOT" 1
s17pr one 22 feat/p22 "$C22" "$S17_BOT" 1
s17ci one 8021 feat/p21 "$C21"
s17ci one 8022 feat/p22 "$C22"
s17pr th 17 feat/p17 "$C17" "$S17_BOT" 1
s17ci th 8035 feat/p17 "$C17"
s17pr pause 31 feat/p31 "$C3A" "$S17_BOT" 1
s17ci pause 8036 feat/p31 "$C3A"
# live: a live process named run-session.sh for the node session and the pr/15 feedback session
livesh=$S17/live/sess/run-session.sh
mkdir -p "$S17/live/sess" "$(s17state live)/node/S51" "$(s17state live)/pr/15"
printf 'while :; do sleep 1; done\n' >"$livesh"
sh "$livesh" x S51 & l1=$!
sh "$livesh" x 15 & l2=$!
pids+=("$l1" "$l2")
wait_until 30 live_sessions_ready || { echo "FAIL: setup: live session processes"; exit 1; }
echo "$l1" >"$(s17state live)/node/S51/session.pid"
echo "$l2" >"$(s17state live)/pr/15/session.pid"
# Start with settled heads so the first candidates call exercises the live-session wait.
live_seen=$(( $(date +%s) - 1 ))
mkdir -p "$(s17state live)/review/14" "$(s17state live)/review/15"
printf '%s %s\n' "$C14" "$live_seen" >"$(s17state live)/review/14/seen"
printf '%s %s\n' "$C15" "$live_seen" >"$(s17state live)/review/15/seen"
# one: the reviewer wrapper that logs calls and holds the first candidates call until pass.gate exists
s17gate_reviewer one || { echo "FAIL: setup: reviewer wrapper"; exit 1; }
# th: a rejected five-hour window holds the throttle until it is allowed
mkdir -p "$S17/th/data/state"
printf '{"windows": {"five_hour": {"resetsAt": %s, "utilization": 1.0, "status": "rejected"}}}\n' $(( $(date +%s) + 3600 )) >"$S17/th/data/state/usage.json"
# pause: review.stop stops the reviewer; a ready node A01 and a labelled issue 90 are other units
s17issue pause 90 || { echo "FAIL: setup: pause issue"; exit 1; }
s17node pause A01 91 || { echo "FAIL: setup: pause node"; exit 1; }
mkdir -p "$S17/pause/data/state"
: >"$S17/pause/data/state/review.stop"

settle_now=1700000000
for w in se sexp; do
	clock_reviewer "$w" && set_reviewer_clock "$w" "$settle_now" ||
		{ echo "FAIL: setup: $w reviewer clock"; exit 1; }
done

# Seed and start sexp alongside the independent waits.
mkdir -p "$(s17state sexp)/review/51" "$(s17state sexp)/review/52" "$(s17state sexp)/review/53" "$(s17state sexp)/review/54"
printf '%s %s\n' "$C51" $((settle_now - 590)) >"$(s17state sexp)/review/51/seen"
printf '%s %s\n' "$C52" $((settle_now - 610)) >"$(s17state sexp)/review/52/seen"
printf '%s %s\n' "$C53" $((settle_now - 610)) >"$(s17state sexp)/review/53/seen"
printf '%s %s\n' "$C54" $((settle_now - 610)) >"$(s17state sexp)/review/54/seen"
s17loop sexp SCHED_RAMP=0
s17loop se SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
s17loop live SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
s17loop th SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1 SCHED_THROTTLE=1
s17loop pause SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1

echo "== S17-AC-3: wait conditions (settle, draft, CI, live session)"
s17okw se "S17-AC-3 setup: candidates is called at the new head" 30 se_seen
s17ok se "S17-AC-3: a head still within the settle time starts no review session and posts nothing" se_waits
set_reviewer_clock se "$((settle_now + 1))" || { echo "FAIL: setup: advance se reviewer clock"; exit 1; }
s17okw se "S17-AC-3: once the settle time ends the review follows" 45 reviewed_ok se 16 "$C11"
s17stop se

echo "== S17-AC-2: a pass is not started twice; a review session waits on a throttle hold"
s17okw th "S17-AC-2 setup: the throttle engages" 30 log_has th 'throttle engaged'
s17okw pause "S17-AC-5 setup: while review.stop exists the triage unit still starts" 30 log_has pause 'started triage of #90'
s17okw pause "S17-AC-5 setup: while review.stop exists the node unit still starts" 30 log_has pause 'started A01 '
s17okw live "S17-AC-3 setup: candidates checks the PRs with live sessions" 30 candidate_pass_done live
s17ok live "S17-AC-3: a live node session (node/S51, PR on node/S51-alpha) and a live feedback session (pr/15) each start no review session and post nothing" live_waits
s17okw th "S17-AC-2 setup: PR 17 is prepared and pending under the throttle" 30 th_pending
s17ok pause "S17-AC-5: with review.stop the reviewer starts no pass (no candidates call, no review dir, no prepare, nothing posted)" pause_stopped

# Keep the held pass's watchdog independent of waits in the other fixtures.
s17loop one SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
s17okw one "S17-AC-2 setup: the first review pass is running (candidates started)" 30 pass_has one candidates-start
# The heartbeat precedes review_tick. Two changes enclose a full tick in each loop.
s17ticks 2 one th || fail "S17-AC-2 setup: one and th each completed a tick while held"
s17ok one "S17-AC-2: a pass still running when later ticks come is not started twice (one candidates call, none finished, no prepare, nothing started)" one_pass_running_once
: >"$S17/one/pass.gate"

# Release the remaining holds.
rm -f "$(s17state live)/node/S51/session.pid"
kill "$l1" 2>/dev/null
s17ok th "S17-AC-2: under a throttle hold the review session does not start (no session, nothing posted)" th_waits
printf '{"windows": {"five_hour": {"resetsAt": %s, "utilization": 0.0, "status": "allowed"}}}\n' $(( $(date +%s) + 3600 )) >"$S17/th/data/state/usage.json"
rm -f "$S17/pause/data/state/review.stop"

echo "== S17-AC-3: the default settle time is 600 s and the remaining waits"
s17okw sexp "S17-AC-3 setup: candidates is called" 30 cand_called sexp
s17ok sexp "S17-AC-3: with SCHED_REVIEW_SETTLE unset candidates is called with --settle 600" test "$(s17rev_argv sexp candidates --settle)" = 600
s17okw sexp "S17-AC-3: a head seen 610 s ago is reviewed" 45 reviewed_ok sexp 52 "$C52"
s17ok sexp "S17-AC-3: a head seen 590 s ago still waits settling (no session, no prepare, no review; PR 52 reviewed once)" sexp_ok
s17ok sexp "S17-AC-3: a draft PR and a head with CI still running start no review session and post nothing (PRs 53, 54)" sexp_waits_draft_ci
# PR 51 stays at 590 seconds while the draft and CI waits end.
s17pr sexp 53 feat/p53 "$C53" "$S17_BOT" 1 0
s17ci sexp 8034 feat/p54 "$C54" completed success
s17okw live "S17-AC-3/AC-2/AC-5: once the waits end each review follows (node session ended, pass released, throttle open, review.stop removed, draft cleared, CI completed)" 90 batch_ready
s17ok one "S17-AC-2: each pass prepares one PR (21, then 22) and a pass reviews at most one PR" one_prepare_per_pass
s17ok one "S17-AC-2: PR 21 has one review session" start_review_once one 21
s17ok one "S17-AC-2: PR 22 has one review session" start_review_once one 22
s17ok pause "S17-AC-5: after review.stop is removed candidates is called" cand_called pause
s17ok sexp "S17-AC-3: after the draft clears PR 53 is reviewed and after CI completes PR 54 is reviewed (each once)" sexp_reviews_ok
for w in sexp one th pause; do s17stop "$w"; done
s17ok live "S17-AC-3: while the feedback session in pr/15 still runs its PR gets no review" live_15_waits
rm -f "$(s17state live)/pr/15/session.pid"
kill "$l2" 2>/dev/null
s17okw live "S17-AC-3: once the feedback session ends the review of its PR follows" 45 reviewed_ok live 15 "$C15"
s17ok live "S17-AC-3: both PRs' reviews ran (one review session each)" test "$(s17calls live)" = 2
s17stop live
loop_end
