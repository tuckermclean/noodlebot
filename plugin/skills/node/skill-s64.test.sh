#!/bin/sh
# S64-AC-5: keep related instructions in one sentence, allowing Markdown and wrapping.
set -u
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
cd "$(dirname "$0")/../../.." || exit 1
. scheduler/testdata/lib/common.sh
fails=0

sentences() {
	awk '{gsub(/[*`]/,""); text = text " " tolower($0)}
		END {gsub(/ +/, " ", text); gsub(/[.] /, ".\n", text); print text}' >"$tmp/text"
}

check() {
	label=$1
	shift
	printf '%s\n' "$@" >"$tmp/patterns"
	if awk 'NR==FNR {p[++n]=$0; next}
		{for(i=1;i<=n;i++) if ($0 !~ p[i]) break
		 if(i>n) found=1}
		END {exit !found}' "$tmp/patterns" "$tmp/text"; then
		pass "S64-AC-5: $file $label"
	else
		fail "S64-AC-5: $file $label (need $*)"
	fi
}

gate() {
	check 'copied verification' 'run .*red targets? and the quick gate through' 'run-in-copy[.]py'
}

for role in tester implementer reviewer; do
	file=plugin/agents/$role.md
	sentences <"$file"
	check 'judged writes' 'run .*through' 'run-in-copy[.]py' 'any command' 'write' 'worktree' 'result check'
	check 'evidence' 'record the command itself' 'tdd-red-target' 'output' 'status'
	check 'helper failure' '125' 'neither red nor green'
	check 'Python launches' 'use -b' 'direct python' 'new tests' 'import checkout modules'
	check 'environment' '-i' '-e' 'cleared environment' 'ignore|drop|discard' 'pythondontwritebytecode'
	check 'checkout prohibition' 'never use py_compile on checkout files'
	check 'cleanup' 'remove only scratch' 'you made|session made|you created'
	check 'no sweeps' 'never search for and delete' 'caches' 'ignored files'

	file=.claude/agents/noodlebot-$role.md
	sentences <"$file"
	gate
	if [ "$role" = implementer ]; then
		check 'non-writing syntax check' 'python3 .*-[bB]' 'compile[(]|ast[.]parse[(]'
	fi
done

file=AGENTS.md
sed -n '/^- \*\*Tests:\*\*/,/^- \*\*Porting rules:/p' "$file" | sentences
gate
file=plugin/skills/node/SKILL.md
sentences <"$file"
check 'prompt path' 'each role prompt|every role prompt' 'absolute path' 'run-in-copy[.]py'
file=scheduler/harnesses/README.md
sed -n '/^### Python bytecode and isolated verification (S47)/,/^#/p' "$file" | sentences
check 'S47 helper' 'run-in-copy[.]py'

for file in plugin/agents/tester.md plugin/agents/implementer.md plugin/agents/reviewer.md .claude/agents/noodlebot-*.md AGENTS.md; do
	if [ -s "$file" ] && ! grep -iv 'never use .*py_compile' "$file" | grep -q py_compile; then
		pass "S64-AC-5: $file avoids py_compile commands"
	else
		fail "S64-AC-5: $file must avoid py_compile commands"
	fi
done
[ "$fails" -eq 0 ]
