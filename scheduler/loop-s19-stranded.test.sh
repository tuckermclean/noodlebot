#!/bin/bash
# S19 slice E (S19-AC-5): a PR is not left without its review (#311). A node session that ended with an open PR, no QUESTION.md and no
# WAITING-PR after a hard limit or a provider error, whose PR's head has no `Fresh review (<verdict>) at <head>` comment, is not finished.
# Every loop has a root of its own, runs at the same time, on a fake forge with one open node PR (#30 on node/N01-first) and the
# unit's state as a restarted loop finds it: the session's pid gone, its log ending as the case says (testdata/lib/loop-s19.sh, slice E).
# The loops run with SCHED_PROFILES=a,b and the report step off; the test runs report.py itself for the Waiting-on-you section.
#   rs  limit end, no review comment, a held, b free: the node restarts as a resume on b (the fake harness's start under b), its rendered
#       unattended.md names the end reason, its start is given back (starts stays 1: the old session's start returned, the restart's counted)
#   od  the same with a `Fresh review` at an OLD head (a push after the review): the PR has no review at its head; restarts
#   pe  the same ending with a provider_error event (rc 1): restarts, and the reason names the provider error
#   wt  the same with a and b both under a balance hold: no start, no FAILED; exactly one Waiting-on-you item, naming PR #30, the end
#       reason ("usage limit") and the wait ("inference profile"); one status line for the streak naming PR #30 and the wait
#   fr  a `Fresh review` at the head: not restarted (stopped removed, "ended ... with a PR" as today); its comments were read
#   nm  the session ended normally (rc 0, a result) with a PR and no review: left as today; the comments are never read
#   qs  a QUESTION.md and a limit end: waits for the answer, no start; the comments are never read
#   sg  two ends in a row (slice E rework): the first (limit, no review at head H) strands the node and restarts it on b; a `Fresh review at H` is
#       posted at the SAME head (no push); the restart then ends on a limit: that end reads the comments again, no restart, a PR's end
#   The comment reads (`issue_comments` calls in the fake forge's call log, the report step being off; the feedback step reads pr_comments) are the stranded
#   check's: none for nm and qs, a few (not one a tick) for fr.
#   sh scheduler/loop-s19-stranded.test.sh
# Slice G (a rework of slice E, S19-AC-5, S19-AC-6, S19-AC-11): a session the LOOP stopped (a start timeout, a hang) while its node has an open PR
# with no Fresh review at its head is a stranded end caused by infrastructure. The unit is a restarted loop's: a live stand-in session of the real
# command line on profile a, launched and silent for 300 s (SCHED_HANG / SCHED_START_TIMEOUT 60 s: the loop stops it at its first check).
#   hg  a start event, a silent log, no live child: stopped as a hang; a in a cooldown, the start given back, the node restarts on b (no FAILED)
#   st  no start event: stopped as a start timeout; the same effects
#   hw  the hang with a and b both under a balance hold: no start, no FAILED, one Waiting-on-you item naming PR #30 and the inference profile
#   ah  S19-AC-6: both profiles auth-held (an auth provider_error on each, the loop's auth-hold records): report.py's start clause for the
#       waiting unit says it waits for an inference profile, and names the auth hold
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh
for v in $(env | cut -d= -f1 | grep -E '^(SCHED_|FAKE_|PICKUP|NOODLEBOT_|USAGE_|S09_|S08_|T06_|TMUX)'); do unset "$v"; done
unset GH_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-t06.sh"
. "$src/testdata/lib/loop-s19.sh"

s19profile a
s19profile b
NEVER=$T06/never   # a gate nobody opens: a restarted session stays running
R_RS=$(t6root rs) R_OD=$(t6root od) R_PE=$(t6root pe) R_WT=$(t6root wt) R_FR=$(t6root fr) R_NM=$(t6root nm) R_QS=$(t6root qs)
for R in "$R_RS" "$R_OD" "$R_PE" "$R_WT" "$R_FR" "$R_NM" "$R_QS"; do t6cap "$R" hold --profile a --kind balance 2>/dev/null; done
t6cap "$R_WT" hold --profile b --kind balance 2>/dev/null

