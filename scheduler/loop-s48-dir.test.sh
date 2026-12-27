#!/bin/sh
# S48-AC-3: the loop's fallback restores a snapshot-backed note that the role
# replaced with an empty directory. The runner is killed before its own check.
# The role is the read-only reviewer, so the replacement alone is the violation.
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

tag=dirnote
s36new "$tag" ""
s36end_loop "$tag"
loop_pid=$s23pid
request=$(s33rdir "$tag" 1)
note=out/node/A01/brief.md
printf 'unit brief\n' >"$tmp/original"
printf '\nmore from the orchestrator\n' >"$tmp/append"
cat "$tmp/original" "$tmp/append" >"$tmp/expected-note"

exercise_fallback_dir() {
	s23okw "$tag" "S48-AC-3 (directory): node session is ready" 12 s36end_ready "$tag"
	wt=$(s36end_wt "$tag")
	[ -d "$wt" ] || return
	base=$(git -C "$wt" rev-parse HEAD)
	exclude=$(cd "$wt" && git rev-parse --git-path info/exclude)
	case $exclude in /*) ;; *) exclude=$wt/$exclude ;; esac
	mkdir -p "${exclude%/*}" "$wt/${note%/*}" && printf '/out/\n' >>"$exclude" && cp "$tmp/original" "$wt/$note"
	s23ok "$tag" "S48-AC-3 (directory): the note exists and is ignored before the role starts" git -C "$wt" check-ignore -q "$note"
	s33todo "$tag" "final_reviewer 1 noodlebot:reviewer"
	s23okw "$tag" "S48-AC-3 (directory): role harness is waiting after the snapshot" 10 s36o_alive "$tag" 2
	[ -f "$request/snapshot/complete" ] || { s23ok "$tag" "S48-AC-3 (directory): snapshot is complete" false; return; }

	(cd "$wt" && NOODLEBOT_STATE="$(s33unit "$tag")" python3 -I "$S23/$tag/nb/scheduler/roles.py" \
		note --id 1 --path "$note" --append <"$tmp/append") >"$tmp/note.out" 2>"$tmp/note.err"
	note_rc=$?
	s23ok "$tag" "S48-AC-3 (directory): orchestrator can append during the request (exit $note_rc)" test "$note_rc" = 0

	# the role's change: an empty directory where the note stood
	s23ok "$tag" "S48-AC-3 (directory): the note is replaced by an empty directory" \
		sh -c 'rm "$1" && mkdir "$1"' sh "$wt/$note"
	s23ok "$tag" "S48-AC-3 (directory): kill only the role runner before its check" s36o_kill_rs "$tag" 1
	s23ok "$tag" "S48-AC-3 (directory): loop finalized the request" wait_file 8 "$request/result.json"
	s23ok "$tag" "S48-AC-3 (directory): runner left no session.rc" s36k_norc "$tag" 1
	s23ok "$tag" "S48-AC-3 (directory): result is the reviewer's role violation, with an empty report" \
		s36end_result_ok "$tag" 1 cat-alpha "$S36E_REVIEWER_REASON"
	s23ok "$tag" "S48-AC-3 (directory): the violation says nothing about a failed restore" \
		sh -c '[ -s "$1" ] && ! grep -qF "could not be restored" "$1"' sh "$request/violation"
	s23ok "$tag" "S48-AC-3 (directory): no report file is published" s36end_noreport "$tag" 1
	s23ok "$tag" "S48-AC-3 (directory): restoration preserves HEAD" test "$(git -C "$wt" rev-parse HEAD)" = "$base"
	s23ok "$tag" "S48-AC-3 (directory): the note is a regular file" test -f "$wt/$note"
	s23ok "$tag" "S48-AC-3 (directory): the note has the original text and exact append" cmp -s "$tmp/expected-note" "$wt/$note"
}

exercise_fallback_dir
s23release "$tag"
s23stop "$loop_pid"

# S48-AC-3, slice 2 review finding 1: the empty directory has no permissions.
tag=dirmode
s36new "$tag" ""
s36end_loop "$tag"
loop_pid=$s23pid
request=$(s33rdir "$tag" 1)

exercise_fallback_mode000() {
	local label="S48-AC-3 (unreadable empty directory)"
	s23okw "$tag" "$label: node session is ready" 12 s36end_ready "$tag"
	wt=$(s36end_wt "$tag")
	[ -d "$wt" ] || return
	base=$(git -C "$wt" rev-parse HEAD)
	exclude=$(cd "$wt" && git rev-parse --git-path info/exclude)
	case $exclude in /*) ;; *) exclude=$wt/$exclude ;; esac
	mkdir -p "${exclude%/*}" "$wt/${note%/*}" && printf '/out/\n' >>"$exclude" && cp "$tmp/original" "$wt/$note"
	s33todo "$tag" "final_reviewer 1 noodlebot:reviewer"
	s23okw "$tag" "$label: role harness is waiting after the snapshot" 10 s36o_alive "$tag" 2
	[ -f "$request/snapshot/complete" ] || { s23ok "$tag" "$label: snapshot is complete" false; return; }

	(cd "$wt" && NOODLEBOT_STATE="$(s33unit "$tag")" python3 -I "$S23/$tag/nb/scheduler/roles.py" \
		note --id 1 --path "$note" --append <"$tmp/append") >"$tmp/note2.out" 2>"$tmp/note2.err"
	note_rc=$?
	s23ok "$tag" "$label: orchestrator can append during the request (exit $note_rc)" test "$note_rc" = 0

	s23ok "$tag" "$label: the note is replaced by the directory" \
		sh -c 'rm "$1" && mkdir -m 000 "$1"' sh "$wt/$note"
	s23ok "$tag" "$label: kill only the role runner before its check" s36o_kill_rs "$tag" 1
	s23ok "$tag" "$label: loop finalized the request" wait_file 8 "$request/result.json"
	s23ok "$tag" "$label: a violation is recorded" test -s "$request/violation"
	s23ok "$tag" "$label: restoration preserves HEAD" test "$(git -C "$wt" rev-parse HEAD)" = "$base"
	s23ok "$tag" "$label: the note is a regular file" test -f "$wt/$note"
	s23ok "$tag" "$label: the note has the original text and exact append" cmp -s "$tmp/expected-note" "$wt/$note"
}

exercise_fallback_mode000
s23release "$tag"
s23stop "$loop_pid"
# so that the scratch folder can be removed when the directory is still there
[ -n "${wt:-}" ] && [ -d "$wt/$note" ] && chmod 700 "$wt/$note"
loop_end
