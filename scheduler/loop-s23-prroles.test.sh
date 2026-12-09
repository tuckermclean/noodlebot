#!/bin/bash
# S23 model policy (slice 3b): the role of the sessions of pull requests (S23-AC-5, S23-AC-6), seen through the real claude_code
# backend and the fake claude of testdata/lib/loop-s23.sh, in the S20 worlds (testdata/lib/loop-s20.sh, the helpers and checks of
# testdata/lib/loop-s23-roles.sh). With the valid policy file valid-roles.json (orchestrator sonnet/xhigh, triage opus/low) and a
# deepseek-like profile (MODEL_SUBAGENT set), four loops run side by side, each with one unit; the first call of the unit's fake claude has
# exactly one --model and one --effort of the orchestrator's pair (an update, a feedback session, and a resume of one all have the
# orchestrator role, not the triage role of an issue), NOODLEBOT_MODEL_ROLE=orchestrator, NOODLEBOT_MODELS the unit's fresh copy of
# the file, and no CLAUDE_CODE_SUBAGENT_MODEL:
#   ks  a conflicting bot spec PR (#21): its update (triage --update)     kf  node I01's pending feedback (PR #11)
#   kp  a conflicting bot node PR (#11): its update (node --update)       kg  a spec PR's pending feedback (PR #21)
#   kq  the resume of the update session of spec PR #21, idle by the usage limit
# A stale models.json (other bytes) lies in the folder of each unit before its start or resume. The units of the loop's own are in
# loop-s23-roles.test.sh.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
. "$src/testdata/lib/loop-s23-roles.sh"

tags=(ks kp kf kg kq)
for t in "${tags[@]}"; do rl_new "$t"; done
s20repo ks "" "spec/triage-5-upd"
s20pr ks 21 spec/triage-5-upd CONFLICTING
s20repo kp "I01:0" "node/I01-first"
s20pr kp 11 node/I01-first CONFLICTING
s20repo kf "I01:0" "node/I01-first"
s20pr kf 11 node/I01-first MERGEABLE
s20feedback kf I01 11 node/I01-first
s20repo kg "" "spec/triage-5-fb"
s20pr kg 21 spec/triage-5-fb MERGEABLE
s20prfeedback kg 21 spec/triage-5-fb
s20repo kq "" "spec/triage-5-upd"
s20pr kq 21 spec/triage-5-upd MERGEABLE
rl_pol
rl_idle kq pr 21
ck "S23-AC-5: setup: the update session of spec PR #21 of the resume run is idle by the usage limit" test -s "$(s20state kq)/pr/21/session.pid"
ss=$(s20state ks); sp=$(s20state kp); sf=$(s20state kf); sg=$(s20state kg); sq=$(s20state kq)
for d in "$ss/pr/21" "$sp/pr/11" "$sf/node/I01" "$sg/pr/21" "$sq/pr/21"; do rl_stale "$d"; done
ck "S23-AC-5: setup: the policy file is valid under the profile" env HOME="$HOME" python3 -I "$src/models.py" check "$rl_good" --profile deepseek

echo "== S23-AC-5, S23-AC-6: the updates of a spec PR and a node PR, the feedback of a node PR and a spec PR, the resume of an update"
for t in "${tags[@]}"; do rl_loop "$t"; done
DL=$(($(date +%s) + 60))
rl_unit ks orchestrator "$ss/pr/21" "the update of a conflicting spec PR (triage --update)"
rl_unit kp orchestrator "$sp/pr/11" "the update of a conflicting node PR (node --update)"
rl_unit kf orchestrator "$sf/node/I01" "the feedback session of a node PR"
rl_unit kg orchestrator "$sg/pr/21" "the feedback session of a spec PR"
rl_unit kq orchestrator "$sq/pr/21" "the resume of a spec PR's update session after the usage limit" resume
rl_release "${tags[@]}"
loop_end