s19strand "$R_RS" rs limit none
s19strand "$R_OD" od limit old
s19strand "$R_PE" pe perr none
s19strand "$R_WT" wt limit none
s19strand "$R_FR" fr limit head
s19strand "$R_NM" nm normal none
s19strand "$R_QS" qs limit none
echo "Q: which way?" >"$(s19unit "$R_QS" qs N01)/QUESTION.md"
s19sloop "$R_RS" rs T06_HOLD_START="$NEVER"
s19sloop "$R_OD" od T06_HOLD_START="$NEVER"
s19sloop "$R_PE" pe T06_HOLD_START="$NEVER"
s19sloop "$R_WT" wt
s19sloop "$R_FR" fr
s19sloop "$R_NM" nm
s19sloop "$R_QS" qs
# sg (a rework of slice E): the review is posted AFTER the first end, at the same head. Two ends of one unit in a row, so its loop starts at
# the top with the others: the first end (limit, no review) strands the node and the loop remembers "no review at this head"; the restart on
# b is held (T06_HOLD_START) until the test has put a `Fresh review at <head>` on the forge, as the restarted session would, no push; then it
# ends on a limit too (rc 1, a rejected reading and a limit result). A review posted after the first end must be seen at the second.
R_SG=$(t6root sg)
t6cap "$R_SG" hold --profile a --kind balance 2>/dev/null
s19strand "$R_SG" sg limit none
SG_HEAD=$s19head
GATE_SG=$T06/gate-sg
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-sg"}'
	t6usage 1.0 $(($(date +%s) + 7200)) rejected
	printf '%s\n' '{"t":null,"type":"result","subtype":"success","text":"You have hit your limit","cost":null,"turns":1,"limit":true}'
} >"$T06/s-sg.events"
s19sloop "$R_SG" sg T06_HOLD_START="$GATE_SG" FAKE_HARNESS_SCRIPT="$T06/s-sg.events" FAKE_HARNESS_RC=1
U_SG=$(s19unit "$R_SG" sg N01) S_SG=$(t6st "$R_SG" sg)
# slice G: a session the loop stops itself, on a node with a PR and no review (hg, st, hw), and two auth-held profiles (ah)
s19stuck() {   # ROOT NAME KIND (start|hang): s19strand's node and PR, its dead session replaced by a live stand-in on a that is old and silent
	local root=$1 n=$2 kind=$3 d now
	s19strand "$root" "$n" normal none
	d=$(s19unit "$root" "$n" N01)
	rm -f "$d/session.rc"
	now=$(date +%s)
	if [ "$kind" = hang ]; then printf '%s\n' '{"t":null,"type":"start","session":"sess-g","profile":"a"}' | tee "$d/events.jsonl" >"$d/session.jsonl"
	else : >"$d/events.jsonl"; : >"$d/session.jsonl"; fi
	s19live "$root" "$n" N01 a
	disown "$t6live_pid" 2>/dev/null
	touch -d "@$((now - 300))" "$d/session.pid" "$d/events.jsonl" "$d/session.jsonl"
}
R_HG=$(t6root hg) R_ST=$(t6root st) R_HW=$(t6root hw) R_AH=$(t6root ah)
t6cap "$R_HW" hold --profile a --kind balance 2>/dev/null
t6cap "$R_HW" hold --profile b --kind balance 2>/dev/null
s19stuck "$R_HG" hg hang
s19stuck "$R_ST" st start
s19stuck "$R_HW" hw hang
s19sloop "$R_HG" hg SCHED_HANG=60 T06_HOLD_START="$NEVER"
s19sloop "$R_ST" st SCHED_START_TIMEOUT=60 T06_HOLD_START="$NEVER"
s19sloop "$R_HW" hw SCHED_HANG=60
{
	printf '%s\n' '{"t":null,"type":"start","session":"sess-ah"}'
	printf '%s\n' '{"t":null,"type":"provider_error","kind":"auth","retry":null}'
} >"$T06/g-auth.events"
s19loop "$R_AH" ah FAKE_HARNESS_SCRIPT="$T06/g-auth.events" FAKE_HARNESS_RC=1 SCHED_PROFILES=a,b USAGE_PROBE=0 SCHED_REPORT=0
DL=$(($(date +%s) + 40))
U_RS=$(s19unit "$R_RS" rs N01) U_OD=$(s19unit "$R_OD" od N01) U_PE=$(s19unit "$R_PE" pe N01) U_WT=$(s19unit "$R_WT" wt N01)
U_FR=$(s19unit "$R_FR" fr N01) U_NM=$(s19unit "$R_NM" nm N01) U_QS=$(s19unit "$R_QS" qs N01)
S_RS=$(t6st "$R_RS" rs) S_WT=$(t6st "$R_WT" wt) S_FR=$(t6st "$R_FR" fr) S_NM=$(t6st "$R_NM" nm) S_QS=$(t6st "$R_QS" qs)

