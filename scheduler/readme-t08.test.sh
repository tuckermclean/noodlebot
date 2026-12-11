#!/bin/sh
# T08 monthly-budget: README.md's Tuning table row for MONTHLY_USD, the budget file and the sentence that only the owner sets or
# raises it (T08-AC-5). Every missing piece is a FAIL line of its own; the file runs to its end. Only keys and the facts below
# are pinned, no other prose.
# Interface these cases pin: the level-3 heading "### Tuning" holds the table; `MONTHLY_USD` is in the first cell of a row of that
# table; a README paragraph that is not a table (or that row itself) names the budget file (`~/.config/noodlebot/budget`) or
# MONTHLY_USD and holds the words "only the owner" and one of "sets", "set", "raise", "raises" (any case), and a README paragraph
# or that row names the file's path `.config/noodlebot/budget`.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/T08
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
awk '/^#{1,3} /{ on = ($0 ~ /^### +Tuning/); next } on' "$README" | grep '^|' >"$w/rows.txt"
awk -F'|' 'index($2, "`MONTHLY_USD`") { print }' "$w/rows.txt" >"$w/row"
# the places a sentence may be: the MONTHLY_USD row, and each paragraph of the README that is not a table, each on one line
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); if ($0 !~ /^\|/) print }' "$README" >"$w/paras.txt"
cat "$w/row" "$w/paras.txt" >"$w/places.txt"
if [ -s "$w/rows.txt" ]; then pass "T08-AC-5: the README has a Tuning table"; else fail "T08-AC-5: the README has no Tuning table"; fi
if [ -s "$w/row" ]; then pass "T08-AC-5: the Tuning table has a row for MONTHLY_USD"; else fail "T08-AC-5: the Tuning table has no row for MONTHLY_USD"; fi
if grep -qE 'MONTHLY_USD|\.config/noodlebot/budget' "$w/places.txt" && grep -E 'MONTHLY_USD|\.config/noodlebot/budget' "$w/places.txt" | grep -qi 'only the owner'; then
	pass "T08-AC-5: a paragraph (or the MONTHLY_USD row) naming the budget says only the owner"
else fail "T08-AC-5: no paragraph or MONTHLY_USD row that names MONTHLY_USD or the budget file says 'only the owner'"; fi
if grep -E 'MONTHLY_USD|\.config/noodlebot/budget' "$w/places.txt" | grep -i 'only the owner' | grep -qiE '(^|[^a-z])(sets?|raises?)([^a-z]|$)'; then
	pass "T08-AC-5: the sentence says the owner sets or raises it"
else fail "T08-AC-5: no paragraph or MONTHLY_USD row says only the owner sets or raises the budget"; fi
if grep -qF '.config/noodlebot/budget' "$w/places.txt"; then pass "T08-AC-5: the README names the budget file, ~/.config/noodlebot/budget"; else fail "T08-AC-5: the README never names the budget file, ~/.config/noodlebot/budget"; fi
if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all T08 README checks"
