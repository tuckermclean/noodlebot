#!/bin/bash
# S17 review-loop (slice 1): S17-AC-1 and S17-AC-8, end to end with the fake forge (testdata/forge), the fake gh, the
# fake claude and the S12 fakes on PATH (fixture: testdata/lib/loop-s17.sh). Three loops run side by side:
#   main  a n00dl3b0t[bot] PR 21 and a dependabot[bot] PR 22 from branches of the repository, both settled and with CI
#         finished, SCHED_RAMP=1 (the start queue), no model policy:
#         - one review session starts in the unit review/21 with S12's session.unit; its draft written by the fake
#           claude through job/draft passes reviewer.py draft, and one review is posted at the head by the reviewer
#           login with the reviewer's token script (the fake printing a marker);
#         - candidates and prepare got --bot-login n00dl3b0t[bot] from ~/.config/noodlebot/login;
#         - its start took a turn from turn.py with kind review in the status-log event;
#         - its recorded env holds neither marker token and no NOODLEBOT_FORGE*, and its argv is the read-only start;
#         - review/21/<sha>/ holds the context, the session log, review.json and record.json;
#         - a later pass at the same head starts and posts nothing; the dependabot PR gets no session and nothing posted;
#         - without a policy file its argv has no --model/--effort and its env no model role.
#   mv    a n00dl3b0t[bot] PR 31 whose head moves to a second commit during the session (S17_MODE=moved): nothing is
#         posted at the old head (record.json: head moved), and the next pass reviews the new head.
#   pol   a n00dl3b0t[bot] PR 41 under ~/.config/noodlebot/models.json = testdata/models/valid-distinct.json whose
#         final_reviewer pair (sonnet, low) differs from every other role's: the session gets that --model and --effort,
#         NOODLEBOT_MODEL_ROLE=final_reviewer and no CLAUDE_CODE_SUBAGENT_MODEL.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
unset TMPDIR USAGE_7D_MARGIN NOODLEBOT_DATA NOODLEBOT_VERSION
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s17.sh"

jobdir() { echo "$(s17state "$1")/review/$2/$3"; }
unit_ok() { # tag pr: S12 session.unit of the review session: "<unit> success <MemoryMax>", unit name holds forge-review-<pr>
	local f u res mm
	f="$(s17state "$1")/review/$2/session.unit"
	[ -f "$f" ] || return 1
	read -r u res mm <"$f" || return 1
	[ -n "$u" ] && [ "$res" = success ] && [ -n "$mm" ] || return 1
	case $u in *"forge-review-$2"*) ;; *) return 1 ;; esac
	grep -qE "systemd-run .*--scope.*--unit .*forge-review-$2" "$S17/$1/s12/sd.log" 2>/dev/null
}
draft_ok() { # tag n job
	local rc
	rc=$(cat "$S17/$1/rec/$2/draft.rc" 2>/dev/null)
	[ "$rc" = 0 ] && cmp -s "$3/review.json" "$3/draft.json"
}
draft_rcs_ok() { # tag n...
	local t=$1
	shift
	for n in "$@"; do [ "$(cat "$S17/$t/rec/$n/draft.rc" 2>/dev/null)" = 0 ] || return 1; done
}
post_token_ok() { # tag: the post used the reviewer profile and the reviewer's token script (printing the marker)
	local script
	script=$(s17rev_env "$1" post NOODLEBOT_FORGE_REVIEWER_TOKEN_SCRIPT)
	[ "$script" = "$S17/$1/home/.config/noodlebot/reviewer-token" ] || return 1
	[ "$(s17rev_env "$1" post NOODLEBOT_FORGE_PROFILE)" = reviewer ] || return 1
	[ "$(sh "$script" 2>/dev/null)" = "$S17_REV_MARK" ]
}
bot_login_ok() { # tag subcmd
	[ "$(s17rev_argv "$1" "$2" --bot-login)" = "$S17_BOT" ]
}
no_tokens() { # tag n: neither marker token is in the recorded environment
	local f
	f="$S17/$1/rec/$2/env"
	[ -f "$f" ] && ! grep -qF "$S17_REV_MARK" "$f" && ! grep -qF "$S17_BOT_MARK" "$f"
}
no_forge_vars() { # tag n
	local f
	f="$S17/$1/rec/$2/env"
	[ -f "$f" ] && ! grep -qE '^NOODLEBOT_FORGE' "$f"
}
no_policy_model_ok() { # tag n: no policy file: no model role, no policy copy, no forced subagent model
	[ -f "$S17/$1/rec/$2/env" ] &&
		[ "$(s17env "$1" "$2" NOODLEBOT_MODEL_ROLE)" = "" ] &&
		[ "$(s17env "$1" "$2" NOODLEBOT_MODELS)" = "" ] &&
		! s17set "$1" "$2" CLAUDE_CODE_SUBAGENT_MODEL
}
evidence_ok() { # tag pr sha: the job folder holds context, the session log, review.json and record.json
	local job
	job=$(jobdir "$1" "$2" "$3")
	[ -d "$job/context" ] && [ -s "$job/context/pr.md" ] && [ -s "$job/context/diff.patch" ] &&
		[ -f "$job/review.json" ] && [ -f "$job/record.json" ] &&
		[ "$(s17record_outcome "$job")" = posted ] &&
		grep -rqF 'S17-REVIEW-LOG-MARKER' "$job" 2>/dev/null
}
turn_review_ok() { grep -qE 'started.*turn: review' "$(s17log "$1")" 2>/dev/null; }
dependabot_ok() { # tag: PR 22 got no review session, no prepare and nothing posted
	local sd
	sd=$(s17state "$1")
	[ ! -e "$sd/review/22/session.pid" ] && [ ! -d "$sd/review/22" ] &&
		[ "$(s17review_n "$1" 22)" = 0 ] && [ "$(s17rev_n "$1" prepare)" = 1 ] && [ "$(s17calls "$1")" = 1 ]
}
moved_old_ok() { # tag pr oldsha: head moved: record says head moved, nothing posted at the old sha, only the new head has one review
	local job
	job=$(jobdir "$1" "$2" "$3")
	[ -f "$job/record.json" ] && [ "$(s17record_outcome "$job")" = 'head moved' ] &&
		[ "$(s17review_n "$1" "$2" "$3")" = 0 ] && [ "$(s17review_n "$1" "$2")" = 1 ] && [ "$(s17calls "$1")" = 2 ]
}