ge1() { [ "$(t6starts "$1")" -ge 1 ]; }
no_start() { [ "$(t6starts "$1")" = 0 ]; }
first_is() { [ "$(s19first "$1" "$2")" = "$3" ]; }   # first_is NAME ID PROFILE
restarted_once() { [ "$(t6starts rs)" -ge 1 ] && [ "$(cat "$U_RS/starts" 2>/dev/null)" = 1 ]; }   # a restart happened, and starts is the old 1 (not 2)
reason_is() { grep -qiE -- "last session ended: .*$2" "$1/unattended.md" 2>/dev/null; }   # reason_is UNIT REGEX: the resume section's reason
resume_sect() { grep -q 'RESUMING AFTER A STOP' "$1/unattended.md" 2>/dev/null; }
logs() { grep -qE -- "$2" "$1/status.log" 2>/dev/null; }   # logs STATE REGEX

echo "== S19-AC-5: a limit end with a PR whose head has no Fresh review: restarted on an eligible profile"
t6ok "S19-AC-5: limit end, PR without a review comment: the node is started again (rs)" dl ge1 rs
t6ok "S19-AC-5: ... on b, the eligible profile (a is held) (rs)" first_is rs N01 b
t6ok "S19-AC-5: ... as a resume: the rendered unattended.md has S04's resume section (rs)" resume_sect "$U_RS"
t6ok "S19-AC-5: ... and its end reason (usage limit) is recorded in it although the session ended with a PR (rs)" reason_is "$U_RS" 'usage limit'
t6ok "S19-AC-5: ... the end gave its start back: starts is still 1 (the old start returned, the restart counted; not 2) (rs)" restarted_once
t6ok "S19-AC-5: ... and the status log says the node started on profile b (rs)" logs "$S_RS" 'started N01 .*profile b'
t6ok "S19-AC-5: a PR whose last Fresh review is at an old head (a push after it) is restarted too, on b (od)" dl first_is od N01 b
t6ok "S19-AC-5: ... its resume section names the end reason (od)" reason_is "$U_OD" 'usage limit'
t6ok "S19-AC-5: a provider error end with a PR and no review is restarted on b (pe)" dl first_is pe N01 b
t6ok "S19-AC-5: ... its resume section names the provider error (pe)" reason_is "$U_PE" 'provider'

echo "== S19-AC-5: with no eligible profile the PR is one Waiting-on-you item and the log says so once"
s19tickwait wt 4
wt_items=$(s19waiting "$R_WT" wt)
item_count() { [ "$(printf '%s\n' "$wt_items" | grep -c '^- ')" = 1 ]; }
item_has() { printf '%s\n' "$wt_items" | grep -qiE -- "$1"; }
once_line() { [ "$(grep -cE 'PR #30.*inference profile' "$S_WT/status.log" 2>/dev/null)" = 1 ]; }
no_fail() { [ -z "$(ls "$U_WT"/FAILED 2>/dev/null)" ]; }
t6ok "S19-AC-5: a and b held: no start, however many ticks pass (wt)" no_start wt
t6ok "S19-AC-5: ... and no FAILED (wt)" no_fail
t6ok "S19-AC-5: the Waiting-on-you section of report.py has exactly one item (wt)" item_count
t6ok "S19-AC-5: ... it names PR #30 (wt)" item_has 'PR #30'
t6ok "S19-AC-5: ... it names the reason the session ended: usage limit (wt)" item_has 'usage limit'
t6ok "S19-AC-5: ... and that the PR waits for an inference profile (wt)" item_has 'inference profile'
t6ok "S19-AC-5: the status log says so once for the streak, naming PR #30 and the wait for an inference profile (wt)" once_line

