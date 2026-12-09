#!/bin/bash
# S23 model policy (slice 3b): the role of the sessions the loop starts for its own units, and of the resume of such a session
# (S23-AC-5, S23-AC-6), seen through the real claude_code backend and the fake claude of testdata/lib/loop-s23.sh, in the S20 worlds
# (testdata/lib/loop-s20.sh, the helpers and checks of testdata/lib/loop-s23-roles.sh). With the valid policy file valid-roles.json
# (orchestrator sonnet/xhigh, triage opus/low, pickup sonnet/high) and a deepseek-like profile (MODEL_SUBAGENT set), six loops run side
# by side, each with one unit; the first call of the unit's fake claude has exactly one --model and one --effort of the role's pair,
# NOODLEBOT_MODEL_ROLE, NOODLEBOT_MODELS the unit's fresh copy of the file, and no CLAUDE_CODE_SUBAGENT_MODEL:
#   kn  a ready node K01: orchestrator        ku  a merged node F01 with a FOLLOWUP marker (a follow-up): orchestrator
#   kt  the triage of issue #5: triage        ka  the adoption's scaffold unit: orchestrator
#   kr  the resume of node K01's session idle by the usage limit: orchestrator (kept)
#   ki  the resume of issue #5's triage session idle by the usage limit: triage (kept)
# A stale models.json (other bytes) lies in the folder of each unit before its start or resume. The sessions of pull requests are in
# loop-s23-prroles.test.sh, the pickup's in loop-s23-pickrole.test.sh.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
exec </dev/null
. "$src/testdata/lib/loop-s20.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
. "$src/testdata/lib/loop-s23-roles.sh"

tags=(kn ku kt ka kr ki)
for t in "${tags[@]}"; do rl_new "$t"; done
s20repo kn "K01:0"
s20repo ku "F01:0"
git -C "$S20/ku/work" -c user.name=t -c user.email=t@t commit -q --allow-empty -m "F01 u-F01: built" &&
	git -C "$S20/ku/work" push -q "$S20/ku/forge/repo.git" main
s20repo kt ""
s20issue kt 5 noodlebot
s20repo ka "" "" nograph
s20repo kr "K01:0"
s20repo ki ""
s20issue ki 5 noodlebot
mkdir -p "$(s20state ku)/node/F01" && echo node/F01-followup-1 >"$(s20state ku)/node/F01/FOLLOWUP"
mkdir -p "$(s20state kr)/node/K01"
mkdir -p "$(s20state ki)/issue/5"
rl_pol
rl_idle kr node K01
rl_idle ki issue 5
ck "S23-AC-5: setup: node K01's session of the resume run is idle by the usage limit" test -s "$(s20state kr)/node/K01/session.pid"
ck "S23-AC-5: setup: issue #5's triage session of the resume run is idle by the usage limit" test -s "$(s20state ki)/issue/5/session.pid"
sk=$(s20state kn); su=$(s20state ku); st=$(s20state kt); sa=$(s20state ka); sr=$(s20state kr); si=$(s20state ki)
for d in "$sk/node/K01" "$su/node/F01" "$st/issue/5" "$sa/adopt/scaffold" "$sr/node/K01" "$si/issue/5"; do rl_stale "$d"; done
ck "S23-AC-5: setup: the policy file is valid under the profile" env HOME="$HOME" python3 -I "$src/models.py" check "$rl_good" --profile deepseek

echo "== S23-AC-5, S23-AC-6: a node, a follow-up, a triage, an adoption and the resumes of a node's and a triage's session"
for t in "${tags[@]}"; do rl_loop "$t"; done
DL=$(($(date +%s) + 60))
rl_unit kn orchestrator "$sk/node/K01" "a ready node"
rl_unit ku orchestrator "$su/node/F01" "a follow-up (a merged node's FOLLOWUP marker)"
ck "S23-AC-5: the follow-up start is the loop's follow-up one (its status line says so)" dl s20line ku 'started F01 .*as a follow-up'
rl_unit kt triage "$st/issue/5" "the triage of an issue"
rl_unit ka orchestrator "$sa/adopt/scaffold" "the adoption's scaffold unit"
rl_unit kr orchestrator "$sr/node/K01" "the resume of a node's session after the usage limit" resume
rl_unit ki triage "$si/issue/5" "the resume of an issue's triage session after the usage limit" resume
rl_release "${tags[@]}"
loop_end