s17new main || { echo "FAIL: setup: main run"; exit 1; }
s17new mv || { echo "FAIL: setup: mv run"; exit 1; }
s17new pol || { echo "FAIL: setup: pol run"; exit 1; }
C21=$(s17branch main feat/p21 feature.txt 'change for 21' 'add p21')
C22=$(s17branch main feat/p22 deps.txt 'bump dep' 'bump dep')
C31=$(s17branch mv feat/p31 feature.txt 'change for 31' 'add p31')
C32=$(s17commit mv feat/p31 second.txt 'second for 31' 'add second')
# the mv world's PR starts at C31: s17commit pushed C32, so put the branch ref back (the fake claude moves it to C32 during the session)
git -C "$S17/mv/forge/repo.git" update-ref refs/heads/feat/p31 "$C31"
C41=$(s17branch pol feat/p41 feature.txt 'change for 41' 'add p41')
[ -n "$C21" ] && [ -n "$C22" ] && [ -n "$C31" ] && [ -n "$C32" ] && [ -n "$C41" ] || { echo "FAIL: setup: branch commits"; exit 1; }

s17pr main 21 feat/p21 "$C21" "$S17_BOT" 1
s17pr main 22 feat/p22 "$C22" 'dependabot[bot]' 1
s17ci main 8001 feat/p21 "$C21"
s17ci main 8002 feat/p22 "$C22"
s17pr mv 31 feat/p31 "$C31" "$S17_BOT" 1
s17ci mv 8101 feat/p31 "$C31"
s17ci mv 8102 feat/p31 "$C32"
s17pr pol 41 feat/p41 "$C41" "$S17_BOT" 1
s17ci pol 8201 feat/p41 "$C41"
s17policy pol "$src/testdata/models/valid-distinct.json"

