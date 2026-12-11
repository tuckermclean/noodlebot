#!/bin/sh
# S21 local inference: README.md's "Local inference" section names the Anthropic-compatible endpoint (BASE_URL), the
# profile file, AUTH=none or a local api-key, the model aliases, METERED=0, SCHED_PROFILES, that the profile stays off
# until the owner enables it, what qualifies it (QUALIFIED=1 only after the real workload), that an unqualified profile
# is infrastructure support and not the independence baseline, and that AUTH=none lets any process reaching the endpoint
# use it; the Tuning table has a QUALIFIED row; HARNESS=local is not a value (no adapter exists). Covers S21-AC-5.
# Every missing piece is a FAIL line of its own, and the file runs to its end.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S21
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
# The section: a level-2 "Local inference" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Local inference *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
# Its blank-line separated paragraphs, one per line (newlines folded to spaces).
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); print }' "$w/sec.txt" >"$w/paras.txt" 2>/dev/null
# The rest of the README (the Tuning table is in it).
awk '/^## /{ on = ($0 ~ /^## +Local inference *$/); next } !on' "$README" >"$w/rest.txt" 2>/dev/null
SEP=$(printf '\001')
s() { grep -qF -- "$1" "$w/sec.txt" 2>/dev/null; }
sr() { grep -qE -- "$1" "$w/sec.txt" 2>/dev/null; }
sri() { grep -qiE -- "$1" "$w/sec.txt" 2>/dev/null; }
# skey <KEY>: the section names that key as a word of its own (MODEL is not MODEL_HAIKU).
skey() { sr "(^|[^A-Za-z0-9_])$1([^A-Za-z0-9_]|$)"; }
# para <regex>...: one paragraph of the section matches every regex (case-insensitive).
para() {
	_p=$1
	shift
	for _a in "$@"; do _p=$_p$SEP$_a; done
	awk -v pats="$_p" 'BEGIN { n = split(pats, p, "\001") }
		{ l = tolower($0); ok = 1; for (i = 1; i <= n; i++) if (l !~ tolower(p[i])) ok = 0; if (ok) found = 1 }
		END { exit !found }' "$w/paras.txt" 2>/dev/null
}
chk() { _n=$1; shift; if "$@"; then pass "S21-AC-5: $_n"; else fail "S21-AC-5: NOT $_n"; fi; }

have_sec=0
[ -s "$w/sec.txt" ] && have_sec=1
chk 'the README has a level-2 "Local inference" section with text' test "$have_sec" = 1

chk 'the section names the Anthropic-compatible endpoint (BASE_URL)' sh -c "grep -qiE 'anthropic-compatible' '$w/sec.txt' && grep -qF BASE_URL '$w/sec.txt'"
chk 'the section names the profile file ~/.config/noodlebot/profiles/local' s '~/.config/noodlebot/profiles/local'
chk 'the section names AUTH=none' s 'AUTH=none'
chk 'the section names a local api-key' sri 'api-key'
chk 'the section names the model key MODEL' skey MODEL
chk 'the section names MODEL_HAIKU' skey MODEL_HAIKU
chk 'the section names MODEL_SONNET' skey MODEL_SONNET
chk 'the section names MODEL_OPUS' skey MODEL_OPUS
chk 'the section names METERED=0' s 'METERED=0'
chk 'the section names SCHED_PROFILES' skey SCHED_PROFILES
chk 'a paragraph says the profile stays off (not in SCHED_PROFILES) until the owner enables it' para 'SCHED_PROFILES' '(stays|remains|is) off|not in|until' 'owner'
chk 'a paragraph says QUALIFIED=1 is set only after the real workload (the owner accepting its record)' para 'QUALIFIED=1' 'only (after|when)|until' 'workload' 'owner'
chk 'a paragraph says an unqualified profile is infrastructure support, not the independence baseline' para 'unqualified' 'infrastructure' 'independence'
chk 'a paragraph says AUTH=none lets any process that reaches the endpoint use it (bind it to the machine)' para 'AUTH=none' 'any process' 'bind|loopback|the machine|this machine'

# The Tuning table: a QUALIFIED row (profile key).
chk 'the Tuning table has a QUALIFIED row' grep -qE '^\| *`QUALIFIED` *\|' "$w/rest.txt"

# No adapter: HARNESS=local is not a value, in the section or in the Tuning table's HARNESS row.
chk 'the section does not name HARNESS=local (no adapter exists)' sh -c "[ '$have_sec' = 1 ] && ! grep -qF 'HARNESS=local' '$w/sec.txt'"
chk 'the Tuning table'"'"'s HARNESS row does not list local as a value' sh -c "grep -E '^\| *\`HARNESS\` *\|' '$w/rest.txt' | grep -q . && ! grep -E '^\| *\`HARNESS\` *\|' '$w/rest.txt' | grep -qF '\`local\`'"

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S21 README checks"
