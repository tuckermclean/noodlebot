#!/bin/bash
# S42-AC-4 (slice 3), the fake-loop end-to-end case: with registered hooks, a valid version 2 policy and catalog, Codex admits
# the role-dispatching session kinds; with version 1, or a Codex whose hooks probe fails, it does not. The runs are the S36
# fixture (testdata/lib/loop-s36.sh on loop-s23.sh/loop-s32.sh/loop-s33.sh): a version 2 policy, a catalog with cat-codex
# (pool poolcodex, HARNESS=codex, tier 2, FIRST in the catalog) and cat-alpha (poolalpha, tier 4), the fake Codex of
# testdata/harness/codex/ (behind a wrapper on PATH that answers `features list`), and a ready node A01 from s23new's graph.
#
#   ok  hooks on, version 2 policy + catalog, SCHED_PROFILES=poolcodex,poolalpha, codex-roles naming tester, implementer and
#       reviewer: the node A01 build is started under the Codex pool first (the started line names cat-codex and poolcodex;
#       the unit's route.json and profile say poolcodex; the codex exec registered the guard hook), and the run's codex-roles
#       still offers role_sessions with all three role_session:<role> capabilities (S36's checks stay active).
#       Node-PR updates and feedback run through the same routed selection (router.py start --kind update/feedback, the path
#       loop.sh's launch takes when route_on): both pick cat-codex on poolcodex. They are checked here rather than started by
#       the loop, because preparing a spec/node PR and its feedback needs the forge world (loop-s20.sh), which the S36 fixture
#       does not carry: a start of those kinds is the same router.py start the node build just exercised end-to-end.
#   v1  a valid version 1 policy, SCHED_PROFILES=poolcodex (only): the ready node waits with the roles hold (one line "no
#       eligible profile runs it: harness codex lacks roles"), no start, no codex exec, no FAILED; and the loop's own
#       capacity.py select --kind update/feedback refuses poolcodex with the same reason.
#   nh  version 2 policy + catalog, SCHED_PROFILES=poolcodex (only) and a wrapper whose `features list` reports hooks false:
#       the node takes no start, no codex exec, no FAILED, and the wait names harness codex lacks roles; the run's router.py
#       start --kind update/feedback says none, its record naming harness codex lacks roles.
# Every check is a PASS or FAIL line of its own; the three loops run side by side in step.
#   bash scheduler/loop-s42.test.sh   (make test)
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"   # the runner runs *.test.sh with sh, except loop.test.sh
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|CODEX_[A-Za-z0-9_]*\|OPENAI_[A-Za-z0-9_]*\|FAKE_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_5H_LIMIT USAGE_7D_MARGIN USAGE_7D_PACE USAGE_PROBE USAGE_PROBE_AGE USAGE_PROBE_EVERY GH_TOKEN GITHUB_TOKEN
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
# the shared helpers keep their runs under $S23: here that is a folder named after this node
mv "$S23" "$tmp/S42" && S23=$tmp/S42 || exit 1
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"

fx=$src/testdata/harness/codex
ROLES3="tester
implementer
reviewer
"
# s42policy <tag>: every role's rung 0 spans tiers 2-4 at effort high, so cat-codex (tier 2, first in the catalog) qualifies
# for the node build's orchestrator and for the update/feedback kinds' orchestrator.
s42policy() {
	local h=$S23/$1/home/.config/noodlebot
	python3 -I -c 'import json
r = {"ladder": [{"tiers": [2, 4], "effort": "high"}]}
d = {k: r for k in ("orchestrator", "triage", "pickup", "tester", "slice_reviewer", "final_reviewer", "implementer", "difficult")}
print(json.dumps(dict(version=2, **d)))' >"$h/models.json.tmp" && mv -fT "$h/models.json.tmp" "$h/models.json"
}

echo "== setup: three runs side by side (the S36 fixture), the codex wrappers on PATH"
s36new ok "$ROLES3"
# a codex profile takes no AUTH key (s36new's file has AUTH=oauth, which the harness refuses: no session would run)
s23profile ok poolcodex HARNESS=codex
s36new v1 "$ROLES3"
s36new nh "$ROLES3"
s42policy ok; s42policy nh
s23policy v1 "$src/testdata/models/valid.json"   # a valid version 1 policy
# The shared codex wrapper (all runs' PATH): answers the hooks probe, else the fixture's fake codex.
cat >"$S23/bin/codex" <<EOS
#!/bin/sh
case "\${1:-} \${2:-}" in
"features list") printf 'hooks stable true\n'; exit 0 ;;
esac
exec "$fx/codex" "\$@"
EOS
chmod +x "$S23/bin/codex"
# A wrapper for the hooks-less run, on its own PATH prefix: the probe reports the hooks feature false.
mkdir -p "$S23/nohooks"
cat >"$S23/nohooks/codex" <<EOS
#!/bin/sh
case "\${1:-} \${2:-}" in
"features list") printf 'hooks stable false\n'; exit 0 ;;
esac
exec "$fx/codex" "\$@"
EOS
chmod +x "$S23/nohooks/codex"
for t in ok v1 nh; do s23ok "$t" "setup: the run's own policy and catalog are valid together" \
	env HOME="$S23/$t/home" python3 -I "$src/models.py" check "$S23/$t/home/.config/noodlebot/models.json" --catalog "$S23/$t/home/.config/noodlebot/catalog.json"; done

