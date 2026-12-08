#!/bin/sh
# Tests D27 (proportionate-tests), wording criteria D27-AC-1 to D27-AC-4: each rule is one sentence of the file it
# belongs to, one case per sentence (no mutation sweep: a case asserts the sentence).
#   D27-AC-1  plugin/skills/triage/SKILL.md section 2: five rules, each in a sentence of its own
#   D27-AC-2  plugin/skills/adopt/SKILL.md section 8: the planned nodes follow the triage skill's test-size and node-size rules
#   D27-AC-3  plugin/skills/node/SKILL.md step 1 (the tester's smallest test, the rework limit) and step 2 (the orchestrator)
#   D27-AC-4  AGENTS.md's Tests bullet names scheduler/loop*.test.sh as the end-to-end tests
#   sh plugin/skills/node/skill-d27.test.sh   (make test)
# D27_ROOT (default: this checkout) names the tree whose files are read; the test only reads.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=${D27_ROOT:-$(cd "$src/../../.." && pwd -P)}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
d="$tmp/D27"; mkdir -p "$d"
fails=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

# d27_sen <label> <file> <ere>...: one sentence of the file (joined, split at ". ", emphasis and backticks removed,
# lower-cased; the star of "loop*.test" is kept as "~") matches every ERE. An empty or missing file fails.
d27_sen() {
	s_l=$1; s_f=$2; shift 2
	printf '%s\n' "$@" >"$d/pats"
	if [ -s "$s_f" ] && awk '
		NR == FNR { P[++k] = $0; next }
		{ gsub(/loop[*][.]test/, "loop~.test"); gsub(/[*`]/, ""); gsub(/’/, "\047"); t = t " " tolower($0) }
		END {
			t = t " "
			gsub(/e[.]g[.]/, "for example", t); gsub(/i[.]e[.]/, "that is", t)
			n = split(t, S, /[.] /)
			for (i = 1; i <= n; i++) {
				s = S[i]
				good = 1; for (p = 1; p <= k; p++) if (s !~ P[p]) { good = 0; break }
				if (good) exit 0
			}
			exit 1 }' "$d/pats" "$s_f"; then ok "$s_l"; else bad "$s_l"; fi
}
# d27_sec <file> <heading-regex> <out>: the "## " section of the file whose heading (lower-cased) matches.
d27_sec() { : >"$3"; [ -f "$1" ] && awk -v re="$2" '/^## / { if (on) exit; if (tolower($0) ~ re) on = 1 } on { print }' "$1" >"$3"; }
# d27_unit <file> <start-ere> <stop-ere> <out>: from the first line matching the start up to (not including) the next
# line matching the stop.
d27_unit() { : >"$4"; [ -f "$1" ] && awk -v re="$2" -v stop="$3" '!on && $0 ~ re { on = 1; print; next } on && $0 ~ stop { exit } on { print }' "$1" >"$4"; }
# d27_found <label> <file>: the section was found (not empty).
d27_found() { if [ -s "$2" ]; then ok "$1"; else bad "$1"; fi; }

d27_sec "$root/plugin/skills/triage/SKILL.md" '^## 2[.]' "$d/tri2.md"
d27_sec "$root/plugin/skills/adopt/SKILL.md" '^## 8[.]' "$d/ado8.md"
d27_sec "$root/plugin/skills/node/SKILL.md" '^## 1[.]' "$d/node1.md"
d27_sec "$root/plugin/skills/node/SKILL.md" '^## 2[.]' "$d/node2.md"
d27_unit "$root/AGENTS.md" '^- [*][*]Tests:[*][*]' '^- [*][*]' "$d/tests.md"

neg='(^|[^a-z])(no|not|never|without)[^a-z]'

# D27-AC-1: section 2 of the triage skill, five rules, each in a sentence of its own.
d27_found "D27-AC-1: section 2 of the triage skill is found" "$d/tri2.md"
d27_sen "D27-AC-1: a criterion's Verify prefers a unit test of the deterministic function or script it changes" "$d/tri2.md" \
	'verify' 'prefer|first|rather than' 'unit test' 'deterministic' 'function|script'
d27_sen "D27-AC-1: a node gets at most one end-to-end case, for the wiring, unless a criterion can only be seen end to end, and the spec says why" "$d/tri2.md" \
	'end.to.end' '(at most|no more than|only) one' 'wiring' 'unless|except|only when|only where' 'why|reason'
d27_sen "D27-AC-1: a wording or text check asserts the sentence, with no mutation sweep or mutant prototyping" "$d/tri2.md" \
	'(wording|text) check' 'sentence' "$neg[^.]*mutation sweep|mutation sweeps?[^.]*(not|never)" 'mutant'
d27_sen "D27-AC-1: a new node is sized M or smaller, and one the triage would size L is split into nodes that each ship something usable" "$d/tri2.md" \
	'new node' '(sized?|size) m|m or smaller' '(^|[^a-z])l([^a-z]|$)|large' 'split' 'usable'
d27_sen "D27-AC-1: the rules apply to new and revised specs, and merged specs are not rewritten to them" "$d/tri2.md" \
	'apply|applies' 'new|adds?' 'revis|amend' 'merged' '(not|never|no)[a-z ,]*rewrit'

# D27-AC-2: section 8 of the adopt skill applies the triage skill's test-size and node-size rules to the planned nodes.
d27_found "D27-AC-2: section 8 of the adopt skill is found" "$d/ado8.md"
d27_sen "D27-AC-2: the planned nodes and criteria follow the triage skill's test-size and node-size rules" "$d/ado8.md" \
	'triage' 'test.size' 'node.size' 'follow|apply|applies' 'planned node|nodes|criteria'
d27_sen "D27-AC-2: the rules named include a unit test first" "$d/ado8.md" 'unit test' 'first|prefer'
d27_sen "D27-AC-2: the rules named include at most one end-to-end case" "$d/ado8.md" 'end.to.end' '(at most|no more than|only) one'
d27_sen "D27-AC-2: the rules named include no mutation sweep of wording checks" "$d/ado8.md" \
	"$neg[^.]*mutation sweep|mutation sweeps?[^.]*(not|never)" 'wording|text'
d27_sen "D27-AC-2: the rules named include size M or smaller" "$d/ado8.md" '(sized?|size) m|m or smaller'

# D27-AC-3: step 1 (the brief) and step 2 (the orchestrator's choice) of the node skill.
d27_found "D27-AC-3: step 1 of the node skill is found" "$d/node1.md"
d27_sen "D27-AC-3: step 1 tells the tester to write the smallest test that pins each criterion" "$d/node1.md" \
	'tester' 'smallest test' 'pins?' 'criterion'
d27_sen "D27-AC-3: step 1 says a unit-level case comes first" "$d/node1.md" 'unit' 'first|before' 'case|test'
d27_sen "D27-AC-3: step 1 says an end-to-end case only where the criterion's Verify names one" "$d/node1.md" \
	'end.to.end' 'only' 'verify' 'names?'
d27_sen "D27-AC-3: step 1 says no mutation sweep or mutant prototyping of a wording check" "$d/node1.md" \
	"$neg[^.]*mutation sweep|mutation sweeps?[^.]*(not|never)" 'mutant' 'wording|text'
d27_sen "D27-AC-3: step 1 says a RED that needs more than one rework goes back as blocked" "$d/node1.md" \
	'more than one' 'rework' 'blocked|return|report'
d27_sen "D27-AC-3: step 1 says the blocked return carries the failing output and a proposal" "$d/node1.md" \
	'blocked' 'failing output' 'proposal'
d27_sen "D27-AC-3: step 1 says the tester does not iterate" "$d/node1.md" \
	'instead of iterat|(not|never|no)[a-z ,]*iterat|iterat[a-z]*[^.]*(not|never)' 'rework|red'
d27_found "D27-AC-3: step 2 of the node skill is found" "$d/node2.md"
d27_sen "D27-AC-3: step 2 says the orchestrator, on blocked, dispatches a new tester with the report or the proposal" "$d/node2.md" \
	'blocked' 'new tester' 'report|proposal|failing output'
d27_sen "D27-AC-3: step 2 says the orchestrator, on blocked, dispatches a new tester or goes to step 7" "$d/node2.md" \
	'blocked' 'new tester' 'step 7'

# D27-AC-4: AGENTS.md's Tests bullet names scheduler/loop*.test.sh as the end-to-end tests.
d27_found "D27-AC-4: AGENTS.md's Tests bullet is found" "$d/tests.md"
d27_sen "D27-AC-4: the Tests bullet names scheduler/loop*.test.sh as this repository's end-to-end tests" "$d/tests.md" \
	'end.to.end' 'scheduler/loop~[.]test[.]sh'

if [ "$fails" -ne 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
