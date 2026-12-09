#!/bin/sh
# T06 profile capacity: README.md's Tuning table rows (the probe settings and the profile capacity keys), the capacity record
# and the admission budget against a provider's cap (T06-AC-9, T06-AC-13's documentation). Every missing piece is a FAIL line
# of its own; the file runs to its end. No prose is pinned, only keys, defaults and the distinction.
# Interface these cases pin: the level-3 heading "### Tuning" holds the table; each key is in the first cell of a row of that
# table (a row may hold several keys, as the existing rows do), the row's later cells hold its default; the text of the README
# names `capacities.json`; one paragraph of the README names the admission budget, the provider and its cap or balance, and
# the SPEND_LIMIT_USD row calls that setting the admission budget.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/T06
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
awk '/^#{1,3} /{ on = ($0 ~ /^### +Tuning/); next } on' "$README" | grep '^|' >"$w/rows.txt"
# the paragraphs of the whole README, each on one line
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); print }' "$README" >"$w/paras.txt"
# row <KEY> <default ERE> <what>: KEY is in the first cell of a Tuning row, and a later cell of that row has the default
row() {
	awk -F'|' -v k="\`$1\`" 'index($2, k) { print }' "$w/rows.txt" >"$w/row-$1"
	if [ ! -s "$w/row-$1" ]; then fail "T06-AC-9: the Tuning table has no row for $1"; return; fi
	pass "T06-AC-9: the Tuning table has a row for $1"
	[ -n "$2" ] || return 0
	if awk -F'|' '{ for (i = 3; i < NF; i++) print $i }' "$w/row-$1" | grep -qE -- "$2"; then pass "T06-AC-9: the $1 row's default is $3"; else fail "T06-AC-9: the $1 row's default is not $3"; fi
}
if [ -s "$w/rows.txt" ]; then pass "T06-AC-9: the README has a Tuning table"; else fail "T06-AC-9: the README has no Tuning table"; fi
row USAGE_PROBE '' ''
row USAGE_PROBE_AGE '(^|[^0-9])900([^0-9]|$)' 900
row USAGE_PROBE_EVERY '(^|[^0-9])300([^0-9]|$)' 300
row METERED '' ''
row SPEND_LIMIT_USD '' ''
row SPEND_UNKNOWN_USD '(^|[^0-9])1(\.00)?([^0-9]|$)' 1.00
row SPEND_RESERVE_USD '(^|[^0-9])1(\.00)?([^0-9]|$)' 1.00
row MAX_SESSIONS '' ''
row COOLDOWN '(^|[^0-9])300([^0-9]|$)' 300
if grep -qF 'capacities.json' "$README"; then pass "T06-AC-9: the README documents the capacity record, capacities.json"; else fail "T06-AC-9: the README never names capacities.json"; fi
if grep -iE 'capacities\.json' "$w/paras.txt" | grep -qiE 'profile'; then pass "T06-AC-9: the capacity record's paragraph speaks of the profiles"; else fail "T06-AC-9: no paragraph says capacities.json is the profiles' record"; fi
if grep -iE 'admission budget' "$w/paras.txt" | grep -iE 'provider' | grep -qiE '(cap|balance)'; then pass "T06-AC-13: a paragraph tells the admission budget from the provider's own cap or balance"; else fail "T06-AC-13: no paragraph tells the admission budget from the provider's own cap or balance"; fi
if grep -qiE 'admission budget' "$w/row-SPEND_LIMIT_USD" 2>/dev/null; then pass "T06-AC-13: the SPEND_LIMIT_USD row calls it the admission budget"; else fail "T06-AC-13: the SPEND_LIMIT_USD row does not call it the admission budget"; fi
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T06 README checks"