s23loop ok SCHED_PROFILES=poolcodex,poolalpha CODEX_HOME="$S23/ok/codexhome" FAKE_CODEX_LOG="$S23/ok/codexlog" \
	FAKE_CODEX_OUTPUT="$fx/normal.jsonl"
lok=$s23pid
s23loop v1 SCHED_PROFILES=poolcodex CODEX_HOME="$S23/v1/codexhome" FAKE_CODEX_LOG="$S23/v1/codexlog" \
	FAKE_CODEX_OUTPUT="$fx/normal.jsonl"
lv1=$s23pid
s23loop nh "PATH=$S23/nohooks:$S23/bin:$PATH" SCHED_PROFILES=poolcodex CODEX_HOME="$S23/nh/codexhome" FAKE_CODEX_LOG="$S23/nh/codexlog" \
	FAKE_CODEX_OUTPUT="$fx/normal.jsonl"
lnh=$s23pid

codex_ran() { [ -e "$S23/$1/codexlog/argv" ]; }
node_started() { grep -qF 'started A01 ' "$(s23log "$1")" 2>/dev/null; }
no_failed() { [ ! -e "$(s23state "$1")/node/A01/FAILED" ]; }
node_route_is() { local u=$1; [ "$(s32jv "$u/route.json" name)" = cat-codex ] && [ "$(s32jv "$u/route.json" pool)" = poolcodex ] && [ "$(cat "$u/profile" 2>/dev/null)" = poolcodex ]; }
# rsel <tag> <dir> <kind> <unit> <profiles>: the run's own router.py start for the unit (the routed selection launch makes);
# sets rout, rrout, rc.
rsel() {
	local pfx=
	mkdir -p "$2" || exit 1
	case $1 in nh) pfx=$S23/nohooks: ;; esac
	rout=$(HOME="$S23/$1/home" NOODLEBOT_DATA="$S23/$1/data" SCHED_PROFILES="$5" PATH="$pfx$S23/bin:$PATH" \
		python3 -I "$S23/$1/nb/scheduler/router.py" start --state "$2" --role orchestrator --kind "$3" --unit "$4" 2>"$tmp/err")
	rc=$?
	rrout="$2"
}
# csel <tag> <kind> <profiles>: the run's own capacity.py select for the kind over that order, claiming under pr/9; sets cout, crc.
csel() {
	local d=$S23/$1/data k=$S23/$1/data/state/$1/pr/9
	mkdir -p "$k" || exit 1
	cout=$(HOME="$S23/$1/home" NOODLEBOT_DATA="$d" SCHED_START_GAP=60 PATH="$S23/bin:$PATH" \
		python3 -I "$S23/$1/nb/scheduler/capacity.py" select --profiles "$3" --claim "$k" --kind "$2" 2>"$tmp/cerr")
	crc=$?
}
rout_is() { [ "$rc" -eq 0 ] && [ "$(printf '%s\n' "$rout" | python3 -I -c 'import json,sys; r=json.load(sys.stdin); print(r["name"], r["pool"])' 2>/dev/null)" = "cat-codex poolcodex" ]; }
# is_none <text>: the first line is "none" or "none: ..." (router.py start's and capacity.py select's no-pick line).
is_none() { case ${1%%$'\n'*} in none | none:*) return 0 ;; esac; return 1; }

echo "== S42-AC-4: hooks + version 2 policy + catalog: the node build starts under Codex first, with guarded routed roles"
s23okw ok "S42-AC-4: the ready node A01 starts under the Codex pool (the fake codex ran an exec)" 20 codex_ran ok
s23ok ok "S42-AC-4: the started line names the Codex catalog model and pool (cat-codex on poolcodex)" s32started ok 1 cat-codex poolcodex
s23ok ok "S42-AC-4: the node unit's route.json and profile name cat-codex and poolcodex" node_route_is "$(s23state ok)/node/A01"
s23ok ok "S42-AC-4: the codex exec registered the guard PreToolUse hook" sh -c 'grep -aq "hooks.PreToolUse" "$1/argv"' sh "$S23/ok/codexlog"
s23ok ok "S42-AC-4: S36 stays active: the run's codex-roles offers role_sessions with tester, implementer and reviewer" sh -c '
for c in role_sessions role_session:tester role_session:implementer role_session:reviewer; do
	SCHED_HARNESS=codex python3 -I "$1" capabilities | grep -qx "$c" || exit 1
