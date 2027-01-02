#!/bin/bash
# S60-AC-2/3: while a role request's restore is pending, it owns its physical worktree under every path spelling and the
# branch of its snapshot, and its staged notes and violation survive to one settlement.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
# Reuse the offline runner and linked-tree fixture up to its scenario driver.
source <(sed '/^for scenario in /,$d' "$(dirname "$0")/roles-s60-restore.test.sh") || exit 1
sed -nE '/^(feedback_ended|update_ended|cleanup_merged|resume_paused|resume_idle|free_branch)\(\) \{/,/^\}/p' "$src/loop.sh" >>"$tmp/functions"
. "$tmp/functions"
declare -A role_said wspec rsaid sseen cap_said
task_name() { basename "$1"; }
sed -nE "/^role_in_turn\\(/p; /^role_unit_free\\(/,/^}/p" "$src/loop.sh" >"$tmp/free"
. "$tmp/free"
here=$src clone=$tmp/repo
pol_hold=0 starthold=0 roles_on=1 cap_order='' route_on=0 ramp=0 throttled=0 implicit_codex=0
say() { echo "$*" >>"$root/log"; }
note() { say "$@"; }
scope_check() { return 0; }
has_cap() { return 0; }
full() { return 1; }
on_profile() { return 0; }
hev() { echo anthropic; }
# Record which unit reaches its resume, and stop before launching a real session.
fresh_log() { echo "$1" >>"$root/resuming"; return 1; }
oom_note() { :; }
unit_kind() { echo node; }
bg_cut_off() { return 1; }
drop_update_commits() { dropped=0; }
# The unit sessions of these fixtures have ended as far as free_branch is concerned.
alive() { return 1; }
fu_branch() { return 1; }

# Start a held request: the restore fails when the runner ends by itself.
hold() {
	begin "$1" || return 1
	state=$unit wtroot=$root/trees
	wtroot_p=$(cd "$wtroot" && pwd -P)
	touch "$owner/fail.restore"
}
held_now() { runner_fails && tick && damaged && [ ! -e "$owner/result.json" ]; }
not_resumed() { ! grep -qx "$next" "$root/resuming" 2>/dev/null; }
evidence_kept() { damaged && [ -f "$wt/out/node/Z01/brief.md" ]; }

# trees/A01 is a link to trees/Z01, which Z01's request owns.
alias_unit() {
	hold turns && held_now || return 1
	rm "$next/session.pid"
	for u in "$next A01" "$unit/node/B01 B01"; do
		echo 'urgent 123 abc' >"${u% *}/paused"
		printf '%s\nprompt\n' "$wtroot/${u#* }" >"${u% *}/paused.run"
	done
	resume_paused tick
	check 2 "alias: a paused session of the held tree is not resumed" not_resumed
	check 2 "alias: a paused session of another tree is resumed" grep -qx "$unit/node/B01" "$root/resuming"
	rm -f "$next/paused" "$next/paused.run" "$unit/node/B01/paused" "$unit/node/B01/paused.run" "$root/resuming"
	echo "$parent" >"$next/session.pid"
	(
		alive() { return 0; }
		idle_by_limit() { echo '1 sid'; }
		live=()
		resume_idle tick "$next"
	)
	check 2 "alias: an idle session of the held tree is not resumed" not_resumed
	rm "$next/session.pid"
	mkdir -p "$wt/out/node/A01" && echo evidence >"$wt/out/node/A01/log.md" || return 1
	merged=A01
	cleanup_merged
	check 2 "alias: merged cleanup leaves the held tree's files in place" test -f "$wt/out/node/A01/log.md"
	check 2 "alias: merged cleanup leaves the alias path in place" test -L "$wtroot/A01"
	check 3 "alias: merged cleanup preserves the damaged evidence" evidence_kept
}

# trees/pr-2 is a link to trees/pr-1, which pr/1's request owns: the session ends of PR 2 reach it by that spelling.
alias_end() {
	hold pralias && held_now || return 1
	ln -s pr-1 "$wtroot/pr-2" && mkdir -p "$unit/pr/2" || return 1
	update_ended "$unit/pr/2" tick 0
	check 2 "alias: an update end by another spelling keeps the held tree" evidence_kept
	check 2 "alias: an update end by another spelling keeps its branch checked out" test "$(git -C "$wt" symbolic-ref -q --short HEAD)" = pralias-main
	feedback_ended "$unit/pr/2" tick 0
	check 2 "alias: a feedback end by another spelling keeps the held tree" evidence_kept
}

