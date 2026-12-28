#!/bin/sh
# S48-AC-3: kill only the fake role's runner after its write and the
# orchestrator note write, so the loop has to check and restore the worktree.
[ -n "${BASH_VERSION:-}" ] || exec bash "$0" "$@"
. "$(dirname "$0")/testdata/lib/loop-prelude.sh"
. "$src/testdata/lib/loop-s23.sh"
. "$src/testdata/lib/loop-s23-model.sh"
. "$src/testdata/lib/loop-s32.sh"
. "$src/testdata/lib/loop-s33.sh"
. "$src/testdata/lib/loop-s36.sh"
. "$src/testdata/lib/loop-s36-end.sh"
. "$src/testdata/lib/loop-s36-kill.sh"
. "$src/testdata/lib/loop-s36-orphan.sh"

tag=fallback
s36new "$tag" ""
s36end_write "$tag" noodlebot:implementer x.test.sh
s36end_loop "$tag"
loop_pid=$s23pid
request=$(s33rdir "$tag" 1)
note=out/node/A01/brief.md
printf 'orchestrator note after snapshot\n\n' >"$tmp/expected-note"

exercise_fallback() {
	s23okw "$tag" "S48-AC-3: node session is ready" 12 s36end_ready "$tag"
	wt=$(s36end_wt "$tag")
	[ -d "$wt" ] || return
	base=$(git -C "$wt" rev-parse HEAD)
	s33todo "$tag" "implementer 1 noodlebot:implementer"
	s23okw "$tag" "S48-AC-3: role harness is waiting after the snapshot" 10 s36o_alive "$tag" 2
	s23ok "$tag" "S48-AC-3: snapshot is complete" test -f "$request/snapshot/complete"
	[ -f "$request/snapshot/complete" ] || return

	(cd "$wt" && NOODLEBOT_STATE="$(s33unit "$tag")" python3 -I "$S23/$tag/nb/scheduler/roles.py" \
		note --id 1 --path "$note" <"$tmp/expected-note") >"$tmp/note.out" 2>"$tmp/note.err"
	note_rc=$?
	s23ok "$tag" "S48-AC-3: orchestrator can write its note during the request (exit $note_rc)" test "$note_rc" = 0

	s36o_late "$tag"
	s23ok "$tag" "S48-AC-3: role wrote the forbidden file" wait_file 3 "$wt/x.test.sh"
	s23ok "$tag" "S48-AC-3: kill only the role runner before its check" s36o_kill_rs "$tag" 1
	s23ok "$tag" "S48-AC-3: loop finalized the request" wait_file 12 "$request/result.json"
	s23ok "$tag" "S48-AC-3: runner left no session.rc" s36k_norc "$tag" 1
	s23ok "$tag" "S48-AC-3: loop records a role violation and an empty report" \
		s36end_result_ok "$tag" 1 cat-alpha "$S36E_IMPLEMENTER_REASON"
	s23ok "$tag" "S48-AC-3: no report file is published" s36end_noreport "$tag" 1
	s23ok "$tag" "S48-AC-3: restoration removes the forbidden file" test ! -e "$wt/x.test.sh"
	s23ok "$tag" "S48-AC-3: restoration preserves HEAD" test "$(git -C "$wt" rev-parse HEAD)" = "$base"
	s23ok "$tag" "S48-AC-3: restoration retains the exact orchestrator note" cmp -s "$tmp/expected-note" "$wt/$note"
}

exercise_fallback
s23release "$tag"
s23stop "$loop_pid"
loop_end
