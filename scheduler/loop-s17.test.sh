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

# --- Slice 4: review profile selection (added lines) ---
# A fake codex on PATH: `login status` reports a ChatGPT login and `features list` reports the hooks feature enabled, so a
# Codex profile is available and a node-kind (role-dispatching) selection can choose it; a review selection must not.
s17fake_codex() {
	ln -s "$src/testdata/S45" "$S17/bin/s45-quota" || return 1
	cat >"$S17/bin/codex" <<'EOT'
#!/bin/sh
case "$*" in
"login status") echo "Logged in using ChatGPT" ;;
"features list") echo "hooks stable true" ;;
"app-server --listen stdio://") exec python3 -I -B "$(dirname "$(readlink -f "$0")")/s45-quota/app-server.py" ;;
esac
exit 0
EOT
	chmod +x "$S17/bin/codex"
	# The direct selectors need the app-server fake on PATH outside s17loop.
	mkdir -p "$S17/codex-bin" && ln -s ../bin/codex "$S17/codex-bin/codex" || return 1
	export PATH="$S17/codex-bin:$PATH"
}
hold_n() { local n; n=$(grep -cF -- "$2" "$(s17log "$1")" 2>/dev/null || true); printf '%s' "${n:-0}"; }
held_ok() { # tag n sha: no fake claude call, no session, no attempt, no post, no FAILED
	local sd job
	sd=$(s17state "$1"); job="$sd/review/$2/$3"
	[ "$(s17calls "$1")" = 0 ] && [ ! -e "$sd/review/$2/session.pid" ] &&
		[ ! -e "$sd/review/$2/FAILED" ] && [ ! -e "$job/FAILED" ] &&
		{ [ ! -e "$job/attempts" ] || [ "$(cat "$job/attempts" 2>/dev/null)" = 0 ]; } &&
		[ "$(s17review_n "$1" "$2")" = 0 ] && [ "$(s17rev_n "$1" post)" = 0 ] &&
		[ "$(cat "$sd/review/$2/starts" 2>/dev/null || echo 0)" = 0 ]
}
review_prepared_ok() { [ "$(s17rev_n "$1" candidates)" -ge 1 ] && [ "$(s17rev_n "$1" prepare)" = 1 ]; }
review_env_ok() { no_tokens "$1" "$2" && no_forge_vars "$1" "$2" && s17unset "$1" "$2" SCHED_READ_ONLY; }
ord_hold_line_ok() {
	local l
	l=$(grep -F 'no profile can take it' "$(s17log "$1")" 2>/dev/null | sed -n 1p)
	[ -n "$l" ] && printf '%s\n' "$l" | grep -qF 'poolcodex: harness codex has no read-only start' &&
		printf '%s\n' "$l" | grep -qF 'apikey: read-only start needs the oauth credential (AUTH=oauth)'
}
route_hold_line_ok() {
	local l
	l=$(grep -F 'no model can take it' "$(s17log "$1")" 2>/dev/null | sed -n 1p)
	[ -n "$l" ] && printf '%s\n' "$l" | grep -qF 'role final_reviewer' &&
		printf '%s\n' "$l" | grep -qF 'rung 1' && printf '%s\n' "$l" | grep -qF 'cat-codex' &&
		printf '%s\n' "$l" | grep -qF 'harness codex has no read-only start'
}
route_ok() { # tag n name pool model effort
	[ "$(s17route_field "$1" "$2" name)" = "$3" ] && [ "$(s17route_field "$1" "$2" pool)" = "$4" ] &&
		[ "$(s17route_field "$1" "$2" model)" = "$5" ] && [ "$(s17route_field "$1" "$2" effort)" = "$6" ]
}
s17json_field() { python3 -I -c 'import json, sys
try:
    v = json.loads(sys.argv[1]).get(sys.argv[2], "")
except Exception:
    v = ""
sys.stdout.write(str(v))' "$1" "$2"; }
route_is() { [ "$(s17json_field "$1" name)" = "$2" ] && [ "$(s17json_field "$1" pool)" = "$3" ]; }
claim_profs() { # capacities file claim key: the profiles whose ledger holds a claim under that key
	python3 -I - "$1" "$2" <<'PY'
import json, sys
try:
    led = json.load(open(sys.argv[1], encoding="utf-8"))
except Exception:
    print("unreadable")
    sys.exit(0)
out = [p for p, en in led.get("profiles", {}).items() if sys.argv[2] in (en.get("claims") or {})]
print(" ".join(sorted(out)))
PY
}
cap_select_ord() { # data root profiles kind claim
	env -u SCHED_PROFILES -u SCHED_PROFILE -u SCHED_HARNESS HOME="$S17/ord/home" NOODLEBOT_DATA="$1" \
		python3 -I "$src/capacity.py" select --profiles "$2" --claim "$4" --kind "$3" 2>/dev/null
}
router_start_triage() { # tag label role kind profiles
	local t=$1 label=$2 role=$3 kind=$4 profiles=$5 d=$S17/$1/tri-$2
	mkdir -p "$d" "$S17/$1/tridata-$2" || return 1
	env -u SCHED_PROFILE -u SCHED_HARNESS HOME="$S17/$1/home" NOODLEBOT_DATA="$S17/$1/tridata-$2" SCHED_PROFILES="$profiles" \
		python3 -I "$src/router.py" start --state "$d" --role "$role" --kind "$kind" --unit triage/91 \
		--policy "$S17/$1/home/.config/noodlebot/models.json" --catalog "$S17/$1/home/.config/noodlebot/catalog.json" 2>/dev/null
}

s17fake_codex
for t in ord ordhold v2 v2hold; do
	s17new "$t" || { echo "FAIL: setup: $t run"; exit 1; }
	rm -f "$S17/$t/home/.config/noodlebot/units"
done
s17profile ord poolcodex HARNESS=codex
printf 'S17-apikey-token-99d\n' >"$S17/ord/home/.config/noodlebot/apikey-token"
s17profile ord apikey AUTH=api-key BASE_URL=http://apikey.invalid "TOKEN_FILE=$S17/ord/home/.config/noodlebot/apikey-token"
s17profile ord work AUTH=oauth
s17profile ordhold poolcodex HARNESS=codex
printf 'S17-apikey-token-99d\n' >"$S17/ordhold/home/.config/noodlebot/apikey-token"
s17profile ordhold apikey AUTH=api-key BASE_URL=http://apikey.invalid "TOKEN_FILE=$S17/ordhold/home/.config/noodlebot/apikey-token"
s17profile v2 poolcodex HARNESS=codex
s17profile v2 poolalpha AUTH=oauth
s17v2policy v2
s17catalog v2
s17profile v2hold poolcodex HARNESS=codex
s17v2policy v2hold
s17catalog v2hold only-codex
C81=$(s17branch ord feat/p81 feature.txt 'change for 81' 'add p81')
C82=$(s17branch ordhold feat/p82 feature.txt 'change for 82' 'add p82')
C83=$(s17branch v2 feat/p83 feature.txt 'change for 83' 'add p83')
C84=$(s17branch v2hold feat/p84 feature.txt 'change for 84' 'add p84')
[ -n "$C81" ] && [ -n "$C82" ] && [ -n "$C83" ] && [ -n "$C84" ] || { echo "FAIL: setup: slice 4 branch commits"; exit 1; }
s17pr ord 81 feat/p81 "$C81" "$S17_BOT" 1
s17ci ord 8301 feat/p81 "$C81"
s17pr ordhold 82 feat/p82 "$C82" "$S17_BOT" 1
s17ci ordhold 8302 feat/p82 "$C82"
s17pr v2 83 feat/p83 "$C83" "$S17_BOT" 1
s17ci v2 8303 feat/p83 "$C83"
s17pr v2hold 84 feat/p84 "$C84" "$S17_BOT" 1
s17ci v2hold 8304 feat/p84 "$C84"
s17loop ord SCHED_PROFILES=poolcodex,apikey,work SCHED_REVIEW_SETTLE=1
s17loop ordhold SCHED_PROFILES=poolcodex,apikey SCHED_REVIEW_SETTLE=1
s17loop v2 SCHED_PROFILES=poolcodex,poolalpha SCHED_REVIEW_SETTLE=1
s17loop v2hold SCHED_PROFILES=poolcodex SCHED_REVIEW_SETTLE=1

echo "== Slice 4: ordered profiles, Codex first, compatible profile later (ord)"
s17okw ord "S17-s4-3: ordered profiles with Codex first: the review session starts on the first compatible profile (work), not poolcodex or apikey" 20 s17called ord 1
s17ok ord "S17-s4-3: the review session's profile is work, the OAuth claude-code profile" test "$(cat "$(s17state ord)/review/81/profile" 2>/dev/null)" = work
s17ok ord "S17-s4-3: the started status line names profile work" grep -qE 'started review/81 .*profile work' "$(s17log ord)"
s17ok ord "S17-s4-5: the review session started read-only (its argv has --disallowedTools)" s17hasarg ord 1 --disallowedTools
s17ok ord "S17-s4-5: its recorded env holds neither marker token and no NOODLEBOT_FORGE* variable, and SCHED_READ_ONLY did not reach the harness" review_env_ok ord 1
s17okw ord "S17-s4-3: the review is posted once at that head by the reviewer login (APPROVED)" 20 s17review_one ord 81 "$C81" "$S17_REV" APPROVED
s17ok ord "S17-s4-3: exactly one review session and one prepare ran" test "$(s17calls ord)" = 1 -a "$(s17rev_n ord prepare)" = 1
mkdir -p "$S17/capord/state/forge/review/81" "$S17/capord/state/forge/triage-91"
s17ok ord "S17-s4-3: capacity.py select --kind review on poolcodex,apikey,work picks work" test "$(cap_select_ord "$S17/capord" poolcodex,apikey,work review "$S17/capord/state/forge/review/81")" = work
s17ok ord "S17-s4-3: the review selection wrote no claim for the passed-over profiles (only work is claimed)" test "$(claim_profs "$S17/capord/state/capacities.json" "$S17/capord/state/forge/review/81")" = work
s17ok ord "S17-s4-3: capacity.py select --kind triage on the same order still picks poolcodex (order preserved for other kinds)" test "$(cap_select_ord "$S17/capord" poolcodex,apikey,work triage "$S17/capord/state/forge/triage-91")" = poolcodex

echo "== Slice 4: ordered profiles, Codex first, no compatible profile (ordhold)"
s17okw ordhold "S17-s4-3: no compatible profile: the status log gets a clear hold line (no profile can take it)" 20 grep -qF 'no profile can take it' "$(s17log ordhold)"
s17ok ordhold "S17-s4-3: the hold line names each profile and why (poolcodex: harness codex has no read-only start; apikey: the OAuth reason)" ord_hold_line_ok ordhold
s17ok ordhold "S17-s4-3: candidates and prepare ran before the hold" review_prepared_ok ordhold

echo "== Slice 4: v2 routed selection, Codex model first, compatible model later (v2)"
s17okw v2 "S17-s4-4: v2 routed selection with cat-codex first: the review session starts on cat-pro's pool" 20 s17called v2 1
s17ok v2 "S17-s4-4: review/83/route.json names cat-pro on poolalpha with model fake-id-pro and effort high" route_ok v2 83 cat-pro poolalpha fake-id-pro high
s17ok v2 "S17-s4-4: review/83/profile is poolalpha" test "$(cat "$(s17state v2)/review/83/profile" 2>/dev/null)" = poolalpha
s17ok v2 "S17-s4-4: the review session's argv has the routed --model fake-id-pro exactly once" s17flag_is v2 1 --model fake-id-pro
s17ok v2 "S17-s4-4: the review session's argv has the routed --effort high exactly once" s17flag_is v2 1 --effort high
s17ok v2 "S17-s4-4: the started status line names cat-pro and poolalpha" grep -qE 'started review/83 .*model cat-pro \(fake-id-pro\) on pool poolalpha' "$(s17log v2)"
s17ok v2 "S17-s4-5: the review session started read-only (its argv has --disallowedTools)" s17hasarg v2 1 --disallowedTools
s17ok v2 "S17-s4-5: its recorded env holds neither marker token and no NOODLEBOT_FORGE* variable, and SCHED_READ_ONLY did not reach the harness" review_env_ok v2 1
s17okw v2 "S17-s4-4: one review is posted at that head by the reviewer login (APPROVED)" 20 s17review_one v2 83 "$C83" "$S17_REV" APPROVED
s17ok v2 "S17-s4-4: exactly one review session and one prepare ran" test "$(s17calls v2)" = 1 -a "$(s17rev_n v2 prepare)" = 1
rtri=$(router_start_triage v2 triage triage triage poolcodex,poolalpha)
s17ok v2 "S17-s4-4: router.py start --kind triage on the same policy, catalog and profile order still picks cat-codex on poolcodex" route_is "$rtri" cat-codex poolcodex

echo "== Slice 4: v2 routed selection, only a Codex model (v2hold)"
s17okw v2hold "S17-s4-4: with only a Codex model the status log gets a clear wait line (no model can take it)" 20 grep -qF 'no model can take it' "$(s17log v2hold)"
s17ok v2hold "S17-s4-4: the wait line names role final_reviewer, rung 1, cat-codex and harness codex has no read-only start" route_hold_line_ok v2hold
s17ok v2hold "S17-s4-4: candidates and prepare ran before the hold" review_prepared_ok v2hold

s17ticks 3 ordhold v2hold || true
s17ok ordhold "S17-s4-3: the hold line is said once after three more ticks" test "$(hold_n ordhold 'no profile can take it')" = 1
s17ok ordhold "S17-s4-5: after three more ticks no review session started, no attempt was consumed, nothing was posted and no FAILED was written" held_ok ordhold 82 "$C82"
s17ok v2hold "S17-s4-4: the wait line is said once after three more ticks" test "$(hold_n v2hold 'no model can take it')" = 1
s17ok v2hold "S17-s4-4: nothing is claimed for review/84 in capacities.json" test -z "$(claim_profs "$(dirname "$(s17state v2hold)")/capacities.json" "$(s17state v2hold)/review/84")"
s17ok v2hold "S17-s4-5: after three more ticks no review session started, no attempt was consumed, nothing was posted and no FAILED was written" held_ok v2hold 84 "$C84"
# --- Slice 4 round 2: the pending review unit remains while a hold lasts (added lines)
pending_ok() { # tag pr sha: state/review/pending holds the PR number and head sha as its first two tab-separated fields
	local f p s rest
	f="$(s17state "$1")/review/pending"
	[ -f "$f" ] || return 1
	IFS="$(printf '\t')" read -r p s rest <"$f" || return 1
	[ "$p" = "$2" ] && [ "$s" = "$3" ]
}
s17ok ordhold "S17-s4-5: in the ordered hold world state/review/pending remains and names PR 82 at its head while the hold lasts" pending_ok ordhold 82 "$C82"
s17ok v2hold "S17-s4-5: in the v2 routed hold world state/review/pending remains and names PR 84 at its head while the hold lasts" pending_ok v2hold 84 "$C84"
s17stop ord
s17stop ordhold
s17stop v2
s17stop v2hold
# --- Slice 4 round 2: profile compatibility for capacity.py select --kind review (added lines) ---
s17profile unitp4 poolcodex HARNESS=codex
s17profile unitp4 fake HARNESS=fake AUTH=oauth
printf 'S17-apikey-token-99d\n' >"$S17/unitp4/home/.config/noodlebot/apikey-token"
s17profile unitp4 apikey AUTH=api-key BASE_URL=http://apikey.invalid "TOKEN_FILE=$S17/unitp4/home/.config/noodlebot/apikey-token"
s17profile unitp4 noneauth AUTH=none BASE_URL=http://none.invalid
s17profile unitp4 work AUTH=oauth
s17profile unitp4 badprof HARNESS=bogus AUTH=oauth
printf '%s\n' "$S17_OAUTH" >"$S17/unitp4/home/.config/noodlebot/oauth-token"
mkdir -p "$S17/unitp4/home/.config/noodlebot/profiles/dirp"
cap4() { # out err home data profiles kind claim [ENV=VAL...]: capacity.py select --kind KIND, stdout in OUT, stderr in ERR, rc in OUT.rc
	local out=$1 err=$2 home=$3 data=$4 profiles=$5 kind=$6 claim=$7 rc
	shift 7
	mkdir -p "$(dirname "$claim")"
	env -u SCHED_PROFILES -u SCHED_PROFILE -u SCHED_HARNESS HOME="$home" NOODLEBOT_DATA="$data" "$@" \
		timeout 10 python3 -I "$src/capacity.py" select --profiles "$profiles" --claim "$claim" --kind "$kind" >"$out" 2>"$err"
	rc=$?
	printf '%s\n' "$rc" >"$out.rc"
}
cap4_out() { [ "$(cat "$1" 2>/dev/null)" = "$2" ]; }
cap4_rc0() { [ "$(cat "$1.rc" 2>/dev/null)" = 0 ]; }
cap4_claim() { [ "$(claim_profs "$2/state/capacities.json" "$3")" = "$1" ]; }
cap4_pick_claim() { cap4_out "$1" "$2" && cap4_claim "$2" "$3" "$4"; }
U=$S17/unitp4/home
cap4 "$S17/cap4a.out" "$S17/cap4a.err" "$U" "$S17/cap4a" poolcodex,fake,apikey,noneauth,work review "$S17/cap4a/state/forge/review/91"
echo "== Slice 4 round 2: capacity.py select --kind review profile compatibility"
s17ok unitp4 "S17-s4-2: select --kind review over codex, fake, api-key, AUTH=none and OAuth profiles picks the OAuth profile (work)" cap4_out "$S17/cap4a.out" work
s17ok unitp4 "S17-s4-2: stderr gives the codex profile's reason (harness codex has no read-only start)" grep -qF 'poolcodex: harness codex has no read-only start' "$S17/cap4a.err"
s17ok unitp4 "S17-s4-2: stderr gives the fake profile's reason (harness fake has no read-only start)" grep -qF 'fake: harness fake has no read-only start' "$S17/cap4a.err"
s17ok unitp4 "S17-s4-2: stderr gives the api-key profile's reason (read-only start needs the oauth credential (AUTH=oauth))" grep -qF 'apikey: read-only start needs the oauth credential (AUTH=oauth)' "$S17/cap4a.err"
s17ok unitp4 "S17-s4-2: stderr gives the AUTH=none profile's reason (read-only start needs the oauth credential (AUTH=oauth))" grep -qF 'noneauth: read-only start needs the oauth credential (AUTH=oauth)' "$S17/cap4a.err"
s17ok unitp4 "S17-s4-3: the review selection claims only the picked OAuth profile (work), nothing for the passed-over profiles" cap4_claim work "$S17/cap4a" "$S17/cap4a/state/forge/review/91"
cap4 "$S17/cap4b1.out" "$S17/cap4b1.err" "$U" "$S17/cap4b1" anthropic review "$S17/cap4b1/state/forge/review/92"
s17ok unitp4 "S17-s4-2: built-in anthropic is accepted for a review under the default harness" cap4_out "$S17/cap4b1.out" anthropic
s17ok unitp4 "S17-s4-3: the default-harness anthropic review selection claims anthropic" cap4_claim anthropic "$S17/cap4b1" "$S17/cap4b1/state/forge/review/92"
cap4 "$S17/cap4b2.out" "$S17/cap4b2.err" "$U" "$S17/cap4b2" anthropic review "$S17/cap4b2/state/forge/review/93" SCHED_HARNESS=codex
anthropic_codex_refused() {
	! cap4_out "$S17/cap4b2.out" anthropic && grep -qF 'harness codex has no read-only start' "$S17/cap4b2.err"
}
s17ok unitp4 "S17-s4-2: under SCHED_HARNESS=codex built-in anthropic is refused with harness codex has no read-only start" anthropic_codex_refused
s17ok unitp4 "S17-s4-3: under SCHED_HARNESS=codex the refused anthropic review selection claims nothing" cap4_claim "" "$S17/cap4b2" "$S17/cap4b2/state/forge/review/93"
cap4 "$S17/cap4c.out" "$S17/cap4c.err" "$U" "$S17/cap4c" badprof,work review "$S17/cap4c/state/forge/review/94"
s17ok unitp4 "S17-s4-2: an invalid profile (HARNESS=bogus, AUTH=oauth) before an OAuth profile is passed over with HARNESS names no harness" grep -qF 'HARNESS names no harness' "$S17/cap4c.err"
s17ok unitp4 "S17-s4-3: the invalid profile is not claimed and the OAuth profile (work) is picked" cap4_pick_claim "$S17/cap4c.out" work "$S17/cap4c" "$S17/cap4c/state/forge/review/94"
cap4 "$S17/cap4d.out" "$S17/cap4d.err" "$U" "$S17/cap4d" dirp,work review "$S17/cap4d/state/forge/review/95"
s17ok unitp4 "S17-s4-2: a directory named as a profile before an OAuth profile is passed over without hanging (timeout 10)" cap4_rc0 "$S17/cap4d.out"
s17ok unitp4 "S17-s4-2: the non-regular profile's reason is profile file cannot be used" grep -qF 'profile file cannot be used' "$S17/cap4d.err"
s17ok unitp4 "S17-s4-3: the non-regular profile is not claimed and the OAuth profile (work) is picked" cap4_pick_claim "$S17/cap4d.out" work "$S17/cap4d" "$S17/cap4d/state/forge/review/95"
loop_end