s17loop main SCHED_RAMP=1 SCHED_REVIEW_SETTLE=1
s17loop mv SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1 S17_MODE=moved S17_PR=31 S17_HEAD_BRANCH=feat/p31 S17_NEWSHA="$C32"
s17loop pol SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1
# --- Slice 2: S17-AC-7 work scope (added lines): sc1 with SCHED_SCOPE_ISSUES=5 (spec/triage-5-x home 5, spec/triage-7-x
# home 7, plus issue #5); sc0 with the setting absent (both home issues 5 and 7)
s17new sc1 || { echo "FAIL: setup: sc1 run"; exit 1; }
s17new sc0 || { echo "FAIL: setup: sc0 run"; exit 1; }
# no S12 units in sc1/sc0: they review PRs 5/7 concurrently and with loop-s17-wait.test.sh; the S12 scope is asserted in main
rm -f "$S17/sc1/home/.config/noodlebot/units" "$S17/sc0/home/.config/noodlebot/units"
C5=$(s17branch sc1 spec/triage-5-x spec5.txt 'spec 5' 'spec 5')
C7=$(s17branch sc1 spec/triage-7-x spec7.txt 'spec 7' 'spec 7')
C05=$(s17branch sc0 spec/triage-5-x spec5.txt 'spec 5' 'spec 5')
C07=$(s17branch sc0 spec/triage-7-x spec7.txt 'spec 7' 'spec 7')
[ -n "$C5" ] && [ -n "$C7" ] && [ -n "$C05" ] && [ -n "$C07" ] || { echo "FAIL: setup: scope branch commits"; exit 1; }
s17pr sc1 5 spec/triage-5-x "$C5" "$S17_BOT" 1
s17pr sc1 7 spec/triage-7-x "$C7" "$S17_BOT" 1
s17ci sc1 8501 spec/triage-5-x "$C5"
s17ci sc1 8502 spec/triage-7-x "$C7"
s17issue sc1 5 || { echo "FAIL: setup: sc1 issue"; exit 1; }
s17pr sc0 5 spec/triage-5-x "$C05" "$S17_BOT" 1
s17pr sc0 7 spec/triage-7-x "$C07" "$S17_BOT" 1
s17ci sc0 8503 spec/triage-5-x "$C05"
s17ci sc0 8504 spec/triage-7-x "$C07"
s17loop sc1 SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1 SCHED_SCOPE_ISSUES=5
s17loop sc0 SCHED_RAMP=0 SCHED_REVIEW_SETTLE=1

echo "== S17-AC-1: the review step, session, post and evidence (main)"
s17okw main "S17-AC-1: a bot PR at a settled CI-finished head starts one review session (the fake claude is called)" 12 s17called main 1
s17okw main "S17-AC-1: one review is posted at that head by the reviewer login (APPROVED)" 8 s17review_one main 21 "$C21" "$S17_REV" APPROVED
s17ok main "S17-AC-1: the review session ran in the unit review/21 in its S12 session scope (session.unit '<unit> success <MemoryMax>', unit name holds review-21)" unit_ok main 21
s17ok main "S17-AC-1: its draft, written through job/draft, passed reviewer.py draft (review.json is draft.json's copy)" draft_ok main 1 "$(jobdir main 21 "$C21")"
s17ok main "S17-AC-1: the review is posted with the reviewer's token (the post used the reviewer profile and the token script printing the marker)" post_token_ok main
s17ok main "S17-AC-1: review/21/<sha>/ holds the context, the session log, review.json and record.json" evidence_ok main 21 "$C21"
s17ok main "S17-AC-1: candidates was called with --bot-login n00dl3b0t[bot] from ~/.config/noodlebot/login" bot_login_ok main candidates
s17ok main "S17-AC-1: prepare was called with --bot-login n00dl3b0t[bot]" bot_login_ok main prepare
s17ok main "S17-AC-1: the review session's recorded environment holds neither the reviewer's marker token nor n00dl3b0t's" no_tokens main 1
s17ok main "S17-AC-1: the review session's recorded environment holds no NOODLEBOT_FORGE* variable" no_forge_vars main 1
s17ok main "S17-AC-1: the review session started read-only (its argv has --disallowedTools)" s17hasarg main 1 --disallowedTools
s17ok main "S17-AC-1: the session start took a turn from turn.py, kind review, in its status-log event" turn_review_ok main
s17ok main "S17-AC-8: without the policy file the review session's argv has no --model and no --effort" s17nomodelflags main 1
s17ok main "S17-AC-8: without the policy file its environment has no NOODLEBOT_MODEL_ROLE, no NOODLEBOT_MODELS and no CLAUDE_CODE_SUBAGENT_MODEL" no_policy_model_ok main 1
if [ "$(s17calls main)" = 1 ]; then s17ticks 2 main || true; fi
s17ok main "S17-AC-1: a later pass at the same head starts nothing (still one review session and one prepare)" test "$(s17calls main)" = 1 -a "$(s17rev_n main prepare)" = 1
s17ok main "S17-AC-1: a later pass at the same head posts nothing (still one review)" test "$(s17review_n main 21)" = 1
s17ok main "S17-AC-1: a dependabot[bot] PR from a branch of the repository gets no review session and nothing posted" dependabot_ok main

