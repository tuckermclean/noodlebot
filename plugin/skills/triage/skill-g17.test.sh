#!/bin/sh
# Tests G17-AC-4: the feedback modes begin by merging the default branch as the update modes do, and the update modes say
# when the loop runs an update. A text check, one case per sentence (no mutation sweep).
#   triage SKILL.md section 5: step 0 merges origin/main (merge commit, both sides kept, renumbering, checker, resolution
#     review of a conflicted merge before any push); a conflict needing a judgment or a second rejection drops the merge
#     (git merge --abort / git reset --hard origin/<branch>), goes to QUESTION.md, and the feedback is applied without it
#   triage SKILL.md section 4: the loop runs an update only for a PR approved at its head with nothing outstanding
#   adopt SKILL.md section 9: the --feedback bullet begins with the same merge; the --update bullet says the same as triage 4
#   sh plugin/skills/triage/skill-g17.test.sh   (make test)
# G17_ROOT (default: this checkout) names the tree whose files are read; the test only reads.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=${G17_ROOT:-$(cd "$src/../../.." && pwd -P)}
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
d="$tmp/G17"; mkdir -p "$d"
fails=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

# g17_sen <label> <file> <ere>...: one sentence of the file (joined, split at ". ", emphasis and backticks removed,
# lower-cased) matches every ERE. An empty or missing file fails.
g17_sen() {
	s_l=$1; s_f=$2; shift 2
	printf '%s\n' "$@" >"$d/pats"
	if [ -s "$s_f" ] && awk '
		NR == FNR { P[++k] = $0; next }
		{ gsub(/[*`]/, ""); gsub(/’/, "\047"); t = t " " tolower($0) }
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
# g17_sec <file> <heading-regex> <out>: the "## " section of the file whose heading (lower-cased) matches.
g17_sec() { : >"$3"; [ -f "$1" ] && awk -v re="$2" '/^## / { if (on) exit; if (tolower($0) ~ re) on = 1 } on { print }' "$1" >"$3"; }
# g17_unit <file> <start-ere> <stop-ere> <out>: from the first line matching the start up to (not including) the next
# line matching the stop.
g17_unit() { : >"$4"; [ -f "$1" ] && awk -v re="$2" -v stop="$3" '!on && $0 ~ re { on = 1; print; next } on && $0 ~ stop { exit } on { print }' "$1" >"$4"; }
# g17_found <label> <file>: the text was found (not empty).
g17_found() { if [ -s "$2" ]; then ok "$1"; else bad "$1"; fi; }

tri=$root/plugin/skills/triage/SKILL.md
ado=$root/plugin/skills/adopt/SKILL.md
g17_sec "$tri" '^## 5[.]' "$d/tri5.md"
g17_sec "$tri" '^## 4[.]' "$d/tri4.md"
# the first numbered step of section 5 (its lines up to step 1), if it is step 0
awk 'f && /^[0-9]+[.]/ { exit } /^[0-9]+[.]/ { if ($0 !~ /^0[.]/) exit; f = 1 } f { print }' "$d/tri5.md" >"$d/tri5-0.md"
g17_unit "$ado" '^- [*][*]`--feedback' '^- [*][*]|^Both modes' "$d/ado-fb.md"
g17_unit "$ado" '^- [*][*]`--update' '^- [*][*]' "$d/ado-up.md"

# --- triage section 5: step 0 merges main before the feedback is applied
g17_found "G17-AC-4: the first numbered step of triage section 5 is step 0" "$d/tri5-0.md"
g17_sen "G17-AC-4: triage 5 step 0 merges origin/main as a merge commit, as section 4 does" "$d/tri5-0.md" \
	'merg' 'origin/main' 'merge commit' 'section 4|update'
g17_sen "G17-AC-4: triage 5 step 0 keeps both sides where a conflict needs no judgment" "$d/tri5-0.md" \
	'both sides' 'judgment'
g17_sen "G17-AC-4: triage 5 step 0 renumbers a clashing new ID" "$d/tri5-0.md" 'renumber' '(^|[^a-z])id'
g17_sen "G17-AC-4: triage 5 step 0 reruns the checker until PROBLEMS 0" "$d/tri5-0.md" 'checker' 'problems 0'
g17_sen "G17-AC-4: triage 5 step 0 sends a conflicted merge through the resolution review before any push" "$d/tri5-0.md" \
	'resolution review' 'conflict' 'before' 'push'
g17_sen "G17-AC-4: triage 5 step 0 drops the merge (git merge --abort or git reset --hard origin/<branch>) when a conflict needs a judgment" "$d/tri5-0.md" \
	'judgment' 'merge --abort|reset --hard origin/'
g17_sen "G17-AC-4: triage 5 step 0 drops the merge on a second rejection by the resolution review" "$d/tri5-0.md" \
	'second|twice' 'reject' 'merge --abort|reset --hard origin/'
g17_sen "G17-AC-4: triage 5 step 0 sends the conflicting files to QUESTION.md" "$d/tri5-0.md" 'question[.]md' 'conflicting files|files'
g17_sen "G17-AC-4: triage 5 step 0 applies the feedback without the merge once it is dropped" "$d/tri5-0.md" \
	'feedback' 'applied|apply' 'without (the|a) merge|without merging|no merge'

# --- triage section 4: when the loop runs an update
g17_found "G17-AC-4: section 4 of the triage skill is found" "$d/tri4.md"
g17_sen "G17-AC-4: triage 4 says the loop runs an update only for a PR approved at its head with nothing outstanding" "$d/tri4.md" \
	'loop' 'only' 'approved' 'head' 'outstanding'

# --- adopt section 9: --feedback begins with the merge, --update says when the loop runs it
g17_found "G17-AC-4: the --feedback bullet of adopt section 9 is found" "$d/ado-fb.md"
g17_sen "G17-AC-4: adopt --feedback begins with merging origin/<default branch> as --update does (merge commit)" "$d/ado-fb.md" \
	'first|begin|start' 'merg' 'default branch|origin/main' 'merge commit|--update'
g17_sen "G17-AC-4: adopt --feedback renumbers a clashing ID after the merge" "$d/ado-fb.md" 'merg' 'renumber'
g17_sen "G17-AC-4: adopt --feedback sends a conflicted merge through the resolution review before any push" "$d/ado-fb.md" \
	'resolution review' 'conflict' 'push'
g17_sen "G17-AC-4: adopt --feedback drops the merge (git merge --abort or git reset --hard origin/<branch>) when a conflict needs a judgment" "$d/ado-fb.md" \
	'merg' 'judgment' 'merge --abort|reset --hard origin/'
g17_sen "G17-AC-4: adopt --feedback applies the feedback without the merge once it is dropped" "$d/ado-fb.md" \
	'feedback' 'applied|apply' 'without (the|a) merge|without merging|no merge'
g17_sen "G17-AC-4: adopt --feedback runs --update's checks after the merge" "$d/ado-fb.md" 'after the merge' 'check'
g17_sen "G17-AC-4: adopt --feedback sends a conflict that needs a judgment to QUESTION.md" "$d/ado-fb.md" 'judgment' 'question[.]md'
g17_found "G17-AC-4: the --update bullet of adopt section 9 is found" "$d/ado-up.md"
g17_sen "G17-AC-4: adopt --update says the loop runs it only for a PR approved at its head with nothing outstanding" "$d/ado-up.md" \
	'loop' 'only' 'approved' 'head' 'outstanding'

if [ "$fails" -ne 0 ]; then echo "$fails failed"; exit 1; fi
echo "all passed"
