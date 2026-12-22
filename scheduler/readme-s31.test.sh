#!/bin/sh
# S31 the market router (slice C): README.md's "Model policy" section names version 2 of models.json (`"version": 2`),
# every role including `difficult` (orchestrator, triage, pickup, tester, slice_reviewer, final_reviewer, implementer,
# difficult), the rung form (`{"tiers": [lo, hi], "effort"}`, the tiers 0 to 6 as a range, an effort among the five levels,
# a ladder of rungs, `difficult` with exactly one rung), the check against the catalog (`models.py check FILE --catalog
# CATALOG`; without --catalog a version 2 file is refused and the loop holds it; `models.py rung`) and the router's order
# (`router.py pick`: subscription models before metered, the subscription whose pool's most used window is least used
# first, metered by blended price cheapest first, catalog order on a tie, a pool the selection refuses passed over).
# Covers S31-AC-6. Every check is a line of its own, confined to the section, and the file runs to its end.
# S31_README may point at another README (a scratch copy) to run the checks against it.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S31
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=${S31_README:-$root/README.md}
# The section: a level-2 "Model policy" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Model policy *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
# Its blank-line separated paragraphs, one per line (newlines folded to spaces).
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); print }' "$w/sec.txt" >"$w/paras.txt" 2>/dev/null
SEP=$(printf '\001')
s() { grep -qF -- "$1" "$w/sec.txt" 2>/dev/null; }
# skey <key>: the section names that key as a token of its own, in backticks or JSON quotes.
skey() { grep -qE -- "(\`|\")$1(\`|\")" "$w/sec.txt" 2>/dev/null; }
# para <regex>...: one paragraph of the section matches every regex (case-insensitive).
para() {
	_p=$1
	shift
	for _a in "$@"; do _p=$_p$SEP$_a; done
	PATS=$_p awk 'BEGIN { n = split(ENVIRON["PATS"], p, "\001") }
		{ l = tolower($0); ok = 1; for (i = 1; i <= n; i++) if (l !~ tolower(p[i])) ok = 0; if (ok) found = 1 }
		END { exit !found }' "$w/paras.txt" 2>/dev/null
}
V2='"version": *2|version 2'
LVL='(^|[^a-z0-9_])'
LVE='([^a-z0-9_]|$)'

# 0: the section exists.
if [ -s "$w/sec.txt" ]; then pass "S31-AC-6: the README has a \"Model policy\" section with text"; else fail "S31-AC-6: the README has no \"Model policy\" section"; fi

# 1: version 2.
if grep -qE '"version": *2' "$w/sec.txt" 2>/dev/null; then
	pass "S31-AC-6: the section names \"version\": 2"
else
	fail "S31-AC-6: the section does not name \"version\": 2"
fi

# 2: every role, in a paragraph about version 2; difficult has exactly one rung.
for r in orchestrator triage pickup tester slice_reviewer final_reviewer implementer difficult; do
	if para "$V2" "(\`|\")$r(\`|\")"; then
		pass "S31-AC-6: a paragraph about version 2 names the role $r"
	else
		fail "S31-AC-6: no paragraph about version 2 names the role $r (in backticks or quotes)"
	fi
done
if para '`difficult`|"difficult"' 'exactly one rung|one rung|single rung|only one rung'; then
	pass "S31-AC-6: the section says difficult has exactly one rung"
else
	fail "S31-AC-6: the section does not say difficult has exactly one rung"
fi

# 3: the rung form.
if grep -qE '"tiers": *\[' "$w/sec.txt" 2>/dev/null; then
	pass "S31-AC-6: the section shows the rung form with \"tiers\": [lo, hi]"
else
	fail "S31-AC-6: the section does not show the rung form with \"tiers\": [lo, hi]"
fi
if para 'tiers' 'effort' "${LVL}low$LVE" "${LVL}medium$LVE" "${LVL}high$LVE" "${LVL}xhigh$LVE" "${LVL}max$LVE"; then
	pass "S31-AC-6: a paragraph gives a rung's tiers and an effort among low, medium, high, xhigh and max"
else
	fail "S31-AC-6: no paragraph gives a rung's tiers and an effort among low, medium, high, xhigh and max"
fi
if para 'tiers' '(^|[^0-9])0 ?(to|through|-|–|\.\.) ?6([^0-9]|$)' 'range'; then
	pass "S31-AC-6: a paragraph says the tiers are a range within 0 to 6"
else
	fail "S31-AC-6: no paragraph says the tiers are a range within 0 to 6"
fi
if para 'ladder' 'rungs' 'tiers'; then
	pass "S31-AC-6: a paragraph says a role's ladder is a list of rungs of tiers and an effort"
else
	fail "S31-AC-6: no paragraph says a role's ladder is a list of rungs of tiers and an effort"
fi

# 4: the check against the catalog.
if para 'models\.py check' '--catalog'; then
	pass "S31-AC-6: the section names models.py check with --catalog"
else
	fail "S31-AC-6: the section does not name models.py check with --catalog"
fi
if para 'catalog' 'rung' 'at least one|qualif|some' 'tier' 'effort'; then
	pass "S31-AC-6: the section says each rung needs a catalog model whose tier is in range and whose efforts include the effort"
else
	fail "S31-AC-6: the section does not say each rung needs a catalog model whose tier is in range and whose efforts include the effort"
fi
if para 'without' '--catalog|the catalog' 'version 2' 'hold|refus'; then
	pass "S31-AC-6: the section says a version 2 file without the catalog is refused and the loop holds it"
else
	fail "S31-AC-6: the section does not say a version 2 file without the catalog is refused and the loop holds it"
fi
if s 'models.py rung'; then pass "S31-AC-6: the section names models.py rung"; else fail "S31-AC-6: the section does not name models.py rung"; fi

# 5: the router and its order.
if s 'router.py pick'; then pass "S31-AC-6: the section names router.py pick"; else fail "S31-AC-6: the section does not name router.py pick"; fi
if para 'subscription' 'metered' 'before|first|ahead|ahead of'; then
	pass "S31-AC-6: the section says subscription models come before metered ones"
else
	fail "S31-AC-6: the section does not say subscription models come before metered ones"
fi
if para 'subscription' 'most[ -]used window' 'least[ -]used'; then
	pass "S31-AC-6: the section says the subscription whose pool's most used window is least used comes first"
else
	fail "S31-AC-6: the section does not say the subscription whose pool's most used window is least used comes first"
fi
if para 'metered' 'blended price' 'cheapest'; then
	pass "S31-AC-6: the section says metered models go by blended price, cheapest first"
else
	fail "S31-AC-6: the section does not say metered models go by blended price, cheapest first"
fi
if para 'tie' 'catalog.?s? order|order of the catalog|order in the catalog|catalog order'; then
	pass "S31-AC-6: the section says catalog order decides a tie"
else
	fail "S31-AC-6: the section does not say catalog order decides a tie"
fi
if para 'refus' 'pass(es|ed)? over|next candidate|skipp?e?d?|next model' 'pool'; then
	pass "S31-AC-6: the section says a pool the selection refuses is passed over"
else
	fail "S31-AC-6: the section does not say a pool the selection refuses is passed over"
fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S31 README checks"
