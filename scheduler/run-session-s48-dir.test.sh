#!/bin/sh
# S48-AC-2: a tester puts an empty directory where a snapshot-backed note stood,
# and where a newly staged note will be published. The runner records the
# violation, restores, and publishes the orchestrator's exact bytes. The fake
# harness waits at exec-start, after the runner's snapshot.
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
. "$src/testdata/lib/kill-own.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'kill_own "$tmp" "$tmp/runner.pid"; rm -rf "$tmp"' EXIT
realpy=$(command -v python3) || exit 1
mkdir -p "$tmp/bin" "$tmp/home" || exit 1

cat >"$tmp/bin/python3" <<'SHIM'
#!/bin/sh
if [ "${3:-}" = exec-start ]; then
	. "$S48_COMMON"
	test -f "$S48_STATE/snapshot/complete" || exit 2
	: >"$S48_CASE/ready"
	wait_file 6 "$S48_CASE/release" || exit 2
	rm out/node/S48/brief.md && mkdir out/node/S48/brief.md &&
		mkdir -p out/node/S48/implementer-1.md/empty || exit 2
	: >"$S48_CASE/wrote"
fi
exec "$S48_PYTHON" "$@"
SHIM
chmod +x "$tmp/bin/python3" || exit 1

check() {
	name=$1; shift
	if "$@"; then pass "S48-AC-2 (directory): $name"; else fail "S48-AC-2 (directory): $name"; fi
}

roles() {
	(cd "$wt" && env -i PATH="$PATH" HOME="$tmp/home" NOODLEBOT_STATE="$unit" python3 -I "$src/roles.py" "$@")
}

record_violation() {
	grep -qF -- "$1" "$state/violation" 2>/dev/null &&
		! grep -qF 'could not be restored' "$state/violation"
}

regular() { [ -f "$1" ] && [ ! -L "$1" ] && cmp -s "$2" "$1"; }

printf 'unit brief\n' >"$tmp/original"
printf '\nmore from the orchestrator\n' >"$tmp/append"
cat "$tmp/original" "$tmp/append" >"$tmp/expected-brief"
printf 'next role brief\n\n' >"$tmp/expected-next"
printf 'run the tester\n' >"$tmp/prompt"

c=$tmp/dir
wt=$c/wt unit=$c/unit state=$c/unit/roles/1
mkdir -p "$wt/out/node/S48" "$unit" &&
	git init -q -b main "$wt" &&
	printf '/out/\n' >"$wt/.gitignore" &&
	cp "$tmp/original" "$wt/out/node/S48/brief.md" &&
	git -C "$wt" add .gitignore &&
	git -C "$wt" -c user.name=t -c user.email=t@t commit -qm base &&
	base=$(git -C "$wt" rev-parse HEAD) &&
	roles start --role tester --rung 1 --agent noodlebot-tester --prompt-file "$tmp/prompt" >"$c/id" &&
	test "$(cat "$c/id")" = 1 &&
	printf '{"name":"fake","pool":"p","model":"fake-id","effort":"high","rung":1,"tier":"t","harness":"claude"}\n' >"$state/route.json" ||
	{ fail "S48-AC-2 (directory): scratch worktree and tester request setup"; exit 1; }

env -i PATH="$tmp/bin:$PATH" HOME="$tmp/home" SCHED_HARNESS=fake \
	FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" S48_COMMON="$src/testdata/lib/common.sh" \
	S48_PYTHON="$realpy" S48_STATE="$state" S48_CASE="$c" \
	bash "$src/run-session.sh" "$wt" "$state" 'run the tester' >"$c/stdout" 2>"$c/stderr" &
runner=$!
printf '%s\n' "$runner" >"$tmp/runner.pid"

if wait_file 5 "$c/ready"; then
	roles note --id 1 --path out/node/S48/implementer-1.md <"$tmp/expected-next" >"$c/note.out" 2>"$c/note.err"
	check "orchestrator can create the next-role brief (exit $?)" test "$?" = 0
	roles note --id 1 --path out/node/S48/brief.md --append <"$tmp/append" >"$c/append.out" 2>"$c/append.err"
	check "orchestrator can append to the unit brief (exit $?)" test "$?" = 0
else
	fail "S48-AC-2 (directory): fake harness reached the barrier after the snapshot"
fi
: >"$c/release"
# bounded: a handoff that never ends is a FAIL line, not a hang
if wait_until 10 sh -c '! kill -0 "$1" 2>/dev/null || grep -q "^State:.Z" "/proc/$1/status"' sh "$runner"; then
	pass "S48-AC-2 (directory): the runner ended"
else
	fail "S48-AC-2 (directory): the runner ended"
	kill_own "$tmp" "$tmp/runner.pid"
fi
wait "$runner"
runner_rc=$?
rm -f "$tmp/runner.pid"
check "the runner handed off (exit $runner_rc)" test "$runner_rc" = 0
check "the tester replaced both note paths" test -e "$c/wrote"
check "violation names the unit brief and restoration succeeded" record_violation out/node/S48/brief.md
check "HEAD is the original" test "$(git -C "$wt" rev-parse HEAD)" = "$base"
check "status is clean" test -z "$(git -C "$wt" status --porcelain)"
check "unit brief is a regular file with the original text and exact append" \
	regular "$wt/out/node/S48/brief.md" "$tmp/expected-brief"
