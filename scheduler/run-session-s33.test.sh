#!/bin/sh
# S33-AC-3 (Change 3): a role session's end runs no role-run fill. run-session.sh fills the worktree's out/*/*/role-runs.jsonl at the
# end of a session (C03-AC-6); a role session (its state folder <unit>/roles/<n> holds request.json) runs in the node's worktree, where
# the orchestrator's record has pending lines, and must not touch them: that fill belongs to the node's own session. With the fake
# harness (SCHED_HARNESS=fake, testdata/role-runs/one/events.jsonl) and a worktree holding the fixture's pending record:
#   a  control: an ordinary session (state folder without request.json) fills the record and writes the repository's ledger
#   b  a role session (state folder <unit>/roles/1 with request.json and route.json): it ends (exit 0, session.rc 0), the record is
#      byte-identical to what it was, and no <unit>/role-runs.jsonl (the stray ledger of the fill) exists
# Cases run together; scratch under $tmp. RUN_SESSION overrides the script under test.
src=$(cd "$(dirname "$0")" && pwd)
. "$src/testdata/lib/common.sh"
fx=$src/testdata/role-runs/one
RUN_SESSION=${RUN_SESSION:-$src/run-session.sh}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\|FAKE_HARNESS_[A-Za-z0-9_]*\)=.*/\1/p'); do
	unset "$v"
done
unset USAGE_7D_MARGIN CLAUDE_CONFIG_DIR TMUX
REPO=acme/widgets

# mk <case> <state dir relative to $c/root/state/widgets>: $c/wt with the fixture's pending record, $c/home, the state folder
mk() {
	c=$tmp/$1; wt=$c/wt; st=$c/root/state/widgets/$2
	mkdir -p "$wt/out/node/C03" "$c/home" "$st" || exit 1
	cp "$fx/role-runs.jsonl" "$wt/out/node/C03/role-runs.jsonl"
}
rs() {
	c=$tmp/$1; st=$c/root/state/widgets/$2
	env HOME="$c/home" SCHED_HARNESS=fake FAKE_HARNESS_SCRIPT="$fx/events.jsonl" NOODLEBOT_FORGE_REPO=$REPO \
		bash "$RUN_SESSION" "$c/wt" "$st" "/node C03" >"$c/out" 2>"$c/err"
	echo $? >"$c/exit"
}

mk a node/C03
mk b node/C03/roles/1
printf '{"id":1,"role":"tester","agent":"noodlebot-tester","prompt":"p"}\n' >"$tmp/b/root/state/widgets/node/C03/roles/1/request.json"
printf '{"name":"m","pool":"p","model":"fake-id","effort":"high","rung":1,"tier":"t","harness":"claude"}\n' >"$tmp/b/root/state/widgets/node/C03/roles/1/route.json"
rs a node/C03 &
rs b node/C03/roles/1 &
wait

a=$tmp/a b=$tmp/b bu=$tmp/b/root/state/widgets/node/C03
[ "$(cat "$a/exit" 2>/dev/null)" = 0 ] && [ "$(cat "$a/root/state/widgets/node/C03/session.rc" 2>/dev/null)" = 0 ] \
	&& pass "S33-AC-3 control: an ordinary session runs to its end (exit 0, session.rc 0)" || fail "S33-AC-3 control: an ordinary session runs to its end (exit 0, session.rc 0)"
n=$(grep -cE '"session": ?"sess-one"' "$a/wt/out/node/C03/role-runs.jsonl" 2>/dev/null)
[ "$n" = 6 ] && pass "S33-AC-3 control: an ordinary session's end fills the worktree's record (six lines carry the session)" \
	|| fail "S33-AC-3 control: an ordinary session's end fills the worktree's record (six lines carry the session: $n)"
[ -s "$a/root/state/widgets/role-runs.jsonl" ] && pass "S33-AC-3 control: ... and writes the repository's ledger" || fail "S33-AC-3 control: ... and writes the repository's ledger"

[ "$(cat "$b/exit" 2>/dev/null)" = 0 ] && [ "$(cat "$b/root/state/widgets/node/C03/roles/1/session.rc" 2>/dev/null)" = 0 ] \
	&& pass "S33-AC-3: a role session runs to its end (exit 0, session.rc 0)" || fail "S33-AC-3: a role session runs to its end (exit 0, session.rc 0)"
cmp -s "$fx/role-runs.jsonl" "$b/wt/out/node/C03/role-runs.jsonl" \
	&& pass "S33-AC-3: a role session's end leaves the worktree's pending record byte-identical (no fill)" \
	|| fail "S33-AC-3: a role session's end leaves the worktree's pending record byte-identical (no fill)"
[ ! -e "$bu/role-runs.jsonl" ] && pass "S33-AC-3: ... and creates no <unit>/role-runs.jsonl" || fail "S33-AC-3: ... and creates no <unit>/role-runs.jsonl"
[ "$fails" = 0 ] || exit 1
