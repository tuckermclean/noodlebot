#!/bin/sh
# T12-AC-5: the README's subscription usage rule.
src=$(cd "$(dirname "$0")" && pwd -P)
fails=0
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
# The README as one line, so that a sentence may wrap.
text=$(tr '\n' ' ' <"$src/../README.md" | tr -s ' ')
has() {
	if printf '%s\n' "$text" | grep -qiE -- "$2"; then
		echo "PASS: T12-AC-5 README says $1"
	else
		echo "FAIL: T12-AC-5 README says $1"
		fails=1
	fi
}
has "unavailable usage information never stops a start" \
	'unavailable usage information never (stops|blocks|holds) (a|any) start'
has "a reported window is held to its limit until its reset" \
	'reported (usage )?window is (held|kept) to its limit until (its|the window.s) reset'
has "a provider rejection holds through its reset" \
	'provider(.s)? rejection[^.]{0,40}through (its|the) reset'
# No sentence may say that a missing or unknown reading holds.
bad=$(printf '%s\n' "$text" | sed 's/\([.|]\) /\1\
/g' | grep -iE '(unknown|missing|no usable( [a-z-]+)?) reading' | grep -iE '(^|[^a-z])(holds?|held)([^a-z]|$)' |
	grep -viE '(never|not|no longer) (stops|holds|hold|held)|holds? (nothing|no start)|no hold')
if [ -z "$bad" ]; then
	echo "PASS: T12-AC-5 README says nowhere that a missing or unknown reading holds"
else
	echo "FAIL: T12-AC-5 README says nowhere that a missing or unknown reading holds"
	printf '%s\n' "$bad" | cut -c1-200 | sed 's/^/      /'
	fails=1
fi
exit "$fails"
