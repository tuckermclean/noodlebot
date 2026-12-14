#!/bin/bash
# S36-AC-3: the role request's pick names the capability of its guard role. Two real loops run side by side in step (the fake gh and
# the fake claude of testdata/lib/loop-s33.sh, the fake codex of testdata/harness/codex/, the run's fixture of testdata/lib/loop-s36.sh):
# the catalog has a Codex pool (cat-codex, tier 2, first in the catalog's order) and a Claude pool (cat-alpha, tier 4); the node A01 asks for a
# tester (ladder tiers [2,2]: only the Codex model qualifies by tier) and for a slice reviewer (tiers [2,4]: both qualify by tier, the Codex
# model first); the nb copy's router.py records the argv of each pick.
#   ct  harnesses/codex-roles names tester: the tester request is picked on the Codex pool (route.json cat-codex, profile poolcodex, a
#       `role session` status line naming both), its pick had --needs role_sessions and --needs role_session:tester; the reviewer request's
#       pick had --needs role_session:reviewer, the Codex model lacks it, and it is picked on the Claude pool (cat-alpha, poolalpha),
#       never named with poolcodex.
#   ce  harnesses/codex-roles empty (the file as shipped): the tester request has no model: it waits (`no model can take it`), its reason
#       names the harness's missing capability (role_session:tester), and it is never started on poolcodex; the reviewer goes to cat-alpha.
# The folders are under $tmp/S36.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S36" && S23=$tmp/S36 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"

routed_is() { [ "$(s36routed "$1" "$2" name)" = "$3" ] && [ "$(s36routed "$1" "$2" pool)" = "$4" ] && [ "$(cat "$(s33rdir "$1" "$2")/profile" 2>/dev/null)" = "$4" ]; }
has_route() { [ -s "$(s33rdir "$1" "$2")/route.json" ]; }
two_ids() { [ "$(cat "$S23/$1/rec/1/role.ids" 2>/dev/null | tr '\n' ' ')" = "1 2 " ]; }
log_line_with() { grep -F 'role session' "$(s23log "$1")" | grep -F -- "$2" | grep -qF -- "$3"; }
wait_reason() {   # the request's status says it waits: no model can take it, and names $3
	local s; s=$(cat "$(s33rdir "$1" "$2")/status" 2>/dev/null)
	case $s in 'waiting: '*) s23has "$s" 'no model can take it' && s23has "$s" "$3" ;; *) false ;; esac
}
lacks_recorded() {   # state/routes.jsonl (the router's record of each decision): a tester pick whose candidate cat-codex is "not qualified: ... harness codex lacks ... role_session:tester"
	python3 -I -c 'import json, sys
for l in open(sys.argv[1]):
    try:
        v = json.loads(l)
    except ValueError:
        continue
    if v.get("role") != "tester":
        continue
    for c in v.get("candidates", []):
        t = json.dumps(c)
        if "cat-codex" in t and "harness codex lacks" in t and "role_session:tester" in t:
            sys.exit(0)
sys.exit(1)' "$S23/$1/data/state/routes.jsonl" 2>/dev/null
}
no_codex_start() { [ ! -e "$S23/$1/codexlog/argv" ]; }

echo "== setup: two loops side by side"
s36new ct "tester
"
s36new ce ""
for t in ct ce; do
	s33todo "$t" "tester 1 noodlebot:tester" "slice_reviewer 1 noodlebot:reviewer"
	s36loop "$t"
	eval "l$t=\$s23pid"
done
for t in ct ce; do
	s23ok "$t" "setup: the policy and the catalog are valid together" \
		env HOME="$S23/$t/home" python3 -I "$src/models.py" check "$S23/$t/home/.config/noodlebot/models.json" --catalog "$S23/$t/home/.config/noodlebot/catalog.json"
done
s23ok ct "setup: harness codex reports role_session:tester in the run's copy (codex-roles names tester)" \
	sh -c 'python3 -I "$1" capabilities | grep -qx role_session:tester' sh "$S23/ct/nb/scheduler/harness.py"
s23ok ce "setup: harness codex reports no role_session:tester in the run's copy (codex-roles empty)" \
	sh -c '! SCHED_HARNESS=codex python3 -I "$1" capabilities | grep -qx role_session:tester' sh "$S23/ce/nb/scheduler/harness.py"

