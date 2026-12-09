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

# Round 2: statements tied to their clause. sentx is sent, but an ere starting with "!" must not match the sentence;
# nosent passes when no sentence matches every ere.
sentx() {
	id=$1 desc=$2
	shift 2
	cp "$tmp/sent" "$tmp/cur"
	for re in "$@"; do
		case $re in
		'!'*) grep -Eiv -e "${re#!}" "$tmp/cur" >"$tmp/next" || : >"$tmp/next" ;;
		*) grep -Ei -e "$re" "$tmp/cur" >"$tmp/next" || : >"$tmp/next" ;;
		esac
		mv "$tmp/next" "$tmp/cur"
	done
	if [ -s "$tmp/cur" ]; then ok "$id $desc"; else bad "$id $desc"; fi
}
nosent() {
	id=$1 desc=$2
	shift 2
	cp "$tmp/sent" "$tmp/cur"
	for re in "$@"; do
		case $re in
		'!'*) grep -Eiv -e "${re#!}" "$tmp/cur" >"$tmp/next" || : >"$tmp/next" ;;
		*) grep -Ei -e "$re" "$tmp/cur" >"$tmp/next" || : >"$tmp/next" ;;
		esac
		mv "$tmp/next" "$tmp/cur"
	done
	if [ -s "$tmp/cur" ]; then bad "$id $desc"; else ok "$id $desc"; fi
}
NEG='need not|not need|not only|when one is needed|may answer'

nosent S16-AC-7 "no sentence says a thing need not be so, is not only so, or that a re-run is needed" "$NEG"
sentx S16-AC-7 "the session never asks for a re-run of a job (tied to the clause)" 'never ask[^.,;]*re-?run' '!when one is needed'
sentx S16-AC-7 "the CI of the head must be green" 'CI of the head' 'must be green' '!need not|not need'
sentx S16-AC-7 "the RED commit comes before the GREEN commits" 'RED commit comes before' 'GREEN' '!need not|not need'
sentx S16-AC-7 "the body carries the criterion-to-evidence table" 'carries the criterion-to-evidence table' '!need not|not need'
sentx S16-AC-7 "a spec PR changes only the spec files" 'spec PR changes only the spec files' '!not only'
sentx S16-AC-7 "the review is submitted only through {job}/draft" 'submit' 'only (through|via|with|by)' '\{job\}/draft' '!not only'
sentx S16-AC-7 "the session never runs a whole suite with its cache off" '(never|not) run a whole suite with its cache off' '!with it on|cache on'
sentx S16-AC-7 "a mutation sweep applies each mutant in a scratch copy, never in the worktree" 'applies each mutant in a scratch copy' '(never|not) in the worktree' '!need not|not only'
sentx S16-AC-7 "RED and GREEN are run only where cheap" 'only where (it is )?cheap' 'RED' 'GREEN' '!not only|need not'

# verdict rule, one sentence
sentx S16-AC-7 "request_changes when a blocker or major finding stands or an earlier thread is outstanding, approve otherwise" 'request_changes when' 'blocker or major' 'outstanding' 'approve otherwise' '!never|need not|not only'

# the session's own frozen-line count
sentx S16-AC-7 "frozen_lines_changed is the session's own count in {worktree}" 'frozen_lines_changed' 'own count' '\{worktree\}'
sentx S16-AC-7 "frozen count kind (a): lines at the merge base that the PR changes or removes" 'merge base' 'changes or removes' '\(a\)'
sentx S16-AC-7 "frozen count kind (b): lines a RED or pin commit added that a later commit changes or removes" 'RED or pin commit' 'later commit' 'changes or removes' '\(b\)'
sentx S16-AC-7 "frozen count is over the frozen paths of the base's AGENTS.md" 'frozen paths' 'AGENTS\.md' 'base'
sentx S16-AC-7 "frozen count is never below the count in checks.md" 'never below' 'count in checks\.md'
sentx S16-AC-7 "frozen count is unreadable when the base names no frozen paths" 'unreadable' 'base names no frozen paths'
nosent S16-AC-7 "frozen_lines_changed is not read or copied from checks.md" 'frozen' '(read|copy|copied|take|taken)[^.]*(from|in)[^.]*checks\.md'

# submitting
sentx S16-AC-7 "the JSON is written to {job}/draft.json with a shell command (the edit tools are denied)" '\{job\}/draft\.json' 'shell command' 'edit tools' 'denied'
sentx S16-AC-7 "the review is submitted with {job}/draft {job}/draft.json" 'submit' '\{job\}/draft \{job\}/draft\.json'
sentx S16-AC-7 "the session resubmits until draft accepts the review" 'submit' 'again' 'until' 'accepts?'
nosent S16-AC-7 "no sentence names {worktree} together with reviewer.py" '\{worktree\}[^.]*reviewer\.py|reviewer\.py[^.]*\{worktree\}'
nosent S16-AC-7 "no bare reviewer.py instruction outside {job}/draft" 'reviewer\.py' '!\{job\}/draft'

# ci, findings and anchors
sentx S16-AC-7 "the reason field of a ci entry carries why the job is unrelated (timing)" '\breason\b' '(carries|holds|gives|states|says)' 'why' 'unrelated' 'timing'
sentx S16-AC-7 "a blocker or major finding names a failing job through its job id" '(blocker|major) finding' 'names the job' 'its job id'
sentx S16-AC-7 "an anchor is a head-side (RIGHT) line of the diff, added or context" 'anchor' 'head-side' 'right' 'added or context'