done' sh "$S23/ok/nb/scheduler/harness.py"
# Node-PR updates and feedback go through the same routed selection launch uses (router.py start --kind update/feedback).
rsel ok "$S23/ok/data/state/ok/pr/9" update pr/9 poolcodex,poolalpha
if rout_is; then pass "S42-AC-4: a node-PR update's routed pick selects Codex first (cat-codex on poolcodex)"; else fail "S42-AC-4: a node-PR update's routed pick selects Codex first (rc $rc, out [$rout], err [$(cat "$tmp/err" 2>/dev/null)])"; fi
rsel ok "$S23/ok/data/state/ok/pr/10" feedback pr/10 poolcodex,poolalpha
if rout_is; then pass "S42-AC-4: a feedback session's routed pick selects Codex first (cat-codex on poolcodex)"; else fail "S42-AC-4: a feedback session's routed pick selects Codex first (rc $rc, out [$rout], err [$(cat "$tmp/err" 2>/dev/null)])"; fi

echo "== S42-AC-4: version 1: the kinds cannot be admitted on Codex, and the node waits with the roles hold"
s23okw v1 "S42-AC-4: version 1: the ready node waits, one roles-hold line says no eligible profile runs it" 25 \
	grep -qF 'no eligible profile runs' "$(s23log v1)"
s23okw nh "S42-AC-4: hooks-less Codex: the ready node is not started and the wait names harness codex lacks roles" 25 \
	grep -qF 'harness codex lacks roles' "$(s23log nh)"
s23ticks 3 v1 nh || fail "S42-AC-4: setup: the v1 and hooks-less loops went through three more ticks"
s23ok v1 "S42-AC-4: version 1: the hold line names the unit A01 and the reason harness codex lacks roles" sh -c \
	'grep -F "no eligible profile runs" "$1" | grep -F -- A01 | grep -qF "harness codex lacks roles"' sh "$(s23log v1)"
s23ok v1 "S42-AC-4: version 1: the node took no start (no started line) and no codex exec ran" sh -c '! grep -qF "started A01 " "$1" && [ ! -e "$2/argv" ]' \
	sh "$(s23log v1)" "$S23/v1/codexlog"
s23ok v1 "S42-AC-4: version 1: the node has no FAILED" no_failed v1
csel v1 update poolcodex
if [ "$crc" -eq 0 ] && is_none "$cout" && s23has "$(cat "$tmp/cerr" 2>/dev/null)" 'harness codex lacks roles'; then
	pass "S42-AC-4: version 1: the update kind's selection refuses Codex ('harness codex lacks roles')"
else fail "S42-AC-4: version 1: the update kind's selection refuses Codex (rc $crc, out [$cout], err [$(cat "$tmp/cerr" 2>/dev/null)])"; fi
csel v1 feedback poolcodex
if [ "$crc" -eq 0 ] && is_none "$cout" && s23has "$(cat "$tmp/cerr" 2>/dev/null)" 'harness codex lacks roles'; then
	pass "S42-AC-4: version 1: the feedback kind's selection refuses Codex ('harness codex lacks roles')"
else fail "S42-AC-4: version 1: the feedback kind's selection refuses Codex (rc $crc, out [$cout], err [$(cat "$tmp/cerr" 2>/dev/null)])"; fi

echo "== S42-AC-4: missing hooks: the kinds cannot be admitted on Codex either"
s23ok nh "S42-AC-4: hooks-less Codex: no codex exec ran and no started line names A01" sh -c '! grep -qF "started A01 " "$1" && [ ! -e "$2/argv" ]' \
	sh "$(s23log nh)" "$S23/nh/codexlog"
s23ok nh "S42-AC-4: hooks-less Codex: the node has no FAILED" no_failed nh
rsel nh "$S23/nh/data/state/nh/pr/9" update pr/9 poolcodex
if [ "$rc" -eq 1 ] && is_none "$rout" && grep -qF 'harness codex lacks roles' "$S23/nh/data/state/routes.jsonl" 2>/dev/null; then
	pass "S42-AC-4: hooks-less Codex: the update kind's routed pick says none, its record naming the missing roles"
else fail "S42-AC-4: hooks-less Codex: the update kind's routed pick says none naming the missing roles (rc $rc, out [$rout])"; fi
rsel nh "$S23/nh/data/state/nh/pr/10" feedback pr/10 poolcodex
if [ "$rc" -eq 1 ] && is_none "$rout"; then
	pass "S42-AC-4: hooks-less Codex: the feedback kind's routed pick says none"
else fail "S42-AC-4: hooks-less Codex: the feedback kind's routed pick says none (rc $rc, out [$rout], err [$(cat "$tmp/err" 2>/dev/null)])"; fi

for t in ok v1 nh; do s23release "$t"; done
s23stop "$lok"
s23stop "$lv1"
s23stop "$lnh"
loop_end
