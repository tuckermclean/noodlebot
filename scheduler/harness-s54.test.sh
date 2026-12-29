#!/bin/sh
# S54 (S54-AC-1, S54-AC-2): the Antigravity CLI qualification record in harnesses/README.md. The CLI was not available, so
# the record is the only deliverable: it says what was checked, what was therefore not established or not run, that
# Antigravity is not eligible for production, and what a later run must record. Only that section is read; line wrapping,
# letter case, backticks and asterisks do not matter. A missing section fails every check; all checks run.
# The checks need no scratch folder; the guard makes the file stop, like every file of TESTS, when TMPDIR cannot be made (D12-AC-3).
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
src=$(cd "$(dirname "$0")" && pwd)
readme=$src/harnesses/README.md
heading='## Antigravity CLI qualification (S54)'
section=$(awk -v h="$heading" '$0 == h { on = 1; next } /^## / { on = 0 } on' "$readme" 2>/dev/null |
	tr '\n\t' '  ' | tr -d '`*' | tr 'A-Z' 'a-z' | tr -s ' ')
fails=0

# has <criterion> <what> <extended regex>...: every regex is in the section.
has() {
	ac=$1 what=$2
	shift 2
	missing=
	for re in "$@"; do
		printf '%s\n' "$section" | grep -Eq -e "$re" || missing="$missing /$re/"
	done
	if [ -z "$missing" ]; then
		echo "PASS: $ac: $what"
	else
		echo "FAIL: $ac: $what; not in the record:$missing"
		fails=$((fails + 1))
	fi
}

if [ -n "$section" ]; then
	echo "PASS: S54-AC-1: the README has the section '$heading'"
else
	echo "FAIL: S54-AC-1: the README has no section '$heading'"
	fails=$((fails + 1))
fi

# 1. date, outcome and the checks
has S54-AC-1 'the date and the blocked outcome' '2026-12-29' 'blocked' 'credentials' 'unavailable'
has S54-AC-1 'the checks that found no CLI' 'command -v' 'agy' 'gemini' '\.antigravity'
# 2. what was not established or run
has S54-AC-1 'no CLI version' 'cli version: none' 'not installed'
has S54-AC-1 'unattended mode, hook firing and denial are not established' \
	'unattended invocation( mode)?: not established' 'hook firing: not established' 'denial( result)?: not established'
has S54-AC-1 'the read and allowed-write control was not run' 'allowed[- ]write control: not run'
has S54-AC-1 'the read control was not run' 'read(/allowed[- ]write| control)[^.]*: not run'
has S54-AC-1 'no write was attempted' 'no write was attempted'
has S54-AC-2 'the failed-hook control was not run' 'failed[- ]hook control: not run'
# 3. the reported fail-open
has S54-AC-2 'the reported fail-open on a hook crash is unverified' 'fail(s|ed|ing)?[- ]open' 'crash' 'unverified'
# 4. eligibility
has S54-AC-2 'Antigravity is not eligible for production' 'not eligible for production' \
	'no guarded capability, role or kind is advertised' 'guarded capabilities stay off'
# 5. a fail-open hook is never the sole enforcement
has S54-AC-2 'a hook that can fail open is not the sole enforcement' \
	'hook that can fail open cannot be the sole enforcement of the role boundary' 'independent confinement' \
	'failed[- ]hook control shows the write (is )?blocked'
# 6. what a later run must record
has S54-AC-2 'what a later run must record before S55 advertises anything' 'later run' 'before s55' 'cli version' \
	'unattended invocation' 'allowed control' 'a denial' 'failed[- ]hook control' 'before[ /-](and[ -])?after' \
	'one disposable worktree'

[ "$fails" -eq 0 ] || { echo "$fails check(s) failed"; exit 1; }