echo "== S19-AC-5: a Fresh review at the head, a normal end and a question are not restarted"
s19tickwait fr 4; s19tickwait nm 4; s19tickwait qs 4
fr_reads() { local c; c=$(s19creads fr); [ "$c" -ge 1 ] && [ "$c" -le 3 ]; }
fr_end() { [ ! -e "$U_FR/stopped" ] && logs "$S_FR" 'session N01 ended \(rc 1\) with a PR'; }
nm_end() { [ ! -e "$U_NM/stopped" ] && logs "$S_NM" 'session N01 ended \(rc 0\) with a PR'; }
qs_end() { logs "$S_QS" 'session N01 ended \(rc 1\) with QUESTION.md'; }
t6ok "S19-AC-5: a Fresh review at the PR's head: the node is not started again (fr)" no_start fr
t6ok "S19-AC-5: ... its end is the one of a finished node as today: stopped removed, 'ended (rc 1) with a PR' (fr)" fr_end
t6ok "S19-AC-5: ... the loop read the PR's comments for it, a few times, not once a tick (fr)" fr_reads
t6ok "S19-AC-5: a session that ended normally (rc 0) with a PR and no review is left as today: no start (nm)" no_start nm
t6ok "S19-AC-5: ... stopped removed, 'ended (rc 0) with a PR' (nm)" nm_end
t6ok "S19-AC-5: ... and its PR's comments are not read (nm)" [ "$(s19creads nm)" = 0 ]
t6ok "S19-AC-5: a limit end with a PR and a QUESTION.md waits for its answer: no start (qs)" no_start qs
t6ok "S19-AC-5: ... its end is the question's: 'ended (rc 1) with QUESTION.md' (qs)" qs_end
t6ok "S19-AC-5: ... and its PR's comments are not read (qs)" [ "$(s19creads qs)" = 0 ]
echo "== S19-AC-5: a Fresh review posted at the stranded head after the first end is seen at the next end (sg)"
# the restart on b runs (held); the review comes at the SAME head, as the restarted session would post it; then the session ends on a limit
sg_started() { [ "$(t6starts sg)" -ge 1 ]; }
sg_ends() { [ "$(grep -cE 'session N01 ended \(rc 1\)' "$S_SG/status.log" 2>/dev/null)" -ge 2 ]; }
wait_until 30 sg_started
s19sfk sg head
t6gate "$GATE_SG"
wait_until 30 sg_ends
s19tickwait sg $(($(s19ticks sg) + 3))
sg_items=$(s19waiting "$R_SG" sg)
sg_end() { [ ! -e "$U_SG/stopped" ] && [ ! -e "$U_SG/stranded" ] && [ "$(grep -cE 'session N01 ended \(rc 1\) with a PR$' "$S_SG/status.log" 2>/dev/null)" = 1 ]; }
sg_noitem() { ! printf '%s\n' "$sg_items" | grep -qiE 'no Fresh review|inference profile'; }   # the PR may still be an item (a PR waits for its merge)
t6ok "S19-AC-5: a Fresh review posted at the same head after the first end: the node is not started a third time (sg)" [ "$(t6starts sg)" = 1 ]
t6ok "S19-AC-5: ... the second end is a PR's end: stopped and stranded removed, 'ended (rc 1) with a PR' (sg)" sg_end
t6ok "S19-AC-5: ... the PR's comments were read again at the second end (sg)" [ "$(s19creads sg)" -ge 2 ]
t6ok "S19-AC-5: ... and the Waiting-on-you section has no item saying the PR has no Fresh review or waits for a profile (sg)" sg_noitem