check "next-role brief is a regular file with the exact orchestrator bytes" \
	regular "$wt/out/node/S48/implementer-1.md" "$tmp/expected-next"

# S48-AC-2, slice 2 review findings 1-3: an unreadable empty directory, a
# folder holding a FIFO or a socket, and a FIFO at a new note's parent.
trap 'kill_own "$tmp" "$tmp/runner.pid"; chmod -R u+rwx "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
mkdir "$tmp/bin2" || exit 1
cat >"$tmp/bin2/python3" <<'SHIM'
#!/bin/sh
if [ "${3:-}" = exec-start ]; then
	. "$S48_COMMON"
	test -f "$S48_STATE/snapshot/complete" || exit 2
	: >"$S48_CASE/ready"
	wait_file 6 "$S48_CASE/release" || exit 2
	n=out/node/S48/brief.md
	case $S48_KIND in
	mode000) rm "$n" && mkdir -m 000 "$n" || exit 2 ;;
	fifo) rm "$n" && mkdir "$n" && mkfifo "$n/pipe" || exit 2 ;;
	socket) rm "$n" && mkdir "$n" && "$S48_PYTHON" -I -c 'import socket, sys
socket.socket(socket.AF_UNIX).bind(sys.argv[1])' "$n/sock" || exit 2 ;;
	parent) mkfifo out/node/S48/sub || exit 2 ;;
	esac
	: >"$S48_CASE/wrote"
fi
exec "$S48_PYTHON" "$@"
SHIM
chmod +x "$tmp/bin2/python3" || exit 1

# hand_off <kind> <label> <new note path>: one request whose tester does <kind>
hand_off() {
	kind=$1 label=$2 new=$3
	c=$tmp/$kind
	wt=$c/wt unit=$c/unit state=$c/unit/roles/1
	mkdir -p "$wt/out/node/S48" "$unit" &&
		git init -q -b main "$wt" &&
		printf '/out/\n' >"$wt/.gitignore" &&
		cp "$tmp/original" "$wt/out/node/S48/brief.md" &&
		git -C "$wt" add .gitignore &&
		git -C "$wt" -c user.name=t -c user.email=t@t commit -qm base &&
		base=$(git -C "$wt" rev-parse HEAD) &&
		roles start --role tester --rung 1 --agent noodlebot-tester --prompt-file "$tmp/prompt" >"$c/id" &&
		printf '{"name":"fake","pool":"p","model":"fake-id","effort":"high","rung":1,"tier":"t","harness":"claude"}\n' >"$state/route.json" ||
		{ fail "S48-AC-2 ($label): setup"; return 1; }
	setsid env -i PATH="$tmp/bin2:$PATH" HOME="$tmp/home" SCHED_HARNESS=fake \
		FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" S48_COMMON="$src/testdata/lib/common.sh" \
		S48_PYTHON="$realpy" S48_STATE="$state" S48_CASE="$c" S48_KIND="$kind" \
		bash "$src/run-session.sh" "$wt" "$state" 'run the tester' >"$c/stdout" 2>"$c/stderr" &
	runner=$!
	printf '%s\n' "$runner" >"$tmp/runner.pid"
	if wait_file 5 "$c/ready"; then
		roles note --id 1 --path "$new" <"$tmp/expected-next" >"$c/note.out" 2>"$c/note.err" &&
			roles note --id 1 --path out/node/S48/brief.md --append <"$tmp/append" >"$c/append.out" 2>"$c/append.err" ||
			fail "S48-AC-2 ($label): the orchestrator's notes are staged"
	else
		fail "S48-AC-2 ($label): fake harness reached the barrier after the snapshot"
	fi
	: >"$c/release"
	if wait_until 6 sh -c '! kill -0 "$1" 2>/dev/null || grep -q "^State:.Z" "/proc/$1/status"' sh "$runner"; then
		pass "S48-AC-2 ($label): the runner ended"
	else
		fail "S48-AC-2 ($label): the runner ended"
		kill_own "$tmp" "$tmp/runner.pid"
	fi
	wait "$runner"
	rm -f "$tmp/runner.pid"
	if test -e "$c/wrote"; then pass "S48-AC-2 ($label): the tester made its change"; else fail "S48-AC-2 ($label): the tester made its change"; fi
}

expect() {
	name=$1; shift
	if "$@"; then pass "S48-AC-2 ($label): $name"; else fail "S48-AC-2 ($label): $name"; fi
}

violated() { test -s "$state/violation"; }

for spec in "mode000:unreadable empty directory" "fifo:folder holding a FIFO" "socket:folder holding a socket"; do
	hand_off "${spec%%:*}" "${spec#*:}" out/node/S48/implementer-1.md || continue
	expect "a violation is recorded" violated
	expect "unit brief is a regular file with the original text and exact append" \
		regular "$wt/out/node/S48/brief.md" "$tmp/expected-brief"
	expect "next-role brief is a regular file with the exact orchestrator bytes" \
		regular "$wt/out/node/S48/implementer-1.md" "$tmp/expected-next"
done

if hand_off parent "FIFO at a new note's parent" out/node/S48/sub/next.md; then
	expect "the new note is published with the exact orchestrator bytes" \
		regular "$wt/out/node/S48/sub/next.md" "$tmp/expected-next"
	expect "unit brief is a regular file with the original text and exact append" \
		regular "$wt/out/node/S48/brief.md" "$tmp/expected-brief"
fi

[ "$fails" = 0 ] || exit 1