echo "== S17-AC-1: a head moved during the session"
s17okw mv "S17-AC-1: a head that moves during the review session posts nothing at the old head and the next pass starts a second session at the new head" 10 s17called mv 2
s17okw mv "S17-AC-1: the next pass posts one review at the new head (APPROVED)" 8 s17review_one mv 31 "$C32" "$S17_REV" APPROVED
s17ok mv "S17-AC-1: nothing is posted at the old head (record.json says head moved, no review at the old sha, one review at the new head)" moved_old_ok mv 31 "$C31"
s17ok mv "S17-AC-1: both review sessions' drafts passed reviewer.py draft" draft_rcs_ok mv 1 2

echo "== S17-AC-8: the model policy's final_reviewer role"
s17okw pol "S17-AC-8: the review session under the valid policy starts" 10 s17called pol 1
s17ok pol "S17-AC-8: its argv has --model sonnet, the final_reviewer tier, exactly once" s17flag_is pol 1 --model sonnet
s17ok pol "S17-AC-8: its argv has --effort low, the final_reviewer effort, exactly once" s17flag_is pol 1 --effort low
s17ok pol "S17-AC-8: its environment has NOODLEBOT_MODEL_ROLE=final_reviewer" test "$(s17env pol 1 NOODLEBOT_MODEL_ROLE)" = final_reviewer
s17ok pol "S17-AC-8: its environment has no CLAUDE_CODE_SUBAGENT_MODEL" s17unset pol 1 CLAUDE_CODE_SUBAGENT_MODEL

s17stop main
s17stop mv
s17stop pol

# --- Slice 2: S17-AC-7 work scope checks (added lines)
scope_line_n() { local n; n=$(grep -cE -- 'review/7.*scope holds' "$(s17log "$1")" 2>/dev/null || true); echo "${n:-0}"; }
sc1_held_ok() {
	[ ! -e "$(s17state sc1)/review/7" ] && [ "$(s17review_n sc1 7)" = 0 ] &&
		[ "$(s17rev_n sc1 prepare)" = 1 ] && [ "$(s17rev_n sc1 candidates)" -ge 1 ] &&
		[ "$(scope_line_n sc1)" = 1 ]
}
both_sc0() { s17review_one sc0 5 "$C05" "$S17_REV" APPROVED && s17review_one sc0 7 "$C07" "$S17_REV" APPROVED; }
echo "== S17-AC-7: the work scope (SCHED_SCOPE_ISSUES)"
s17okw sc1 "S17-AC-7 setup: the PR whose home issue 5 is in SCHED_SCOPE_ISSUES=5 is reviewed" 15 s17review_one sc1 5 "$C5" "$S17_REV" APPROVED
s17okw sc1 "S17-AC-7 setup: the triage of issue 5 (in scope) still starts (the scope does not stop other in-scope units)" 10 grep -qE 'started triage of #5' "$(s17log sc1)"
s17ticks 2 sc1 || fail "S17-AC-7 setup: sc1 loop ran 2 more ticks"
s17ok sc1 "S17-AC-7: a PR whose home issue (spec/triage-7-x -> 7) is not in SCHED_SCOPE_ISSUES=5 gets no review session and nothing posted" sc1_held_ok
s17ok sc1 "S17-AC-7: one status-log line says the scope holds its review unit (review/7)" test "$(scope_line_n sc1)" = 1
s17okw sc0 "S17-AC-7: with SCHED_SCOPE_ISSUES absent both PRs (home issues 5 and 7) are reviewed" 15 both_sc0
# s17called TAG: the pre-existing s17called needs its count; a one-argument call prints the count so the exact-count check below works
s17called() { if [ $# -lt 2 ]; then s17calls "$1"; else [ "$(s17calls "$1")" -ge "$2" ]; fi; }
s17ok sc0 "S17-AC-7: with SCHED_SCOPE_ISSUES absent both PRs are reviewed once each (two prepare calls, two sessions)" test "$(s17rev_n sc0 prepare)" = 2 -a "$(s17called sc0)" = 2
s17ok sc0 "S17-AC-7: with SCHED_SCOPE_ISSUES absent no status-log line says the scope holds a review" test -z "$(grep -E 'scope holds' "$(s17log sc0)" 2>/dev/null)"
s17stop sc1
s17stop sc0
loop_end
