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
#   The comment reads (`issue_comments` calls in the fake forge's call log, the report step being off; the feedback step reads pr_comments) are the stranded
#   check's: none for nm and qs, a few (not one a tick) for fr.
#   sh scheduler/loop-s19-stranded.test.sh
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
t6done
