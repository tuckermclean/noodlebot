#!/bin/sh
# S64-AC-3: a role's verification through run-in-copy.py under the real session runner and result check.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
. "$src/testdata/lib/models-s47.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT

export GIT_CONFIG_NOSYSTEM=1
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_CONFIG_COUNT GIT_CONFIG_GLOBAL
mkdir -p "$tmp/bin" || exit 1
printf '#!/bin/sh\nexit 99\n' >"$tmp/bin/gh"
cp "$tmp/bin/gh" "$tmp/bin/token" || exit 1
cat >"$tmp/bin/claude" <<'FAKE'
#!/bin/sh
set -eu
[ "${NOODLEBOT_ROLE:-}" = implementer ]
import='import sys; sys.path.insert(0, "scheduler/testdata/forge"); import world; print("imported", world.NOW); sys.exit(int(sys.argv[1]))'
printf 'changed\n' >source.py
git commit -qm 'implementer change' source.py
git rev-parse HEAD >"$S64_STATE/commit"
case "$S64_CASE" in
pass-* | fail-*)
	status=0
	case "$S64_CASE" in fail-*) status=3 ;; esac
	rc=0
	python3 -I -B "$S64_HELPER" -- python3 -I -c "$import" "$status" >"$S64_STATE/command.out" 2>"$S64_STATE/command.err" || rc=$?
	echo "$rc" >"$S64_STATE/command.rc"
	;;
direct) python3 -I -c "$import" 0 >"$S64_STATE/command.out" ;;
delete-cache) rm "$S64_CACHE" ;;
write-fixture) printf 'new\n' >scheduler/testdata/forge/fixture/s64-new.json ;;
delete-fixture) rm scheduler/testdata/forge/fixture/s64-tracked.json ;;
*) exit 2 ;;
esac
printf '{"type":"system","subtype":"init","session_id":"offline-S64"}\n'
printf '{"type":"result","subtype":"success","result":"done"}\n'
FAKE
chmod +x "$tmp/bin/claude" "$tmp/bin/gh" "$tmp/bin/token" || exit 1

tag=$(python3 -I -B -c 'import sys; print(sys.implementation.cache_tag)') || exit 1
cache=scheduler/testdata/forge/__pycache__/world.$tag.pyc

paths() {
	wt=$tmp/$1/wt st=$tmp/$1/state home=$tmp/$1/home
}
setup() (
	set -e
	s47_checkout "$wt" "$home"
	printf 'fixture-oauth\n' >"$home/.config/noodlebot/oauth-token"
	mkdir -p "$st" "$wt/plugin/hooks" "$wt/.noodlebot" "$wt/scheduler/harnesses" "$wt/scheduler/testdata/forge/fixture"
	cp "$src/run-session.sh" "$src/harness.py" "$src/role_check.py" "$wt/scheduler/"
	cp "$src/harnesses/claude_code.py" "$wt/scheduler/harnesses/"
	cp "$src/../plugin/hooks/guard.py" "$wt/plugin/hooks/"
	cp "$src/../.noodlebot/roles.yaml" "$wt/.noodlebot/"
	cp "$src/testdata/forge/world.py" "$wt/scheduler/testdata/forge/"
	printf '{}\n' >"$wt/scheduler/testdata/forge/fixture/s64-tracked.json"
	printf 'original = True\n' >"$wt/source.py"
	git -C "$wt" config user.name Implementer
	git -C "$wt" config user.email implementer@example.invalid
	git -C "$wt" add .
	git -C "$wt" commit -qm baseline
	git -C "$wt" rev-parse HEAD >"$st/base"
	printf '{"id":1,"role":"implementer","agent":"noodlebot-implementer","guard":"implementer"}\n' >"$st/request.json"
	printf 'Offline implementer\n' >"$st/unattended.md"
	case "$1" in
	*-cache | delete-cache)
		mkdir -p "$wt/${cache%/*}"
		printf 'pre-existing cache\n' >"$st/original-cache"
		cp "$st/original-cache" "$wt/$cache"
		touch -d '2020-01-01 00:00:00' "$wt/$cache"
		git -C "$wt" check-ignore -q "$cache"
		stat -c %y "$wt/$cache" >"$st/original-time"
		;;
	esac
)
run() (
	paths "$1"
	export HOME="$home"
	mkdir -p "$st" || exit 1
	rc=1
	if setup "$1"; then
		rc=0
		env -i HOME="$home" PATH="$tmp/bin:$PATH" GIT_CONFIG_NOSYSTEM=1 \
		S64_STATE="$st" S64_CASE="$1" S64_CACHE="$cache" S64_HELPER="$src/../plugin/skills/node/run-in-copy.py" \
		SCHED_HARNESS=claude-code SCHED_OOM_ADJ=0 \
		timeout -k 1 20 bash "$wt/scheduler/run-session.sh" "$wt" "$st" "$1" \
		>"$st/session.jsonl" 2>"$st/session.stderr" </dev/null || rc=$?
	fi
	printf '%s\n' "$rc" >"$st/exit"
)
read_result() {
	paths "$1"
	rc=$(cat "$st/exit" 2>/dev/null) || rc=1
}
finished() {
	[ "$rc" -eq 0 ] && [ "$(cat "$st/session.rc" 2>/dev/null)" = 0 ] &&
		grep -Fq '"session_id":"offline-S64"' "$st/session.jsonl"
}
why() {
	printf 'runner exit %s, command exit %s, violation %s' "$rc" "$(cat "$st/command.rc" 2>/dev/null || printf 'absent')" \
		"$(cat "$st/violation" 2>/dev/null || printf 'absent')"
}

