#!/bin/sh
# S16-AC-7: scheduler/unattended-review.md, the review session's prompt. Each case checks one statement within one
# sentence (the template is cut into sentences and list items; a statement is found inside one of them).
# Run: sh scheduler/unattended-review.test.sh
set -u
here=$(cd "$(dirname "$0")" && pwd)
T=${UNATTENDED_REVIEW_TEMPLATE:-$here/unattended-review.md}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT INT TERM
fail=0
ok() { echo "PASS $1"; }
bad() { echo "FAIL $1"; fail=1; }

# sentences: one per line; a blank line, a list item or a heading starts a new one; ". " ends one.
if [ -f "$T" ]; then
	sed -e 's/^$/@@BRK@@/' -e 's/^[-*#] /@@BRK@@&/' -e 's/^[0-9][0-9]*\. /@@BRK@@&/' "$T" | tr '\n' ' ' |
		sed -e 's/@@BRK@@/\n/g' -e 's/\([.!?]\) /\1\n/g' -e 's/  */ /g' >"$tmp/sent"
else
	: >"$tmp/sent"
fi

# sent <id> <description> <ere>...: one sentence matches every ere (case-insensitive).
sent() {
	id=$1 desc=$2
	shift 2
	cp "$tmp/sent" "$tmp/cur"
	for re in "$@"; do
		grep -Ei -e "$re" "$tmp/cur" >"$tmp/next" || : >"$tmp/next"
		mv "$tmp/next" "$tmp/cur"
	done
	if [ -s "$tmp/cur" ]; then ok "$id $desc"; else bad "$id $desc"; fi
}

if [ -f "$T" ]; then ok "S16-AC-7 the prompt template exists"; else bad "S16-AC-7 the prompt template scheduler/unattended-review.md exists"; fi

sent S16-AC-7 "points the session at the job folder and its context files" '\{job\}' 'context'
sent S16-AC-7 "points the session at the repository's SPEC.md, AGENTS.md and graph" 'SPEC\.md' 'AGENTS\.md' 'docs/graph\.yaml'
sent S16-AC-7 "points the session at the node spec of a node PR" 'nodes/' 'node PR'
sent S16-AC-7 "the review is submitted only through reviewer.py draft" 'submit' 'only (through|via|with|by)' 'reviewer\.py draft'
sent S16-AC-7 "regime: a spec PR changes only spec files (G05)" 'spec PR' 'only' 'spec files?'
sent S16-AC-7 "regime: a node PR's RED commit comes before its GREEN commits" 'RED commit' 'before' 'GREEN'
sent S16-AC-7 "regime: a node PR's criterion-to-evidence table" 'criterion' 'evidence' 'table'
sent S16-AC-7 "regime: no closing keywords" '(no|without|never|not) [^.]*closing keywords?'
sent S16-AC-7 "regime: green CI" 'green' '\bCI\b'
sent S16-AC-7 "RED and GREEN are run by the session itself only where cheap" 'RED' 'GREEN' 'only (where|when|if)' 'cheap'
sent S16-AC-7 "D18 bound: bounded workers, one test runner at a time" 'bounded workers' 'one (test )?runner at a time'
sent S16-AC-7 "D18 bound: never a whole suite with its cache off" '(never|not)' 'whole suite' 'cache off'
sent S16-AC-7 "D18 bound: a repeating script applies each mutant in a scratch copy, never in the worktree" 'scratch copy' 'never in the' 'worktree'
sent S16-AC-7 "an unrelated failing CI job is named in ci with its check, run and job ids" 'unrelated' '(is|are) named in .?ci' 'check, run and job ids'
sent S16-AC-7 "the unrelated job's finding says why it is timing-related" 'unrelated' 'why' 'timing-related'
sent S16-AC-7 "an unrelated failing CI job is a minor finding that alone does not keep the verdict from approve" '\bminor\b' 'alone' '(not|never|no) [^.]*(keep|block|prevent|hold)' 'approve'
sent S16-AC-7 "the session never asks for a re-run" 'never' 'ask' 're-?run'
sent S16-AC-7 "the session answers no questions" '(answers? no questions?|never answers?[^.]* questions?|(does|do|must) not answer)'
sent S16-AC-7 "a scope, money, deletion or outward-facing change is marked owner_decision" 'scope' 'money' 'deletion' 'outward' 'owner_decision'

# Change 4: the job folder and the worktree and nothing else of the runtime root.
if [ -f "$T" ] && grep -q '{job}' "$T" && grep -q '{worktree}' "$T"; then ok "S16-AC-7 names the job folder {job} and the worktree {worktree}"; else bad "S16-AC-7 names the job folder {job} and the worktree {worktree}"; fi
if [ -f "$T" ] && ! grep -Eq 'NOODLEBOT_DATA|state/|session\.jsonl|\.config/noodlebot' "$T"; then ok "S16-AC-7 names nothing else of the runtime root"; else bad "S16-AC-7 names nothing else of the runtime root (no NOODLEBOT_DATA, state/, session.jsonl, ~/.config/noodlebot)"; fi
if [ -f "$T" ] && ! grep -Eo '\{[A-Za-z_]+\}' "$T" | grep -Evx '\{job\}|\{worktree\}' | grep -q .; then ok "S16-AC-7 has no placeholder besides {job} and {worktree}"; else bad "S16-AC-7 has no placeholder besides {job} and {worktree}"; fi

exit $fail
