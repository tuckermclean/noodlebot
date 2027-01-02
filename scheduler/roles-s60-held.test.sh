#!/bin/bash
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
# Reuse the offline runner and linked-tree fixture up to its scenario driver.
source <(sed '/^for scenario in /,$d' "$(dirname "$0")/roles-s60-restore.test.sh") || exit 1
sed -nE '/^(feedback_ended|update_ended|cleanup_merged|resume_paused|start_node|start_feedback|start_update|free_branch)\(\) \{/,/^\}/p' "$src/loop.sh" >>"$tmp/functions"
. "$tmp/functions"
declare -A role_said
task_name() { basename "$1"; }
sed -nE "/^role_in_turn\\(/p; /^role_unit_free\\(/,/^}/p" "$src/loop.sh" >"$tmp/free"
. "$tmp/free"
here=$src clone=$tmp/repo
declare -A sseen wspec rsaid
pol_hold=0 starthold=0 roles_on=1 cap_order='' route_on=0
say() { echo "$*" >>"$root/log"; }
scope_check() { return 0; }
has_cap() { return 0; }
full() { return 1; }
on_profile() { return 0; }
hev() { echo anthropic; }
# Stop before launching a real session.
fresh_log() { touch "$root/resuming"; return 1; }
oom_note() { :; }
bg_cut_off() { return 1; }
drop_update_commits() { return 0; }
fu_branch() { return 1; }
is_adopt_br() { return 1; }
fb_blocked() { return 1; }

blocked() { role_said=(); "$@"; [ "$?" = 1 ] && grep -q "worktree is not free" "$root/log"; }
for action in feedback update turns removed unwritable; do
	begin "$action" || { fail "S60-AC-2 setup $action"; continue; }
	state=$unit wtroot=$root/trees wtroot_p=$wtroot
	rm -f "$first/session.pid"
	if [ "$action" = unwritable ]; then
		mkdir "$owner/violation.tmp"
	else
		touch "$owner/fail.restore"
	fi
	if [ "$action" = unwritable ]; then tick 2; else runner_fails && tick; fi || { fail "S60-AC-2 $action runner"; continue; }
	check 2 "$action holds the request" test ! -e "$owner/result.json"
	case $action in
	feedback)
	check 2 "update start blocked" blocked start_update 1 spec/test main head tick
	check 2 "feedback start blocked" blocked start_feedback pr 1 1 spec/test tick
		echo 'urgent 123 abc' >"$first/paused"
		printf '%s\nprompt\n' "$wt" >"$first/paused.run"
		resume_paused tick
		check 2 "paused session waits before opening its log" test ! -e "$root/resuming"
		rm -f "$first/paused"
		touch "$first/FEEDBACK.md"
		feedback_ended "$first" tick 0
		check 2 "feedback exit keeps held PR tree" damaged ;;
	update)
		update_ended "$first" tick 0
		check 2 "update exit keeps held PR tree" damaged ;;
	turns)
	check 2 "node start blocked" blocked start_node Z01 test tick
	check 2 "branch release blocked" blocked free_branch turns-main "$wtroot/other" tick '*'
		merged=Z01
		cleanup_merged
		check 2 "merged cleanup preserves held evidence" damaged ;;
	removed)
		git -C "$clone" worktree remove --force "$wt" || exit 1
		tick
		check 3 "removed tree settles" test -f "$owner/result.json"
		check 3 "removed tree skips publication" test "$(grep -c '^publish-notes$' "$owner/operations")" = 0
	check 3 "removed tree retains append bytes" grep -rFq -f "$tmp/append" "$owner" 
		check 3 "removed tree logs retained staged notes" grep -Ei 'note.*(kept|remain|stay|store|retain|left)' "$root/log" ;;
	unwritable)
		check 3 "unrecordable violation prevents restoration" damaged
		check 3 "unrecordable violation retains claim" test -f "$owner/reserve"
		rmdir "$owner/violation.tmp"
		tick
		check 3 "retry records forbidden write" grep -q evidence.md "$owner/violation" ;;
	esac
done
[ "$fails" = 0 ]
