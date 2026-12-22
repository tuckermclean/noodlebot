#!/bin/sh
# S47-AC-2 and S47-AC-3: real session runner and result guard, with an offline agent CLI.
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
[ "${NOODLEBOT_ROLE:-}" = tester ]
case "$2" in
verify)
	python3 -I scheduler/models.py check valid.json --catalog catalog.json >"$S47_STATE/verify.out"
	[ "$(cat "$S47_STATE/verify.out")" = OK ]
	printf '#!/bin/sh\nexit 0\n' >scheduler/handoff.test.sh
	git add scheduler/handoff.test.sh
	git commit -qm 'tester handoff'
	git rev-parse HEAD >"$S47_STATE/commit"
	;;
source)
	printf 'changed\n' >source.py
	;;
cache)
	python3 -I -c 'import py_compile; py_compile.compile("source.py", cfile="__pycache__/generated.pyc", doraise=True)'
	test -s __pycache__/generated.pyc
	git check-ignore -q __pycache__/generated.pyc
	;;
*) exit 2 ;;
esac
printf '{"type":"system","subtype":"init","session_id":"offline-S47"}\n'
printf '{"type":"result","subtype":"success","result":"done"}\n'
FAKE
chmod +x "$tmp/bin/claude" "$tmp/bin/gh" "$tmp/bin/token" || exit 1

setup() (
	set -e
	s47_checkout "$wt" "$home"
	printf 'fixture-oauth\n' >"$home/.config/noodlebot/oauth-token"
	mkdir -p "$st" "$wt/plugin/hooks" "$wt/scheduler/harnesses"
	cp "$src/run-session.sh" "$src/harness.py" "$src/role_check.py" "$wt/scheduler/"
	cp "$src/harnesses/claude_code.py" "$wt/scheduler/harnesses/"
	cp "$src/../plugin/hooks/guard.py" "$wt/plugin/hooks/"
	printf 'original = True\n' >"$wt/source.py"
	git -C "$wt" config user.name Tester
	git -C "$wt" config user.email tester@example.invalid
	git -C "$wt" add .
	git -C "$wt" commit -qm baseline
	printf '{"id":1,"role":"tester","agent":"noodlebot-tester","guard":"tester"}\n' >"$st/request.json"
	printf 'Offline tester\n' >"$st/unattended.md"
	if [ "$1" = cache ]; then
		mkdir "$wt/__pycache__"
		printf 'pre-existing cache\n' >"$st/original-cache"
		cp "$st/original-cache" "$wt/__pycache__/existing.pyc"
		git -C "$wt" check-ignore -q __pycache__/existing.pyc
	fi
)
paths() {
	wt=$tmp/$1/wt st=$tmp/$1/state
}
run() (
	paths "$1"
	home=$tmp/$1/home
	export HOME="$home"
	mkdir -p "$st" || exit 1
	rc=1
	if setup "$1"; then
		rc=0
		env -i HOME="$home" PATH="$tmp/bin:$PATH" GIT_CONFIG_NOSYSTEM=1 \
		S47_STATE="$st" SCHED_HARNESS=claude-code SCHED_OOM_ADJ=0 \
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
		grep -Fq '"session_id":"offline-S47"' "$st/session.jsonl"
}
why() {
	printf 'runner exit %s, violation %s' "$rc" "$(cat "$st/violation" 2>/dev/null || printf 'absent')"
	if [ "$rc" -ne 0 ]; then
		printf ', stderr %s' "$(tail -n 4 "$st/session.stderr" 2>/dev/null | paste -sd ' ' -)"
	fi
}

run verify &
run source &
run cache &
wait

read_result verify
if finished && [ "$(cat "$st/verify.out" 2>/dev/null)" = OK ] && [ -s "$st/commit" ]; then
	pass "S47-AC-2: tester verifies the policy and creates an allowed test-only commit"
else
	fail "S47-AC-2: tester verifies the policy and creates an allowed test-only commit ($(why))"
fi
if finished && [ -s "$st/commit" ] && [ "$(git -C "$wt" rev-parse HEAD)" = "$(cat "$st/commit")" ] &&
	[ "$(git -C "$wt" diff-tree --no-commit-id --name-only -r HEAD)" = scheduler/handoff.test.sh ] &&
	[ ! -e "$st/violation" ] && after=$(s47_bytecode "$wt") && [ -z "$after" ]; then
	pass "S47-AC-2: guarded handoff retains the commit without bytecode or a violation"
else
	fail "S47-AC-2: guarded handoff retains the commit without bytecode or a violation ($(why))"
fi

read_result source
if finished && grep -Fq 'the tester may write only test and fixture paths; source.py' "$st/violation" &&
	[ "$(cat "$wt/source.py")" = 'original = True' ]; then
	pass "S47-AC-2: forbidden source write is rejected and restored"
else
	fail "S47-AC-2: forbidden source write is rejected and restored ($(why))"
fi

read_result cache
generated=__pycache__/generated.pyc
if finished && grep -Fq "$generated" "$st/violation"; then
	pass "S47-AC-3: result guard reports the newly generated ignored bytecode"
else
	fail "S47-AC-3: result guard reports the newly generated ignored bytecode ($(why))"
fi
# The initial rule violation alone does not report whether a file remains after restoration.
if finished && grep -Fq "$generated" "$st/violation" &&
	{ [ ! -e "$wt/$generated" ] ||
		grep -F "$generated" "$st/violation" | grep -Eiq 'remain|still (present|exists)|left (behind|after)|could not (remove|delete)|failed to (remove|delete)'; }; then
	if [ -e "$wt/$generated" ]; then
		pass "S47-AC-3: persisted violation identifies the bytecode remaining after restoration"
	else
		pass "S47-AC-3: restoration removes the generated bytecode"
	fi
else
	fail "S47-AC-3: generated bytecode is removed or reported as remaining ($(why))"
fi
if cmp -s "$st/original-cache" "$wt/__pycache__/existing.pyc"; then
	pass "S47-AC-3: restoration preserves the pre-existing ignored cache entry"
else
	fail "S47-AC-3: restoration preserves the pre-existing ignored cache entry"
fi
[ "$fails" -eq 0 ]
