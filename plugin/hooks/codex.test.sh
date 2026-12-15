#!/bin/sh
# Tests the Codex hook adapter (plugin/hooks/codex.py): Codex PreToolUse input for Bash and apply_patch produces the
# role guard's decisions for the tester, implementer and reviewer and blocks an orchestrator's test/fixture writes,
# allowed actions pass, and malformed required input for a guarded role fails closed (S42-AC-2).
#   sh plugin/hooks/codex.test.sh   (make test)
# The adapter reads one Codex PreToolUse JSON object on stdin, takes the role from --role ROLE (else NOODLEBOT_ROLE for
# tester/implementer/reviewer), maps Bash to the guard's shell check and apply_patch to a write check on the paths the
# patch names, and exits 2 with a reason on stderr to block; exit 0 allows. A missing adapter or a malformed response
# is a FAIL line and the file runs to its end. Scratch lives under a mktemp folder's S42 child.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
codex="$src/codex.py"
. "$src/../../scheduler/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
work="$tmp/S42"
R="$work/repo"
mkdir -p "$R" "$work/elsewhere" 2>/dev/null
rc=127; err=""

# js <string>: the string as JSON string content (backslash, quote, newline, tab, carriage return escaped).
js() {
	je=$(printf '%sx' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' -e 's/\t/\\t/g' -e 's/\r/\\r/g' | awk 'BEGIN { ORS = "" } NR > 1 { print "\\n" } { print }')
	printf '%s' "${je%x}"
}
# hook <outfile> <cwd> <tool> <command> [workspace_cwd] : one Codex PreToolUse hook input object.
hook() {
	h_out=$1; h_cwd=$2; h_tool=$3; h_cmd=$4
	{
		printf '{"session_id": "s1", "transcript_path": null, "cwd": "%s", "hook_event_name": "PreToolUse", "permission_mode": "default", "model": "gpt-5.2-codex", "tool_name": "%s", "tool_use_id": "u1", "turn_id": "t1"' "$(js "$h_cwd")" "$(js "$h_tool")"
		if [ "$#" -ge 5 ]; then printf ', "workspace_cwd": "%s"' "$(js "$5")"; fi
		printf ', "tool_input": {"command": "%s"}}\n' "$(js "$h_cmd")"
	} >"$h_out"
}
# run <envrole-or-empty> <input-file> [adapter args...] : runs the adapter; sets rc and err (stderr only).
run() {
	r_env=$1; r_in=$2; shift 2
	rc=127; err=""
	[ -f "$codex" ] || return 0
	if [ -n "$r_env" ]; then
		err=$(env NOODLEBOT_ROLE="$r_env" python3 -I "$codex" "$@" <"$r_in" 2>&1 >/dev/null)
	else
		err=$(env -u NOODLEBOT_ROLE python3 -I "$codex" "$@" <"$r_in" 2>&1 >/dev/null)
	fi
	rc=$?
}
# verdict <id> <desc> <allow|block> [reason-substr] : judges the last run.
verdict() {
	v_id=$1; v_desc=$2; v_want=$3; v_sub=${4:-}
	if [ ! -f "$codex" ]; then fail "$v_id: $v_desc: adapter missing ($codex)"; return; fi
	if [ "$v_want" = allow ]; then
		if [ "$rc" -eq 0 ]; then pass "$v_id: $v_desc"; else fail "$v_id: $v_desc: want allow (exit 0), got exit $rc: $err"; fi
		return
	fi
	if [ "$rc" -ne 2 ] || [ -z "$err" ]; then
		fail "$v_id: $v_desc: want block (exit 2 with a reason on stderr), got exit $rc: $err"
		return
	fi
	if [ -z "$v_sub" ]; then pass "$v_id: $v_desc"; return; fi
	case $err in
	*"$v_sub"*) pass "$v_id: $v_desc" ;;
	*) fail "$v_id: $v_desc: block reason does not name '$v_sub': $err" ;;
	esac
}
# allow_case <id> <desc> <input-file> [adapter args...]
allow_case() { a_id=$1; a_desc=$2; a_in=$3; shift 3; run "" "$a_in" "$@"; verdict "$a_id" "$a_desc" allow; }
# block_case <id> <desc> <reason-substr|""> <input-file> [adapter args...]
block_case() { b_id=$1; b_desc=$2; b_sub=$3; b_in=$4; shift 4; run "" "$b_in" "$@"; verdict "$b_id" "$b_desc" block "$b_sub"; }

# ---------- setup checks (pass today, so a missing adapter is one clear FAIL per case, not a crash) ----------
if [ -f "$src/guard.py" ]; then pass "S42-AC-2: setup: plugin/hooks/guard.py exists (the adapter's neutral check)"; else fail "S42-AC-2: setup: plugin/hooks/guard.py does not exist"; fi
if [ -d "$R" ]; then pass "S42-AC-2: setup: scratch repository root created under the S42 folder"; else fail "S42-AC-2: setup: scratch repository root was not created"; fi

