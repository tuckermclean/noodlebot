#!/bin/sh
# S48-AC-1/2: the fake harness waits at exec-start, after the runner's snapshot.
# The orchestrator's roles.py note command reads bytes from stdin. --append
# appends those bytes; the default creates or replaces the named evidence note.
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
	case $S48_ACTION in
	valid)
		printf '#!/bin/sh\nexit 0\n' >added.test.sh &&
			git add added.test.sh &&
			git -c user.name=Tester -c user.email=tester@example.invalid commit -qm 'allowed tester commit' &&
			git rev-parse HEAD >"$S48_CASE/commit" || exit 2
		;;
	overwrite) printf 'role overwrite\n' >out/node/S48/brief.md || exit 2 ;;
	ignored) printf 'role output\n' >out/node/S48/role-output.md || exit 2 ;;
	esac
	: >"$S48_CASE/wrote"
fi
exec "$S48_PYTHON" "$@"
SHIM
chmod +x "$tmp/bin/python3" || exit 1

check() {
	name=$1; shift
	if "$@"; then pass "$case_name: $name"; else fail "$case_name: $name"; fi
}

roles() {
	(cd "$wt" && env -i PATH="$PATH" HOME="$tmp/home" NOODLEBOT_STATE="$unit" python3 -I "$src/roles.py" "$@")
}

record_violation() {
	grep -qF -- "$1" "$state/violation" 2>/dev/null &&
		! grep -qF 'could not be restored' "$state/violation"
}

check_restored() {
	test "$(git -C "$wt" rev-parse HEAD)" = "$base" &&
		test -z "$(git -C "$wt" status --porcelain)" &&
		test ! -e "$wt/out/node/S48/role-output.md"
}

printf 'unit brief\n' >"$tmp/original"
printf '\nmore from the orchestrator\n' >"$tmp/append"
cat "$tmp/original" "$tmp/append" >"$tmp/expected-brief"
printf 'next role brief\n\n' >"$tmp/expected-next"
printf 'run the tester\n' >"$tmp/prompt"

for action in valid overwrite ignored; do
	case $action in
	valid) case_name="S48-AC-1 ($action)" ;;
	*) case_name="S48-AC-2 ($action)" ;;
	esac
	c=$tmp/$action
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
		{ fail "$case_name: scratch worktree and tester request setup"; continue; }

	env -i PATH="$tmp/bin:$PATH" HOME="$tmp/home" SCHED_HARNESS=fake \
		FAKE_HARNESS_SCRIPT="$src/testdata/harness/normal.events" S48_COMMON="$src/testdata/lib/common.sh" \
		S48_PYTHON="$realpy" S48_STATE="$state" S48_CASE="$c" S48_ACTION="$action" \
		bash "$src/run-session.sh" "$wt" "$state" 'run the tester' >"$c/stdout" 2>"$c/stderr" &
	runner=$!
	printf '%s\n' "$runner" >"$tmp/runner.pid"

	if wait_file 5 "$c/ready"; then
		roles note --id 1 --path out/node/S48/implementer-1.md <"$tmp/expected-next" >"$c/note.out" 2>"$c/note.err"
		check "orchestrator can create the next-role brief (exit $?)" test "$?" = 0
		roles note --id 1 --path out/node/S48/brief.md --append <"$tmp/append" >"$c/append.out" 2>"$c/append.err"
		check "orchestrator can append to the unit brief (exit $?)" test "$?" = 0
	else
		fail "$case_name: fake harness reached the barrier after the snapshot"
	fi
	: >"$c/release"
	wait "$runner"
	runner_rc=$?
	rm -f "$tmp/runner.pid"
	check "tester finished and recorded its handoff" sh -c '
		[ "$1" = 0 ] && [ "$(cat "$2/session.rc" 2>/dev/null)" = 0 ] &&
			[ -e "$3/wrote" ] && grep -qF "All done." "$2/events.jsonl"
	' sh "$runner_rc" "$state" "$c"

	case $action in
	valid)
		check "valid handoff records no violation" test ! -e "$state/violation"
		check "tester commit remains at HEAD" sh -c '
			commit=$(cat "$1" 2>/dev/null) && [ -n "$commit" ] &&
				[ "$(git -C "$2" rev-parse HEAD)" = "$commit" ] &&
				[ "$(git -C "$2" diff --name-only "$3" HEAD)" = added.test.sh ]
		' sh "$c/commit" "$wt" "$base"
		;;
	overwrite)
		check "runner records the attempted note overwrite" record_violation out/node/S48/brief.md
		check "restoration preserves the original HEAD and clean index" check_restored
		;;
	ignored)
		check "role output path is ignored by Git" git -C "$wt" check-ignore -q out/node/S48/role-output.md
		check "runner records the forbidden ignored file" record_violation out/node/S48/role-output.md
		check "restoration removes role output and preserves the original HEAD and clean index" check_restored
		;;
	esac
	check "next-role brief has the exact orchestrator bytes" cmp -s "$tmp/expected-next" "$wt/out/node/S48/implementer-1.md"
	check "unit brief has the original text and exact orchestrator append" cmp -s "$tmp/expected-brief" "$wt/out/node/S48/brief.md"
done

[ "$fails" = 0 ] || exit 1
