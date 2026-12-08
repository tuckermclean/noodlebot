#!/bin/sh
# S20 work scope: README.md's Tuning row, its work-scope section and the "Bootstrapping issue #319" subsection
# (S20-AC-9, S20-AC-10's documented configuration). Every missing piece is a FAIL line of its own.
# Interface these cases pin: a level-2 heading "## Work scope" (anything may follow on that line), holding the level-3
# heading "### Bootstrapping issue #319"; the section's own text is what stands before that subsection.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S20
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
awk '/^## /{ on = ($0 ~ /^## +Work scope/); next } on' "$README" >"$w/all.txt"
awk '/^### +Bootstrapping issue #319/{ exit } { print }' "$w/all.txt" >"$w/sec.txt"
awk '/^##/{ on = ($0 ~ /^### +Bootstrapping issue #319/); next } on' "$w/all.txt" >"$w/boot.txt"
# the text on one line, so that a phrase may wrap
tr '\n' ' ' <"$w/sec.txt" | tr -s ' ' >"$w/sec.one"
tr '\n' ' ' <"$w/boot.txt" | tr -s ' ' >"$w/boot.one"
grep -E '^\| *`SCHED_SCOPE_ISSUES`' "$README" >"$w/row.txt"
# has <file> <ERE> <what>
has() { if grep -qiE -- "$2" "$w/$1" 2>/dev/null; then pass "$3"; else fail "$3"; fi; }
# line <text> <what>: the subsection has that line of its own (indented in a code block or fenced)
line() { if sed 's/^[[:space:]]*//; s/[[:space:]]*$//' "$w/boot.txt" | grep -qxF -- "$1"; then pass "$2"; else fail "$2"; fi; }

echo "== S20-AC-9: the Tuning row"
if [ "$(wc -l <"$w/row.txt")" -eq 1 ]; then pass "S20-AC-9: the Tuning table has one SCHED_SCOPE_ISSUES row"; else fail "S20-AC-9: the Tuning table has no single SCHED_SCOPE_ISSUES row"; fi
if awk -F'|' '$3 ~ /unset|none/' "$w/row.txt" | grep -q .; then pass "S20-AC-9: the row's default is unset (no scope)"; else fail "S20-AC-9: the row's default is not unset/none"; fi
has row.txt 'issue' "S20-AC-9: the row says it lists issues"
has row.txt 'empty' "S20-AC-9: the row says what an empty setting does"
has row.txt 'hold|held' "S20-AC-9: the row says that setting holds work"

echo "== S20-AC-9: the section"
if [ -s "$w/sec.txt" ]; then pass "S20-AC-9: the README has a \"Work scope\" section"; else fail "S20-AC-9: the README has no \"Work scope\" section"; fi
has sec.one 'SCHED_SCOPE_ISSUES' "S20-AC-9: the section names SCHED_SCOPE_ISSUES"
has sec.one 'home issue' "S20-AC-9: the section speaks of a unit's home issue"
has sec.one 'Resolves' "S20-AC-9: a node's home is its spec's Resolves issue"
has sec.one 'spec/triage-' "S20-AC-9: a spec PR's home is its spec/triage-<N>-* issue"
has sec.one 'triage' "S20-AC-9: the section covers a triage"
has sec.one 'feedback' "S20-AC-9: the section covers PR feedback"
has sec.one 'adopt' "S20-AC-9: the section covers an adoption"
has sec.one 'Build( [A-Za-z<>]+)? issue' "S20-AC-9: the section says what a node's Build issue means for the scope"
has sec.one 'queued' "S20-AC-9: the section says unrelated work stays queued"

# A spec PR on any other branch: the loop names such a unit by its branch alone, so it has no home issue. One sentence or
# table cell of the section says all of it: the other branch, no home issue, out of scope.
tr '|.' '\n\n' <"$w/sec.one" >"$w/sec.parts"
other='(another|any other|other) branch|branch other than|other than (a |an |its )?`?spec/triage-'
if grep -iE -- "$other" "$w/sec.parts" | grep -iE 'no home|has none|have none' | grep -qiE 'out of (the )?(work )?scope'; then
	pass "S20-AC-9: a spec PR on a branch other than spec/triage-<N>-* has no home issue and is out of scope"
else
	fail "S20-AC-9: the section does not say a spec PR on a branch other than spec/triage-<N>-* has no home issue and is out of scope"
fi
if [ -s "$w/sec.txt" ] && ! grep -iE 'branch|spec PR' "$w/sec.parts" | grep -qiE "(use|take|get|inherit|fall[s]? back (to|on))s? (its |the |that )?node('|’)?s"; then
	pass "S20-AC-9: the section does not give such a spec PR's update its node's issue"
else
	fail "S20-AC-9: the section claims a spec PR's update on another branch uses its node's issue"
fi

echo "== S20-AC-9/S20-AC-10: Bootstrapping issue #319"
if [ -s "$w/boot.txt" ]; then pass "S20-AC-9: the section has a \"Bootstrapping issue #319\" subsection"; else fail "S20-AC-9: no \"### Bootstrapping issue #319\" subsection in the Work scope section"; fi
line 'SCHED_PROFILE=deepseek SCHED_SCOPE_ISSUES=319 scheduler/loops.sh start' "S20-AC-9: the exact launch command, on a line of its own"
has boot.one '~/\.config/noodlebot/profiles/deepseek' "S20-AC-9: the profile file's path"
line 'AUTH=api-key' "S20-AC-9: the profile sets AUTH=api-key"
line 'BASE_URL=https://api.deepseek.com/anthropic' "S20-AC-9: the profile has the tested BASE_URL"
if grep -qE '^[[:space:]]*TOKEN_FILE=/' "$w/boot.txt"; then pass "S20-AC-9: the profile names an absolute TOKEN_FILE"; else fail "S20-AC-9: the profile names no TOKEN_FILE"; fi
for k in MODEL MODEL_HAIKU MODEL_SONNET MODEL_OPUS; do
	line "$k=deepseek-flash[1m]" "S20-AC-9: the profile sets $k=deepseek-flash[1m]"
done
has boot.one '(extern|provider|at DeepSeek)' "S20-AC-9: the spend is bounded outside noodlebot (at the provider)"
has boot.one '(spend|balance|budget|billing|prepaid)' "S20-AC-9: it is the DeepSeek account's spend that is bounded"
has boot.one '(bound|cap|limit)' "S20-AC-9: the subsection requires a bound"
has boot.one 'T06' "S20-AC-9: the bound is needed until T06's admission policy lands"
has boot.one '~/\.config/noodlebot/repos' "S20-AC-9: the subsection names ~/.config/noodlebot/repos"
has boot.one 'only[^.]{0,80}tuckermclean/noodlebot|tuckermclean/noodlebot[^.]{0,80}only' "S20-AC-9: the repos list holds only tuckermclean/noodlebot while the scope is set"
has boot.one 'repository-local|local to (a|its|each|one) repository|per[ -]repository' "S20-AC-9: the reason: an issue number is repository-local"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S20 README checks"