# D18's bound in full
sentx S16-AC-7 "bounded workers: the bound AGENTS.md names, else at most two" 'bounded workers' 'AGENTS\.md' 'at most two'
sentx S16-AC-7 "one test runner at a time" 'one (test )?runner at a time' '!need not|not only'
sentx S16-AC-7 "the worktree is clean afterwards (git status)" 'worktree' 'clean' 'git status'

# every remaining statement of the template, tied to its clause
sentx S16-AC-7 "a failed check of checks.md needs a finding of severity blocker" 'checks\.md' 'failed one needs a finding of severity blocker' '!need not|not only'
sentx S16-AC-7 "the diff is judged for correctness, scope, tests that really test, and the principles of SPEC.md" 'Judge the diff' 'correctness' 'scope' 'really test' 'principles of SPEC\.md'
sentx S16-AC-7 "an unrelated failing job that is judged timing-related is named in ci" 'failing CI job that is unrelated to the diff' 'timing-related' 'named in ci' '!not (named|unrelated|timing)'
sentx S16-AC-7 "the finding for the unrelated job says why it is unrelated and why timing-related" 'finding for it says why you judge the job unrelated' 'why it is timing-related'
sentx S16-AC-7 "each prior thread is given by id and marked addressed or outstanding in threads" 'prior\.json' 'give its id' 'addressed or outstanding' 'in threads'
sentx S16-AC-7 "a line starting with Frozen lines approved is never written, in any field" 'never write a line that starts with the words Frozen lines approved' 'any field'
sentx S16-AC-7 "the review is one JSON object with all its keys" 'one JSON object' 'verdict' 'summary' 'findings' 'threads' 'frozen_lines_changed' 'owner_decision' '\bci\b'
sentx S16-AC-7 "the session stops once draft has accepted the review" 'Stop once draft has accepted' 'say nothing more'
sentx S16-AC-7 "request_changes when a blocker or major finding stands or a thread is outstanding" 'stands or an (earlier )?thread is outstanding' 'request_changes'
sentx S16-AC-7 "a PR that changes only spec files counts 0 in the frozen count (the spec-only exception)" '\b(PR|pull request)\b' 'only' 'spec[- ](files?|only)' '\b(0|zero)\b' 'count|frozen_lines_changed' '!(not|never) count[a-z]*( as)? (0|zero)\b|is not (0|zero)\b|\bno PR\b'

# Round 3 (owner's Q3 answer): the clauses a reversal used to slip past, each tied to its own wording.
# owner_decision: a scope, money, deletion or outward-facing change goes in owner_decision (not in findings, never excluded)
sentx S16-AC-7 "a scope, money, deletion and outward-facing change go in owner_decision (tied)" 'A change of scope, a change that costs money, a deletion and a change that is outward-facing go in owner_decision' 'each with a reason' '!(never|not|no longer) (go|goes|put|placed|written|listed)[^.]*owner_decision' '!(go|goes) in (the )?findings' '!need not|not only'
nosent S16-AC-7 "no sentence keeps an outward-facing or other owner decision out of owner_decision" 'outward' '(never|not|no longer|instead of|rather than)[^.]*owner_decision|(go|goes|put|placed|written) in (the )?findings'
# pointers: read the context folder of {job}, and a node PR's node spec under nodes/
sentx S16-AC-7 "the session reads everything in the context folder of {job} (tied)" 'Read everything in the context folder of \{job\} before you judge' '!(do not|never|not|no longer) read' '!need not|not only'
sentx S16-AC-7 "the session reads the repository's SPEC.md, AGENTS.md and docs/graph.yaml (tied)" 'Read the repository.s SPEC\.md, AGENTS\.md and docs/graph\.yaml' '!(do not|never|not|no longer) read'
sentx S16-AC-7 "for a node PR the session reads its node spec under nodes/ (tied)" 'For a node PR, read its node spec under nodes/' '!(do not|never|not|no longer) read' '!need not|not only'
nosent S16-AC-7 "no sentence forbids reading the context folder or the node spec" '(do not|never|not|no longer) read[^.]*(context folder|node spec|SPEC\.md|AGENTS\.md|docs/graph\.yaml)'
# submitting: reviewer.py draft is run through {job}/draft, which takes {job}/draft.json as its argument
sentx S16-AC-7 "{job}/draft runs reviewer.py draft on the file it is given, and {job}/draft {job}/draft.json submits the JSON (tied)" 'runs reviewer\.py draft on the file it is given' '`\{job\}/draft \{job\}/draft\.json` submits the JSON you wrote' '!need not|not only'
nosent S16-AC-7 "no sentence has the session run reviewer.py draft itself on {job}/draft.json" 'reviewer\.py draft (with |on |and )?\{job\}/draft\.json' '!\{job\}/draft \{job\}/draft\.json'
nosent S16-AC-7 "no sentence puts reviewer.py draft in a command of its own" '`reviewer\.py'
# the spec-only frozen count: counts 0, not unreadable, and only for a PR that changes only spec files
sentx S16-AC-7 "a PR that changes only spec files counts 0, not unreadable (tied)" 'A (PR|pull request) that changes only (the )?spec files counts (0|zero), not unreadable'
nosent S16-AC-7 "no sentence gives a spec-only PR the count unreadable" 'spec[- ](files?|only)' 'counts? unreadable|is "?unreadable|counts? "?unreadable'
nosent S16-AC-7 "no sentence gives every PR the count 0" '(every|any|each|all) (PR|pull requests?)[^.]*counts? (0|zero)'

exit $fail