cases="pass-nocache fail-nocache pass-cache fail-cache direct delete-cache write-fixture delete-fixture"
for c in $cases; do run "$c" & done
wait

for c in pass-nocache:0 fail-nocache:3 pass-cache:0 fail-cache:3; do
	status=${c#*:} c=${c%:*}
	read_result "$c"
	if finished && [ "$(cat "$st/command.rc" 2>/dev/null)" = "$status" ] &&
		grep -q '^imported ' "$st/command.out" && [ ! -e "$st/violation" ] &&
		[ "$(cat "$wt/source.py")" = changed ] &&
		[ "$(git -C "$wt" rev-parse HEAD)" = "$(cat "$st/commit")" ]; then
		pass "S64-AC-3: $c: the copied import keeps the allowed change with no violation"
	else
		fail "S64-AC-3: $c: the copied import keeps the allowed change with no violation ($(why))"
	fi
	case $c in
	*-nocache)
		if [ -s "$st/command.out" ] && after=$(s47_bytecode "$wt") && [ -z "$after" ]; then
			pass "S64-AC-3: $c: no cache appears in the worktree"
		else
			fail "S64-AC-3: $c: no cache appears in the worktree ($(why))"
		fi
		;;
	*)
		if [ -s "$st/command.out" ] && cmp -s "$st/original-cache" "$wt/$cache" &&
			[ "$(stat -c %y "$wt/$cache")" = "$(cat "$st/original-time")" ]; then
			pass "S64-AC-3: $c: the pre-existing cache keeps its bytes and time"
		else
			fail "S64-AC-3: $c: the pre-existing cache keeps its bytes and time ($(why))"
		fi
		;;
	esac
done

for c in "direct:$cache" "delete-cache:$cache" write-fixture:scheduler/testdata/forge/fixture/s64-new.json \
	delete-fixture:scheduler/testdata/forge/fixture/s64-tracked.json; do
	path=${c#*:} c=${c%%:*}
	read_result "$c"
	if finished && grep -Fq "$path" "$st/violation" &&
		[ "$(git -C "$wt" rev-parse HEAD)" = "$(cat "$st/base")" ] &&
		[ "$(cat "$wt/source.py")" = 'original = True' ] &&
		git -C "$wt" diff --quiet HEAD && [ ! -e "$wt/scheduler/testdata/forge/fixture/s64-new.json" ]; then
		pass "S64-AC-3: control $c is rejected naming $path, restored, with the failed result kept"
	else
		fail "S64-AC-3: control $c is rejected naming $path, restored, with the failed result kept ($(why))"
	fi
done
[ "$fails" -eq 0 ]
