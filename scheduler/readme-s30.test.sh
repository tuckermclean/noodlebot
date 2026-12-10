#!/bin/sh
# S30 the model catalog (slice 3): README.md's "Model catalog" section, right after "Model policy", names the file
# ~/.config/noodlebot/catalog.json, every key (version, models, token_mix and per model name, pool, model, efforts, tier,
# cost, input_usd_per_mtok, output_usd_per_mtok, the word subscription), the efforts levels, the tiers 0 to 6 as the owner's
# provisional ranking, both cost forms and token_mix, `catalog.py check` and `catalog.py list`, the hold (an invalid catalog
# holds new starts, running sessions go on, the fixed file starts at the next tick), that a pool is an inference profile and
# a model's harness is its pool's (HARNESS), and that without the file nothing changes. Covers S30-AC-4. Every check is a
# line of its own, confined to the section, and the file runs to its end.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S30
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=$root/README.md
# The section: a level-2 "Model catalog" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Model catalog *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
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

# 0: the section exists, right after "Model policy".
if [ -s "$w/sec.txt" ]; then pass "S30-AC-4: the README has a \"Model catalog\" section with text"; else fail "S30-AC-4: the README has no \"Model catalog\" section"; fi
grep -E '^## ' "$README" 2>/dev/null | awk '/^## +Model policy *$/ { p = NR } /^## +Model catalog *$/ { c = NR } END { exit !(p && c == p + 1) }'
if [ $? -eq 0 ]; then
	pass "S30-AC-4: the \"Model catalog\" section comes right after \"Model policy\""
else
	fail "S30-AC-4: the \"Model catalog\" section does not come right after \"Model policy\""
fi

# 1: the file.
if s '~/.config/noodlebot/catalog.json'; then
	pass "S30-AC-4: the section names the file ~/.config/noodlebot/catalog.json"
else
	fail "S30-AC-4: the section does not name the file ~/.config/noodlebot/catalog.json"
fi

# 2: every key, as a token of its own inside the section.
for k in version models token_mix name pool model efforts tier cost input_usd_per_mtok output_usd_per_mtok; do
	if skey "$k"; then pass "S30-AC-4: the section names the key $k"; else fail "S30-AC-4: the section does not name the key $k (in backticks or quotes)"; fi
done
if para 'cost' '`subscription`|"subscription"'; then
	pass "S30-AC-4: the section names the cost form subscription"
else
	fail "S30-AC-4: the section does not name the cost form subscription"
fi

# 3: the efforts levels.
if para 'efforts' '(^|[^a-z0-9_])low([^a-z0-9_]|$)' '(^|[^a-z0-9_])medium([^a-z0-9_]|$)' '(^|[^a-z0-9_])high([^a-z0-9_]|$)' '(^|[^a-z0-9_])xhigh([^a-z0-9_]|$)' '(^|[^a-z0-9_])max([^a-z0-9_]|$)'; then
	pass "S30-AC-4: a paragraph names efforts and its levels low, medium, high, xhigh and max"
else
	fail "S30-AC-4: no paragraph names efforts and its levels low, medium, high, xhigh and max"
fi

# 4: the tiers 0 to 6, the owner's provisional ranking.
if para 'tier' '(^|[^0-9])0 (to|through|-) 6([^0-9]|$)'; then
	pass "S30-AC-4: a paragraph names the tiers 0 to 6"
else
	fail "S30-AC-4: no paragraph names the tiers 0 to 6"
fi
if para 'tier' 'provisional' 'owner' 'ranking'; then
	pass "S30-AC-4: the tiers are called the owner's provisional ranking"
else
	fail "S30-AC-4: the tiers are not called the owner's provisional ranking"
fi

# 5: both cost forms and token_mix.
if para 'cost' 'subscription' 'per million tokens' 'input_usd_per_mtok' 'output_usd_per_mtok'; then
	pass "S30-AC-4: a paragraph gives both cost forms, subscription and a price per million tokens (input_usd_per_mtok, output_usd_per_mtok)"
else
	fail "S30-AC-4: no paragraph gives both cost forms, subscription and a price per million tokens (input_usd_per_mtok, output_usd_per_mtok)"
fi
if para 'token_mix' 'input' 'output' 'metered'; then
	pass "S30-AC-4: a paragraph says token_mix holds the input and output share and is needed when a model is metered"
else
	fail "S30-AC-4: no paragraph says token_mix holds the input and output share and is needed when a model is metered"
fi

# 6: the check, the list, the hold.
if s 'catalog.py check'; then pass "S30-AC-4: the section names catalog.py check"; else fail "S30-AC-4: the section does not name catalog.py check"; fi
if s 'catalog.py list'; then pass "S30-AC-4: the section names catalog.py list"; else fail "S30-AC-4: the section does not name catalog.py list"; fi
if para 'invalid' 'no new session|no new start|holds? new' 'start'; then
	pass "S30-AC-4: the section says an invalid catalog holds new starts"
else
	fail "S30-AC-4: the section does not say an invalid catalog holds new starts"
fi
if para 'invalid' 'running sessions go on'; then
	pass "S30-AC-4: the section says running sessions go on"
else
	fail "S30-AC-4: the section does not say running sessions go on"
fi
if para 'status log' 'first problem'; then
	pass "S30-AC-4: the section says the status log gets a line naming the file and its first problem"
else
	fail "S30-AC-4: the section does not say the status log gets a line naming the file and its first problem"
fi
if para 'fix' 'next tick'; then
	pass "S30-AC-4: the section says the fixed file starts the waiting work at the next tick"
else
	fail "S30-AC-4: the section does not say the fixed file starts the waiting work at the next tick"
fi

# 7: a pool is an inference profile; a model's harness is its pool's.
if para 'pool' 'inference profile'; then
	pass "S30-AC-4: the section says a pool is an inference profile"
else
	fail "S30-AC-4: the section does not say a pool is an inference profile"
fi
if para 'harness' 'pool' '(^|[^a-z0-9_])harness([^a-z0-9_]|$)' "model's|models'|model is|its pool"; then
	pass "S30-AC-4: the section says a model's harness is its pool's"
else
	fail "S30-AC-4: the section does not say a model's harness is its pool's"
fi
if s 'HARNESS'; then pass "S30-AC-4: the section names the HARNESS key"; else fail "S30-AC-4: the section does not name the HARNESS key"; fi

# 8: without the file nothing changes.
if para 'without' 'catalog.json|file' 'nothing changes'; then
	pass "S30-AC-4: the section says that without the file nothing changes"
else
	fail "S30-AC-4: the section does not say that without the file nothing changes"
fi

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S30 README checks"