# patch texts used by the apply_patch cases
p_test='*** Begin Patch
*** Add File: scheduler/testdata/fixture/new.txt
+hello
*** End Patch'
p_src='*** Begin Patch
*** Add File: src/a.py
+x = 1
*** End Patch'
p_both='*** Begin Patch
*** Add File: scheduler/x.test.sh
+x
*** Add File: src/a.py
+y
*** End Patch'
p_upd_loop='*** Begin Patch
*** Update File: scheduler/loop-s42.test.sh
 x
*** End Patch'
p_upd_node='*** Begin Patch
*** Update File: nodes/S42-codex-hooks.md
 x
*** End Patch'
p_upd_src='*** Begin Patch
*** Update File: src/ok.py
 x
*** End Patch'
p_upd_guard='*** Begin Patch
*** Update File: plugin/hooks/guard.py
 x
*** End Patch'
p_upd_harness='*** Begin Patch
*** Update File: scheduler/harness-s42.test.sh
 x
*** End Patch'
p_upd_testdata='*** Begin Patch
*** Update File: scheduler/testdata/x.json
 x
*** End Patch'
p_add_ok='*** Begin Patch
*** Add File: scheduler/testdata/fixture/allowed.txt
+ok
*** End Patch'

# ---------- 1: tester via Bash and via apply_patch ----------
# The tester may write only test and fixture paths (guard.py defaults), so a *.test.sh write is allowed and a write
# outside the test paths is blocked; the criterion's "existing tester guard decisions".
f="$work/t-bash-allow.json"; hook "$f" "$R" Bash 'echo x > scheduler/foo.test.sh'
allow_case S42-AC-2 "tester Bash write to a test path is allowed" "$f" --role tester
f="$work/t-bash-block.json"; hook "$f" "$R" Bash 'echo x > out/s42/allowed.txt'
block_case S42-AC-2 "tester Bash write outside test paths is blocked" tester "$f" --role tester

f="$work/t-patch-test.json"; hook "$f" "$R" apply_patch "$p_test"
allow_case S42-AC-2 "tester apply_patch Add File under testdata is allowed" "$f" --role tester
f="$work/t-patch-src.json"; hook "$f" "$R" apply_patch "$p_src"
block_case S42-AC-2 "tester apply_patch Add File src/a.py is blocked" tester "$f" --role tester
f="$work/t-patch-both.json"; hook "$f" "$R" apply_patch "$p_both"
block_case S42-AC-2 "tester apply_patch naming a test path and source is blocked" tester "$f" --role tester

# ---------- 2: implementer via apply_patch and Bash ----------
f="$work/i-patch-loop.json"; hook "$f" "$R" apply_patch "$p_upd_loop"
block_case S42-AC-2 "implementer apply_patch Update File a test file is blocked" implementer "$f" --role implementer
f="$work/i-patch-node.json"; hook "$f" "$R" apply_patch "$p_upd_node"
block_case S42-AC-2 "implementer apply_patch Update File a spec (nodes/) is blocked" implementer "$f" --role implementer
f="$work/i-patch-src.json"; hook "$f" "$R" apply_patch "$p_upd_src"
allow_case S42-AC-2 "implementer apply_patch Update File source is allowed" "$f" --role implementer
f="$work/i-bash-test.json"; hook "$f" "$R" Bash 'sed -i s/a/b/ scheduler/foo.test.sh'
block_case S42-AC-2 "implementer Bash sed -i on a test file is blocked" implementer "$f" --role implementer

# ---------- 3: reviewer via apply_patch and Bash ----------
f="$work/r-patch-src.json"; hook "$f" "$R" apply_patch "$p_upd_src"
block_case S42-AC-2 "reviewer apply_patch Update File is blocked" reviewer "$f" --role reviewer
f="$work/r-patch-test.json"; hook "$f" "$R" apply_patch "$p_test"
block_case S42-AC-2 "reviewer apply_patch Add File is blocked" reviewer "$f" --role reviewer
f="$work/r-bash-commit.json"; hook "$f" "$R" Bash 'git commit -m x'
block_case S42-AC-2 "reviewer Bash git commit is blocked" reviewer "$f" --role reviewer
f="$work/r-bash-status.json"; hook "$f" "$R" Bash 'git status'
allow_case S42-AC-2 "reviewer Bash git status is allowed" "$f" --role reviewer

# ---------- 4: orchestrator (a new role): may write anything except tests and fixtures ----------
f="$work/o-patch-guard.json"; hook "$f" "$R" apply_patch "$p_upd_guard"
allow_case S42-AC-2 "orchestrator apply_patch Update File plugin/hooks/guard.py is allowed" "$f" --role orchestrator
f="$work/o-patch-node.json"; hook "$f" "$R" apply_patch "$p_upd_node"
allow_case S42-AC-2 "orchestrator apply_patch Update File a spec (nodes/) is allowed" "$f" --role orchestrator
f="$work/o-patch-harness.json"; hook "$f" "$R" apply_patch "$p_upd_harness"
block_case S42-AC-2 "orchestrator apply_patch Update File a test file is blocked" orchestrator "$f" --role orchestrator
f="$work/o-patch-testdata.json"; hook "$f" "$R" apply_patch "$p_upd_testdata"
block_case S42-AC-2 "orchestrator apply_patch Update File under testdata is blocked" orchestrator "$f" --role orchestrator
f="$work/o-bash-test.json"; hook "$f" "$R" Bash 'sed -i s/a/b/ scheduler/foo.test.sh'
block_case S42-AC-2 "orchestrator Bash sed -i on a test file is blocked" orchestrator "$f" --role orchestrator
f="$work/o-bash-allow.json"; hook "$f" "$R" Bash 'echo x > out/node/S42/log.txt'
allow_case S42-AC-2 "orchestrator Bash write to a non-test path is allowed" "$f" --role orchestrator

