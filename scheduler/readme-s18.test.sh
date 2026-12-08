#!/bin/sh
# S18 inference profiles (slice 2): README.md's "Inference profiles" section and its Tuning row name the profile
# file and its keys, the built-in profile, the credential's home, the tested DeepSeek Flash example (MODEL and the
# three tiers and MODEL_SUBAGENT as deepseek-flash[1m], the tested BASE_URL, the token file) and the
# SCHED_PROFILE=deepseek launch line; the harness README's operation table records `profile`. Covers S18-AC-3,
# S18-AC-7 and S18-AC-13. Every missing piece is a FAIL line of its own, and the file runs to its end.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S18
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
HREAD=$root/scheduler/harnesses/README.md
# The section: a level-2 "Inference profiles" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Inference profiles *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
s() { grep -qF -- "$1" "$w/sec.txt" 2>/dev/null; }
sr() { grep -qE -- "$1" "$w/sec.txt" 2>/dev/null; }
# skey <KEY>: the section names that profile key as a word of its own (MODEL is not MODEL_HAIKU).
skey() { sr "(^|[^A-Za-z0-9_])$1([^A-Za-z0-9_]|$)"; }

if [ -s "$w/sec.txt" ]; then pass "S18-AC-7: the README has a \"Inference profiles\" section with text"; else fail "S18-AC-7: the README has no \"Inference profiles\" section"; fi
if s '~/.config/noodlebot/profiles/'; then pass "S18-AC-7: the section names the profile file ~/.config/noodlebot/profiles/<name>"; else fail "S18-AC-7: the section does not name the profile file ~/.config/noodlebot/profiles/"; fi
for k in AUTH BASE_URL TOKEN_FILE MODEL MODEL_HAIKU MODEL_SONNET MODEL_OPUS MODEL_SUBAGENT; do
	if skey "$k"; then pass "S18-AC-7: the section names the profile key $k"; else fail "S18-AC-7: the section does not name the profile key $k"; fi
done
if sr 'anthropic'; then pass "S18-AC-7: the section names the built-in anthropic profile"; else fail "S18-AC-7: the section does not name the built-in anthropic profile"; fi
if sr 'built[- ]in'; then pass "S18-AC-7: the section says anthropic is the built-in profile"; else fail "S18-AC-7: the section does not say anthropic is the built-in profile"; fi
if s '~/.config/noodlebot/' && sr 'outside [A-Za-z ]{0,20}repositor|not (in|inside) [A-Za-z ]{0,20}repositor|never (in|inside) [A-Za-z ]{0,20}repositor'; then
	pass "S18-AC-7: the section names the credential's home ~/.config/noodlebot/, outside the repositories"
else
	fail "S18-AC-7: the section does not name the credential's home outside the repositories"
fi
if grep -qE '^\| *`?SCHED_PROFILE`? *\| *[^|]*anthropic' "$README" 2>/dev/null; then
	pass "S18-AC-3/S18-AC-7: the Tuning table has the SCHED_PROFILE row, its default anthropic"
else
	fail "S18-AC-3/S18-AC-7: the Tuning table has no SCHED_PROFILE row with the default anthropic"
fi

# S18-AC-13: the tested DeepSeek Flash example.
if s 'MODEL=deepseek-flash[1m]'; then pass "S18-AC-13: the example sets MODEL=deepseek-flash[1m]"; else fail "S18-AC-13: the example does not set MODEL=deepseek-flash[1m]"; fi
for k in MODEL_HAIKU MODEL_SONNET MODEL_OPUS MODEL_SUBAGENT; do
	if s "$k=deepseek-flash[1m]"; then pass "S18-AC-13: the example sets $k=deepseek-flash[1m]"; else fail "S18-AC-13: the example does not set $k=deepseek-flash[1m]"; fi
done
if s 'AUTH=api-key'; then pass "S18-AC-13: the example authenticates with AUTH=api-key"; else fail "S18-AC-13: the example does not set AUTH=api-key"; fi
if sr 'BASE_URL=https://api\.deepseek\.com/anthropic([^A-Za-z0-9/]|/|$)'; then
	pass "S18-AC-13: the example uses the tested BASE_URL https://api.deepseek.com/anthropic"
else
	fail "S18-AC-13: the example does not use the tested BASE_URL https://api.deepseek.com/anthropic"
fi
if sr 'TOKEN_FILE='; then pass "S18-AC-13: the example names its TOKEN_FILE"; else fail "S18-AC-13: the example names no TOKEN_FILE"; fi
if grep -qF 'SCHED_PROFILE=deepseek scheduler/loops.sh start' "$README" 2>/dev/null; then
	pass "S18-AC-13: the README has the SCHED_PROFILE=deepseek scheduler/loops.sh start launch line"
else
	fail "S18-AC-13: the README has no SCHED_PROFILE=deepseek scheduler/loops.sh start launch line"
fi

# S18-AC-7: the harness README's operation table records profile.
awk '/^## /{ on = ($0 ~ /^## Inventory/) } on && /^\|/' "$HREAD" >"$w/inv.txt" 2>/dev/null
if awk -F'|' '$5 ~ /`profile`/' "$w/inv.txt" 2>/dev/null | grep -q .; then
	pass "S18-AC-7: the harness README's operation table records the profile operation"
else
	fail "S18-AC-7: the harness README's operation table does not record the profile operation"
fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S18 README checks"
