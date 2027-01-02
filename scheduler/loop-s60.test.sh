#!/bin/sh
# S60-AC-3. Only the loop can do this handoff. The tester's process group
# outlives its runner and the next request is already in the queue.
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

tag=handoff
s36new "$tag" ""
s32policy "$tag"  # all three calls use the offline Claude pool
s23profile "$tag" poolalpha AUTH=oauth MAX_SESSIONS=4
rec=$S23/$tag/rec
tester=$(s33rdir "$tag" 1)
review=$(s33rdir "$tag" 2)
printf 'brief before the role\n' >"$rec/base"
printf '\nline two\r\n\nno final newline' >"$rec/append"
cat "$rec/base" "$rec/append" >"$rec/expected"
printf 'original evidence\n\n' >"$rec/original"

cat >"$S23/bin/claude" <<'SH'
#!/bin/sh
set -eu
. "$S60_COMMON"
r=$S23_REC
notes=out/node/A01
printf '{"type":"system","subtype":"init","session_id":"s60-%s"}\n' "$$"
case ${NOODLEBOT_ROLE:-} in
tester)
	: >"$r/tester"
	wait_file 30 "$r/staged"
	printf 'forbidden\n' >"$notes/unwanted.log"
	printf 'overwrite\n' >"$notes/evidence.md"
	: >"$r/wrote" ;;
reviewer)
	cp "$notes/brief.md" "$r/seen-brief"
	cp "$notes/evidence.md" "$r/seen-evidence"
	if [ -e "$notes/unwanted.log" ]; then : >"$r/seen-log"; fi
	: >"$r/reviewer" ;;
'')
	pwd -P >"$r/wt"
	mkdir -p "$notes"
	printf '/out/\n' >>"$(git rev-parse --git-path info/exclude)"
	cp "$r/base" "$notes/brief.md"
	cp "$r/original" "$notes/evidence.md"
	id=$($NOODLEBOT_ROLES start --role tester --rung 1 --agent noodlebot:tester --prompt-file "$r/base")
	wait_file 45 "$r/tester"
	$NOODLEBOT_ROLES note --id "$id" --path "$notes/brief.md" --append <"$r/append"
	: >"$r/staged"
	wait_file 10 "$r/wrote"
	$NOODLEBOT_ROLES start --role final_reviewer --rung 1 --agent noodlebot:reviewer --prompt-file "$r/base" >"$r/id" ;;
*) exit 2 ;;
esac
wait_file 90 "$r/release"
printf '{"type":"result","subtype":"success","is_error":false,"result":"done"}\n'
SH
chmod +x "$S23/bin/claude"

check() { local label=$1; shift; s23ok "$tag" "S60-AC-3 $label" "$@"; }
# On an early start wait for the actual read, so a race with SIGKILL cannot
# accidentally give the reviewer the right bytes.
served() { grep -qsE '^waiting: .+' "$review/status" || [ -e "$rec/reviewer" ]; }
initial_snapshot() {
	python3 -I - "$review/snapshot" "$rec" <<'PY'
import base64, json, pathlib, sys
snap, rec = map(pathlib.Path, sys.argv[1:])
try:
    data = json.loads((snap / "record.json").read_bytes())
    def note(name):
        return base64.b64decode(data["ignored_notes"]["out/node/A01/" + name][0])
    ok = ((snap / "complete").exists() and "out/node/A01/unwanted.log" not in data["ignored"]
          and note("brief.md") == (rec / "expected").read_bytes()
          and note("evidence.md") == (rec / "original").read_bytes())
except (OSError, ValueError, KeyError, IndexError, TypeError):
    ok = False
sys.exit(0 if ok else 1)
PY
}

exercise() {
	# Give each event its own deadline, including a cold start of the loop.
	wait_file 35 "$rec/wt" || { s23fail "$tag" "S60-AC-3 orchestrator did not start"; return; }
	wait_file 35 "$rec/tester" || { s23fail "$tag" "S60-AC-3 tester did not start"; return; }
	wait_file 15 "$rec/wrote" || { s23fail "$tag" "S60-AC-3 tester did not write after staged append"; return; }
	wait_until 30 served || { s23fail "$tag" "S60-AC-3 review request was not served"; return; }
	local wt notes
	wt=$(cat "$rec/wt") && [ -d "$wt" ] || { fail "S60-AC-3 missing node worktree"; return; }
	notes=$wt/out/node/A01
	check "tester is held after its snapshot" test -f "$tester/snapshot/complete"
	check "append is staged" test -f "$rec/staged"
	check "brief still has its pre-role bytes" cmp -s "$rec/base" "$notes/brief.md"
	check "tester overwrote a different note" grep -qx overwrite "$notes/evidence.md"
	check "tester created the ignored file" grep -qx forbidden "$notes/unwanted.log"
	check "git ignores that file" git -C "$wt" check-ignore -q out/node/A01/unwanted.log
	check "second request is waiting before fallback" grep -qE '^waiting: .+' "$review/status"
	check "no early review snapshot" test ! -e "$review/snapshot"
	check "interrupt only the tester runner" s36o_kill_rs "$tag" 1
	check "loop completed the handoff" wait_file 25 "$tester/result.json"
	check "runner did not finish its own check" s36k_norc "$tag" 1
	check "fallback rejected the tester with an empty report" s36end_result_ok "$tag" 1 cat-alpha 'the tester may write only'
	check "no report published" s36end_noreport "$tag" 1
	check "violation identifies a forbidden write" grep -qE 'out/node/A01/(evidence.md|unwanted.log)' "$tester/violation"
	check "removed ignored output" test ! -e "$notes/unwanted.log"
	check "restored the overwritten note" cmp -s "$rec/original" "$notes/evidence.md"
	check "published the exact append" cmp -s "$rec/expected" "$notes/brief.md"
	check "reviewer started" wait_file 25 "$rec/reviewer"
	check "review snapshot contains only the restored and published bytes" initial_snapshot
	check "reviewer reads the original note" cmp -s "$rec/original" "$rec/seen-evidence"
	check "reviewer reads the exact append" cmp -s "$rec/expected" "$rec/seen-brief"
	check "reviewer sees no forbidden file" test ! -e "$rec/seen-log"
}

s36end_loop "$tag" S60_COMMON="$src/testdata/lib/common.sh"
exercise
s23release "$tag"
s23stop "$s23pid"
loop_end