# ---------- 5: malformed required input for a guarded role fails closed ----------
m="$work/mal"; mkdir -p "$m"
printf 'this is not json\n' >"$m/not-json.json"
printf '{}\n' >"$m/no-tool-name.json"
printf '{"session_id": "s", "cwd": "%s", "hook_event_name": "PreToolUse", "tool_name": "Bash"}\n' "$(js "$R")" >"$m/bash-no-input.json"
printf '{"session_id": "s", "cwd": "%s", "hook_event_name": "PreToolUse", "tool_name": "Bash", "tool_input": {"command": 42}}\n' "$(js "$R")" >"$m/bash-nonstring.json"
printf '{"session_id": "s", "cwd": "%s", "hook_event_name": "PreToolUse", "tool_name": "apply_patch", "tool_input": {"command": ""}}\n' "$(js "$R")" >"$m/patch-empty.json"
printf '{"session_id": "s", "cwd": "%s", "hook_event_name": "PreToolUse", "tool_name": "apply_patch", "tool_input": {"command": "*** Begin Patch\\n*** End Patch"}}\n' "$(js "$R")" >"$m/patch-nopath.json"
block_case S42-AC-2 "guarded role: stdin that is not JSON fails closed" "" "$m/not-json.json" --role tester
block_case S42-AC-2 "guarded role: an empty object (no tool_name) fails closed" "" "$m/no-tool-name.json" --role tester
block_case S42-AC-2 "guarded role: Bash with no tool_input fails closed" "" "$m/bash-no-input.json" --role tester
block_case S42-AC-2 "guarded role: Bash with a non-string command fails closed" "" "$m/bash-nonstring.json" --role tester
block_case S42-AC-2 "guarded role: apply_patch with an empty command fails closed" "" "$m/patch-empty.json" --role tester
block_case S42-AC-2 "guarded role: apply_patch naming no patch path fails closed" "" "$m/patch-nopath.json" --role tester

# ---------- 6: no role allows; NOODLEBOT_ROLE selects the role; --role wins over it ----------
f="$work/no-role.json"; hook "$f" "$R" Bash 'echo x > scheduler/foo.test.sh'
allow_case S42-AC-2 "no role (no --role, no NOODLEBOT_ROLE): a test-path write is allowed" "$f"
f="$work/unmapped.json"; hook "$f" "$R" Read 'src/main.py'
allow_case S42-AC-2 "an unmapped tool name is allowed, as claude_code.py allows it" "$f" --role tester

f="$work/env-reviewer.json"; hook "$f" "$R" apply_patch "$p_test"
run reviewer "$f"
verdict S42-AC-2 "NOODLEBOT_ROLE=reviewer with no --role blocks a file write" block reviewer
run reviewer "$f" --role tester
verdict S42-AC-2 "--role tester wins over NOODLEBOT_ROLE=reviewer: a test-path write is allowed" allow

# ---------- 7: the repository root is workspace_cwd when present, else cwd ----------
f="$work/ws-cwd.json"; hook "$f" "$work/elsewhere" apply_patch "$p_add_ok" "$R"
allow_case S42-AC-2 "apply_patch: workspace_cwd is the root (testdata write allowed, not outside the repo)" "$f" --role tester

# ---------- 8: a checker that raises blocks a guarded tool call (fail closed); early allows stay ----------
# A scratch copy of the adapter next to a stub guard.py whose check() raises injects an internal checker error.
fault="$work/fault"; mkdir -p "$fault"
cp "$codex" "$fault/codex.py"
printf 'def check(*args, **kwargs):\n    raise RuntimeError("boom")\n' >"$fault/guard.py"
codex_main="$codex"; codex="$fault/codex.py"
f="$work/fault-bash.json"; hook "$f" "$R" Bash 'echo x > scheduler/foo.test.sh'
run "" "$f" --role tester
verdict S42-AC-2 "a guarded Bash call blocks when the checker raises" block
f="$work/fault-no-role.json"; hook "$f" "$R" Bash 'echo x > scheduler/foo.test.sh'
run "" "$f"
verdict S42-AC-2 "an unguarded session is still allowed when the checker raises" allow
f="$work/fault-read.json"; hook "$f" "$R" Read 'src/main.py'
run "" "$f" --role tester
verdict S42-AC-2 "an unrelated tool name is still allowed when the checker raises" allow
codex="$codex_main"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all Codex adapter checks"