echo "== S36-AC-3: codex-roles names tester: the tester is picked on the Codex pool, the reviewer on the Claude pool"
s23okw ct "S36-AC-3: node A01 starts and makes its two requests (ids 1 and 2)" 25 two_ids ct
s23okw ct "S36-AC-3: the tester request is picked (roles/1/route.json)" 25 has_route ct 1
s23okw ct "S36-AC-3: the reviewer request is picked (roles/2/route.json)" 25 has_route ct 2
s23ok ct "S36-AC-3: the tester's route is the Codex model (cat-codex, poolcodex; its profile file says poolcodex)" routed_is ct 1 cat-codex poolcodex
s23ok ct "S36-AC-3: the status log has a 'role session' line naming cat-codex and poolcodex" log_line_with ct cat-codex poolcodex
s23ok ct "S36-AC-3: the tester's pick had --needs role_sessions and --needs role_session:tester (adjacent)" \
	s36picked ct tester "--needs role_sessions" "--needs role_session:tester"
s23ok ct "S36-AC-3: the reviewer's pick had --needs role_sessions and --needs role_session:reviewer" \
	s36picked ct slice_reviewer "--needs role_sessions" "--needs role_session:reviewer"
s23ok ct "S36-AC-3: the tester's pick did not ask for role_session:reviewer" s36nopick ct tester "--needs role_session:reviewer"
s23ok ct "S36-AC-3: the reviewer's route is the Claude model (cat-alpha, poolalpha; its profile file says poolalpha)" routed_is ct 2 cat-alpha poolalpha
s23ok ct "S36-AC-3: the reviewer request's route, profile and status never name poolcodex or cat-codex" \
	sh -c '! grep -qE "poolcodex|cat-codex" "$1/route.json" "$1/profile" "$1/status" 2>/dev/null' sh "$(s33rdir ct 2)"
s23ok ct "S36-AC-3: the status log has a 'role session' line naming cat-alpha and poolalpha" log_line_with ct cat-alpha poolalpha

echo "== S36-AC-3: codex-roles empty: the tester has no model that takes it, and is never started on the Codex pool"
s23okw ce "S36-AC-3: node A01 starts and makes its two requests (ids 1 and 2)" 25 two_ids ce
s23okw ce "S36-AC-3: the reviewer request is picked (roles/2/route.json)" 25 has_route ce 2
s23okw ce "S36-AC-3: the tester request waits: its status says 'waiting: ' and 'no model can take it'" 25 wait_reason ce 1 'no model can take it'
s23ok ce "S36-AC-3: the router's record of the tester's pick says why the Codex model did not qualify: harness codex lacks role_sessions, role_session:tester" lacks_recorded ce
s23ok ce "S36-AC-3: the tester request holds no route (no route.json)" sh -c '[ ! -e "$1/route.json" ]' sh "$(s33rdir ce 1)"
s23ok ce "S36-AC-3: the tester's pick had --needs role_session:tester" s36picked ce tester "--needs role_session:tester"
s23ok ce "S36-AC-3: the reviewer is picked on the Claude pool (cat-alpha, poolalpha)" routed_is ce 2 cat-alpha poolalpha

echo "== S36-AC-3: over three more ticks"
s23ticks 3 ct ce || fail "S36-AC-3: setup: the loops went through three more ticks"
s23ok ct "S36-AC-3: the tester is still on cat-codex and the reviewer on cat-alpha" sh -c '[ "$1" = cat-codex ] && [ "$2" = cat-alpha ]' sh "$(s36routed ct 1 name)" "$(s36routed ct 2 name)"
s23ok ce "S36-AC-3: the tester still waits and holds no route" sh -c '[ ! -e "$1/route.json" ]' sh "$(s33rdir ce 1)"
s23ok ce "S36-AC-3: no status-log 'role session' line names poolcodex or cat-codex" sh -c '! grep -F "role session" "$1" | grep -qE "poolcodex|cat-codex"' sh "$(s23log ce)"
s23ok ce "S36-AC-3: the fake codex was never run (no exec recorded)" no_codex_start ce

for t in ct ce; do s23release "$t"; done
s23stop "$lct"
s23stop "$lce"
loop_end