# The role detaches HEAD before its restore fails: no worktree lists the snapshot's branch.
detached() {
	local before competitor=''
	hold detach || return 1
	before=$(git -C "$wt" rev-parse refs/heads/detach-main) &&
		git -C "$wt" checkout -q --detach && held_now || return 1
	# A competitor does what a node or update start does: free the branch, then take it and commit.
	if free_branch detach-main "$wtroot/B01" tick '*'; then
		git -C "$wtroot/B01" checkout -q detach-main &&
			git -C "$wtroot/B01" -c user.name=t -c user.email=t@t commit -q --allow-empty -m competitor &&
			competitor=$(git -C "$wtroot/B01" rev-parse HEAD) &&
			git -C "$wtroot/B01" checkout -q detach-other || return 1
	fi
	check 2 "detached: the snapshot's branch is not free while recovery is pending" test -z "$competitor"
	recovers detached failed
	if [ -n "$competitor" ]; then
		check 2 "detached: recovery loses no competitor commit" git -C "$wt" merge-base --is-ancestor "$competitor" refs/heads/detach-main
	fi
	check 2 "detached: HEAD is back on the snapshot's branch" test "$(git -C "$wt" symbolic-ref -q HEAD)" = refs/heads/detach-main
	if [ -z "$competitor" ]; then
		check 2 "detached: the branch is where the snapshot had it" test "$(git -C "$wt" rev-parse refs/heads/detach-main)" = "$before"
		check 2 "detached: the branch is free once recovered" free_branch detach-main "$wtroot/B01" tick '*'
		check 2 "detached: the freed branch can be taken" git -C "$wtroot/B01" checkout -q detach-main
	fi
}

# The staged brief in the request's note store, decoded, is exactly the original and the append.
stored() {
	python3 -I -B - "$owner/orchestrator-notes.json" "$tmp/expected" <<'PY'
import base64, json, pathlib, sys
store, expected = map(pathlib.Path, sys.argv[1:])
data = base64.b64decode(json.loads(store.read_bytes())["notes"]["out/node/Z01/brief.md"], validate=True)
sys.exit(0 if data == expected.read_bytes() else 1)
PY
}
removed() {
	hold removed && runner_fails || return 1
	git -C "$clone" worktree remove --force "$wt" && tick || return 1
	check 3 "removed tree: the request settles" test -f "$owner/result.json"
	check 3 "removed tree: the store keeps the exact staged brief" stored
}

# The runner ends by itself, uncancelled, and cannot record the violation.
unwritable() {
	local pid
	begin unwritable || return 1
	mkdir "$owner/violation.tmp" && pid=$(cat "$owner/session.pid") || return 1
	echo ended >"$owner/end.blue"
	wait_until 8 gone "$pid" && tick && tick || return 1
	check 2 "unwritable: no result while the violation cannot be recorded" test ! -e "$owner/result.json"
	check 2 "unwritable: the claim is held" grep -qx blue "$owner/reserve"
	check 2 "unwritable: the claim is not settled" test ! -e "$owner/charges"
	check 3 "unwritable: the forbidden write is still there" damaged
	held "$alias_req" "unwritable: the queued reviewer"
	rmdir "$owner/violation.tmp" && tick && tick && ran "$alias_req" blue || return 1
	check 3 "unwritable: the violation records the forbidden write" grep -q evidence.md "$owner/violation"
	check 3 "unwritable: the result keeps the violation" grep -q 'role violation: .*evidence.md' "$owner/result.json"
	check 2 "unwritable: settled and released once" settled "$owner" blue
	check 2 "unwritable: no snapshot before the terminal result" test ! -e "$alias_req/early-snapshot"
	check 3 "unwritable: evidence restored and notes published exactly" snapshot "$alias_req" "$tmp/expected" "$(git -C "$wt" rev-parse HEAD)"
	end_run "$alias_req" blue ended && tick || return 1
}

for scenario in alias_unit alias_end detached removed unwritable; do
	"$scenario" || fail "S60-AC-2 $scenario did not reach its end"
done

[ "$fails" = 0 ]
