#!/bin/sh
# S19 failover and recovery (slice F, S19-AC-9): README.md's Tuning table has the SCHED_PROFILES, SCHED_START_TIMEOUT
# and SCHED_HANG rows (each naming its default where it has one) and a recovery section (a heading containing
# "recovery", level 2 or 3) that mentions the order, the hard limit, the fresh restart, the cooldown, the balance
# refresh, the auth hold, the stranded PR and no eligible profile; the harness README's event table has the
# `event:provider_error` row and its event list the `provider_error` row with the kinds and the retry hint. Every
# check reads only its table row or its section, never the whole file. Every missing piece is a FAIL line of its own,
# and the file runs to its end.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
HREAD=$root/scheduler/harnesses/README.md
W='[^A-Za-z0-9_]'

# section <file> <heading regex on the lowercased heading line> <out>: the first matching heading's body, up to the next
# heading of the same or a higher level (headings inside code fences do not count).
section() {
	awk -v pat="$2" '
		/^```/ { fence = !fence }
		!fence && /^#+ / {
			match($0, /^#+/); lvl = RLENGTH
			if (on && lvl <= L) { on = 0 }
			if (!on && !done && tolower($0) ~ pat) { on = 1; L = lvl; done = 1; next }
		}
		on' "$1" >"$3" 2>/dev/null
}
section "$README" '^#+ +tuning *$' "$tmp/tuning.txt"
section "$README" 'recovery' "$tmp/rec.txt"
# Phrases may wrap at a line end: the section is read as one line, runs of white space as one space.
tr '\n\t' '  ' <"$tmp/rec.txt" | tr -s ' ' >"$tmp/rec1.txt" 2>/dev/null

# row <word>: the Tuning table row whose first cell names <word> as a word of its own (SCHED_PROFILE is not SCHED_PROFILES).
row() { awk -F'|' -v w="$1" '$2 ~ ("(^|[^A-Za-z0-9_])" w "([^A-Za-z0-9_]|$)")' "$tmp/tuning.txt" >"$tmp/row.$1" 2>/dev/null; }
rhas() { grep -qiE -- "$2" "$tmp/row.$1" 2>/dev/null; }
rword() { grep -qiE -- "(^|$W)$2($W|\$)" "$tmp/row.$1" 2>/dev/null; }
sec() { grep -qiE -- "$1" "$tmp/rec1.txt" 2>/dev/null; }

for v in SCHED_PROFILES SCHED_START_TIMEOUT SCHED_HANG; do
	row "$v"
	if [ -s "$tmp/row.$v" ]; then pass "S19-AC-9: the Tuning table has a $v row"; else fail "S19-AC-9: the Tuning table has no $v row"; fi
done
if rhas SCHED_PROFILES 'comma[- ]separated'; then pass "S19-AC-9: the SCHED_PROFILES row says the list is comma-separated"; else fail "S19-AC-9: the SCHED_PROFILES row does not say the list is comma-separated"; fi
if rhas SCHED_PROFILES 'first eligible'; then pass "S19-AC-9: the SCHED_PROFILES row says each start takes the first eligible profile"; else fail "S19-AC-9: the SCHED_PROFILES row does not say each start takes the first eligible profile"; fi
if rword SCHED_PROFILES SCHED_PROFILE && rhas SCHED_PROFILES 'first entry'; then
	pass "S19-AC-9: the SCHED_PROFILES row says SCHED_PROFILE must be its first entry"
else
	fail "S19-AC-9: the SCHED_PROFILES row does not say SCHED_PROFILE must be its first entry"
fi
if rword SCHED_START_TIMEOUT 120; then pass "S19-AC-9: the SCHED_START_TIMEOUT row names its default 120"; else fail "S19-AC-9: the SCHED_START_TIMEOUT row does not name its default 120"; fi
if rhas SCHED_START_TIMEOUT 'seconds'; then pass "S19-AC-9: the SCHED_START_TIMEOUT row gives its unit, seconds"; else fail "S19-AC-9: the SCHED_START_TIMEOUT row does not give its unit, seconds"; fi
if rword SCHED_HANG 900; then pass "S19-AC-9: the SCHED_HANG row names its default 900"; else fail "S19-AC-9: the SCHED_HANG row does not name its default 900"; fi
if rhas SCHED_HANG 'seconds'; then pass "S19-AC-9: the SCHED_HANG row gives its unit, seconds"; else fail "S19-AC-9: the SCHED_HANG row does not give its unit, seconds"; fi

# The recovery section.
if [ -s "$tmp/rec.txt" ]; then pass "S19-AC-9: the README has a recovery section (a heading containing \"recovery\") with text"; else fail "S19-AC-9: the README has no recovery section (a heading containing \"recovery\")"; fi
if sec "(^|$W)SCHED_PROFILES($W|\$)" && sec '(^|[^a-z])order([^a-z]|$)'; then pass "S19-AC-9: the recovery section names the order (SCHED_PROFILES)"; else fail "S19-AC-9: the recovery section does not name the order (SCHED_PROFILES)"; fi
if sec 'hard limit' && sec 'ineligible|not eligible' && sec '(^|[^a-z])reset([^a-z]|$)'; then
	pass "S19-AC-9: the recovery section says a hard limit makes the profile ineligible until its reset"
else
	fail "S19-AC-9: the recovery section does not say a hard limit makes the profile ineligible until its reset"
fi
if sec '(^|[^a-z])fresh([^a-z]|$)' && sec "(^|[^A-Za-z-])--resume($W|\$)"; then
	pass "S19-AC-9: the recovery section says a different profile restarts the conversation fresh, never --resume"
else
	fail "S19-AC-9: the recovery section does not say a different profile restarts the conversation fresh, never --resume"
fi
if sec 'cooldown' && sec 'provider error'; then pass "S19-AC-9: the recovery section names the cooldown after a provider error"; else fail "S19-AC-9: the recovery section does not name the cooldown after a provider error"; fi
if sec 'capacity\.py refresh --profile'; then pass "S19-AC-9: the recovery section names the balance refresh (capacity.py refresh --profile)"; else fail "S19-AC-9: the recovery section does not name the balance refresh (capacity.py refresh --profile)"; fi
if sec 'auth hold' && sec 'credential file'; then pass "S19-AC-9: the recovery section names the auth hold (credential file change)"; else fail "S19-AC-9: the recovery section does not name the auth hold (credential file change)"; fi
if sec 'fresh review' && sec 'waiting' && sec 'stranded|without (its|a) (fresh )?review'; then
	pass "S19-AC-9: the recovery section names the stranded PR (no Fresh review: resumed or shown Waiting)"
else
	fail "S19-AC-9: the recovery section does not name the stranded PR (no Fresh review: resumed or shown Waiting)"
fi
if sec 'no eligible profile' && sec '(^|[^a-z])waits?([^a-z]|$)'; then pass "S19-AC-9: the recovery section says with no eligible profile the unit waits"; else fail "S19-AC-9: the recovery section does not say with no eligible profile the unit waits"; fi

# The harness README: the per-operation table's event row and the event list's row.
awk -F'|' '$2 ~ /`event:provider_error`/' "$HREAD" >"$tmp/ev.txt" 2>/dev/null
if [ -s "$tmp/ev.txt" ] && [ -n "$(awk -F'|' '{ gsub(/[ \t]/, "", $3); print $3 }' "$tmp/ev.txt")" ]; then
	pass "S19-AC-9: the harness README's table has an event:provider_error row with a Claude Code cell"
else
	fail "S19-AC-9: the harness README's table has no event:provider_error row with a Claude Code cell"
fi
awk '/^## /{ on = ($0 ~ /^## Event schema/); next } on && /^\|/' "$HREAD" | awk -F'|' '$2 ~ /^ *`provider_error` *$/' >"$tmp/list.txt" 2>/dev/null
if [ -s "$tmp/list.txt" ]; then pass "S19-AC-9: the harness README's event list has a provider_error row"; else fail "S19-AC-9: the harness README's event list has no provider_error row"; fi
for k in auth balance rate network server timeout; do
	if grep -qiE "(^|$W)$k($W|\$)" "$tmp/list.txt" 2>/dev/null; then pass "S19-AC-9: the provider_error row names the kind $k"; else fail "S19-AC-9: the provider_error row does not name the kind $k"; fi
done
if grep -qiE '(^|[^a-z])retry([^a-z]|$)' "$tmp/list.txt" 2>/dev/null; then pass "S19-AC-9: the provider_error row names the retry hint"; else fail "S19-AC-9: the provider_error row does not name the retry hint"; fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S19 README checks"