echo "== S19-AC-5, S19-AC-11: a session the loop stopped (hang, start timeout) with a PR and no review: a stranded end, the node restarts on b"
U_HG=$(s19unit "$R_HG" hg N01) U_ST=$(s19unit "$R_ST" st N01) U_HW=$(s19unit "$R_HW" hw N01)
S_HG=$(t6st "$R_HG" hg) S_ST=$(t6st "$R_ST" st) S_HW=$(t6st "$R_HW" hw)
cooling_g() { s19rec "$1" "$2" '"cooldown_until": [0-9]'; }
not_cooling_g() { ! cooling_g "$1" "$2"; }   # not_cooling_g ROOT PROFILE: the record has no cooldown for PROFILE
back_once() { [ "$(t6starts "$1")" -ge 1 ] && [ "$(cat "$2/starts" 2>/dev/null)" = 1 ]; }   # back_once NAME UNIT: restarted, starts is the 1 of the restart (the old start given back)
nofailed_g() { [ ! -e "$1/FAILED" ]; }
t6ok "S19-AC-11: a hang with a PR and no review: the loop's status line says a hang (hg)" dl logs "$S_HG" 'N01.*[Hh]ang'
t6ok "S19-AC-11: ... profile a is in no cooldown in the capacity record: the hang holds no profile (hg)" not_cooling_g "$R_HG" a
t6ok "S19-AC-5: ... the node is started again on a, the first eligible profile (hg)" dl first_is hg N01 a
t6ok "S19-AC-5: ... the old start stays counted: starts is 2 after the restart, not 1 (hg)" test "$(cat "$U_HG/starts" 2>/dev/null)" = 2
t6ok "S19-AC-5: ... no FAILED (hg)" nofailed_g "$U_HG"
t6ok "S19-AC-5: ... and the status log says the node started on profile a (hg)" logs "$S_HG" 'started N01 .*profile a'
t6ok "S19-AC-11: a start timeout with a PR and no review: the loop's status line says so (st)" dl logs "$S_ST" 'N01.*([Ss]tart timeout|no start event|SCHED_START_TIMEOUT)'
t6ok "S19-AC-11: ... profile a is in a cooldown in the capacity record (st)" dl cooling_g "$R_ST" a
t6ok "S19-AC-5: ... the node is started again on b (st)" dl first_is st N01 b
t6ok "S19-AC-5: ... the old start was given back: starts is 1 after the restart, not 2 (st)" back_once st "$U_ST"
t6ok "S19-AC-5: ... no FAILED (st)" nofailed_g "$U_ST"
t6ok "S19-AC-5: ... and the status log says the node started on profile b (st)" logs "$S_ST" 'started N01 .*profile b'
echo "== S19-AC-5, S19-AC-11: the same hang with no eligible profile: one Waiting-on-you item for the PR"
s19tickwait hw 4
hw_items=$(s19waiting "$R_HW" hw)
hw_has() { printf '%s\n' "$hw_items" | grep -qiE -- "$1"; }
hw_count() { [ "$(printf '%s\n' "$hw_items" | grep -c '^- ')" = 1 ]; }
t6ok "S19-AC-11: a hang with a and b held: the loop stopped the session, its start counted (hw)" logs "$S_HW" 'N01.*[Hh]ang.*[Ss]tart (is |stays )?counted'
t6ok "S19-AC-11: ... and the status line says no profile is held (hw)" logs "$S_HW" 'N01.*[Hh]ang.*no profile'
t6ok "S19-AC-5: ... no start, however many ticks pass (hw)" no_start hw
t6ok "S19-AC-5: ... no FAILED (hw)" nofailed_g "$U_HW"
t6ok "S19-AC-5: ... the Waiting-on-you section has exactly one item (hw)" hw_count
t6ok "S19-AC-5: ... it names PR #30 (hw)" hw_has 'PR #30'
t6ok "S19-AC-5: ... and that the PR waits for an inference profile (hw)" hw_has 'inference profile'

echo "== S19-AC-6: every profile of the order auth-held: the report's start clause says the unit waits for an inference profile"
ah_two() { [ "$(t6starts ah)" -ge 2 ] && [ -e "$R_AH/state/auth-hold/a" ] && [ -e "$R_AH/state/auth-hold/b" ]; }
dl ah_two
ah_clause=$(s19clause "$R_AH" ah N01)
ah_has() { printf '%s\n' "$ah_clause" | grep -qiE -- "$1"; }
t6ok "S19-AC-6: premise: an auth error on a and on b left both auth-held, two starts and no more (ah)" ah_two
t6ok "S19-AC-6: the start clause says the unit waits for an inference profile although the capacity record refuses neither (ah)" ah_has 'waits for an inference profile'
t6ok "S19-AC-6: ... and names the reason of the profiles: auth (ah)" ah_has 'auth'
t6done
