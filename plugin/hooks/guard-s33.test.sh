#!/bin/sh
# S33-AC-4: the hook (plugin/hooks/claude_code.py) takes the role from NOODLEBOT_ROLE when the hook input names no role agent,
# and asks guard.py with it; with neither, the session is allowed as before; an agent_type naming a plugin role agent keeps its role.
#   sh plugin/hooks/guard-s33.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
hook="$src/claude_code.py"
tmp=$(mktemp -d "${TMPDIR:-/tmp}/S33-guard.XXXXXX") && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }
root="$tmp/repo"   # a folder with no git and no .noodlebot/roles.yaml: the default test and spec paths
mkdir -p "$root"
# run <agent_type|-> <role|-> <tool> <key> <value> : sets rc and err; the hook input is built by printf (values hold no quote or backslash)
run() {
	if [ "$1" = - ]; then at=; else at=", \"agent_type\": \"$1\", \"agent_id\": \"a1\""; fi
	printf '{"hook_event_name": "PreToolUse", "session_id": "s", "cwd": "%s", "tool_name": "%s", "tool_input": {"%s": "%s"}%s}\n' \
		"$root" "$3" "$4" "$5" "$at" >"$tmp/in.json"
	if [ "$2" = - ]; then
		err=$(env -u NOODLEBOT_ROLE CLAUDE_PROJECT_DIR="$root" python3 -I "$hook" <"$tmp/in.json" 2>&1 >/dev/null)
	else
		err=$(env NOODLEBOT_ROLE="$2" CLAUDE_PROJECT_DIR="$root" python3 -I "$hook" <"$tmp/in.json" 2>&1 >/dev/null)
	fi
	rc=$?
}
# expect <desc> <allow|block> <agent_type|-> <role|-> <tool> <key> <value>
expect() {
	run "$3" "$4" "$5" "$6" "$7"
	if [ "$2" = allow ]; then
		if [ "$rc" -eq 0 ]; then ok "S33-AC-4: $1"; else bad "S33-AC-4: $1: want allow (exit 0), got exit $rc: $err"; fi
	else
		if [ "$rc" -eq 2 ] && [ -n "$err" ]; then ok "S33-AC-4: $1"; else bad "S33-AC-4: $1: want block (exit 2 with a reason on stderr), got exit $rc: $err"; fi
	fi
}
W=Write; B=Bash; fp=file_path; cmd=command

echo "== S33-AC-4: no agent_type, NOODLEBOT_ROLE set"
expect "NOODLEBOT_ROLE=tester: a write to source is blocked" block - tester $W $fp "scheduler/x.py"
expect "NOODLEBOT_ROLE=tester: a write to SPEC.md is blocked" block - tester $W $fp "SPEC.md"
expect "NOODLEBOT_ROLE=tester: a write to a test path is allowed" allow - tester $W $fp "scheduler/x.test.sh"
expect "NOODLEBOT_ROLE=tester: a shell redirect into source is blocked" block - tester $B $cmd "echo x > src/main.py"
expect "NOODLEBOT_ROLE=tester: a shell redirect into a test is allowed" allow - tester $B $cmd "echo x > a.test.sh"
expect "NOODLEBOT_ROLE=implementer: a write to a test path is blocked" block - implementer $W $fp "scheduler/x.test.sh"
expect "NOODLEBOT_ROLE=implementer: a write to testdata is blocked" block - implementer $W $fp "scheduler/testdata/f.txt"
expect "NOODLEBOT_ROLE=implementer: a write to source is allowed" allow - implementer $W $fp "scheduler/x.py"
expect "NOODLEBOT_ROLE=implementer: a shell redirect into a test is blocked" block - implementer $B $cmd "echo x > a.test.sh"
expect "NOODLEBOT_ROLE=implementer: a shell redirect into source is allowed" allow - implementer $B $cmd "echo x > src/main.py"
expect "NOODLEBOT_ROLE=reviewer: a write to source is blocked" block - reviewer $W $fp "src/main.py"
expect "NOODLEBOT_ROLE=reviewer: a write to a test path is blocked" block - reviewer $W $fp "x.test.sh"
expect "NOODLEBOT_ROLE=reviewer: a mutating shell command (redirect) is blocked" block - reviewer $B $cmd "echo x > out.txt"
expect "NOODLEBOT_ROLE=reviewer: a mutating shell command (rm) is blocked" block - reviewer $B $cmd "rm src/main.py"
expect "NOODLEBOT_ROLE=reviewer: a read-only shell command is allowed" allow - reviewer $B $cmd "git diff --stat"
expect "NOODLEBOT_ROLE=reviewer: a Read is allowed" allow - reviewer Read $fp "src/main.py"

echo "== S33-AC-4: neither agent_type nor NOODLEBOT_ROLE, or no role in it: allowed as before"
expect "neither: a write to source is allowed" allow - - $W $fp "scheduler/x.py"
expect "neither: a write to SPEC.md is allowed" allow - - $W $fp "SPEC.md"
expect "neither: a write to a test path is allowed" allow - - $W $fp "scheduler/x.test.sh"
expect "neither: a mutating shell command is allowed" allow - - $B $cmd "echo x > out.txt"
expect "NOODLEBOT_ROLE=orchestrator (not a guard role): a write to SPEC.md is allowed" allow - orchestrator $W $fp "SPEC.md"
expect "NOODLEBOT_ROLE=orchestrator: a mutating shell command is allowed" allow - orchestrator $B $cmd "echo x > out.txt"
expect "NOODLEBOT_ROLE empty: a write to source is allowed" allow - "" $W $fp "scheduler/x.py"
expect "a repository's own agent_type, no NOODLEBOT_ROLE: allowed as before" allow monolith-implementer - $W $fp "x.test.sh"

echo "== S33-AC-4: an agent_type naming a plugin role agent keeps its role"
expect "noodlebot:reviewer with NOODLEBOT_ROLE=tester: a test-path write is blocked as the reviewer's" block noodlebot:reviewer tester $W $fp "scheduler/x.test.sh"
expect "noodlebot:tester with NOODLEBOT_ROLE=implementer: a write to source is blocked as the tester's" block noodlebot:tester implementer $W $fp "scheduler/x.py"
expect "noodlebot:tester with NOODLEBOT_ROLE=reviewer: a test-path write is allowed as the tester's" allow noodlebot:tester reviewer $W $fp "scheduler/x.test.sh"
expect "noodlebot:implementer with NOODLEBOT_ROLE=reviewer: a source write is allowed as the implementer's" allow noodlebot:implementer reviewer $W $fp "scheduler/x.py"
expect "noodlebot:tester without NOODLEBOT_ROLE: a source write is blocked as before" block noodlebot:tester - $W $fp "scheduler/x.py"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S33 guard checks"
