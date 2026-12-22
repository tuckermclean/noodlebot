#!/bin/sh
# S32 routed sessions (slice 4): README.md's "Model policy" section names the routed start (a version 2 policy and a
# valid catalog decide every session's model and pool; the start's status line names the model and the pool), the rung
# from failed starts (a unit's start k uses rung k, capped at the ladder's length; only failed starts count), the
# sideways move (a hard limit, a provider error or a model's refusal uses no start; the next start goes to another model
# of the same rung, never up; a refused model is held for its pool's COOLDOWN, 300 s by default, in
# state/model-holds.json), the wait (nothing eligible: one status-log line naming the role, the rung and each
# candidate's reason) and `route.json` (in the session's state folder: the pick, the pool as its `profile`; a version 2
# session gets no NOODLEBOT_MODELS, S24's dispatch rules use the frontmatter until S34; version 1 and no file are
# unchanged). Covers S32-AC-6. Every check is a line of its own, confined to the section, and the file runs to its end.
# S32_README may point at another README (a scratch copy) to run the checks against it.
set -u
here=$(cd "$(dirname "$0")" && pwd) || exit 1
root=$(dirname "$here")
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
w=$tmp/S32
mkdir -p "$w" || exit 1
fails=0
pass() { echo "PASS: $1"; }
fail() { echo "FAIL: $1"; fails=$((fails + 1)); }
README=${S32_README:-$root/README.md}
# The section: a level-2 "Model policy" heading up to the next level-2 heading.
awk '/^## /{ on = ($0 ~ /^## +Model policy *$/); next } on' "$README" >"$w/sec.txt" 2>/dev/null
# Its blank-line separated paragraphs, one per line (newlines folded to spaces).
awk 'BEGIN { RS = ""; ORS = "\n" } { gsub(/\n/, " "); print }' "$w/sec.txt" >"$w/paras.txt" 2>/dev/null
SEP=$(printf '\001')
# para <regex>...: one paragraph of the section matches every regex (case-insensitive).
para() {
	_p=$1
	shift
	for _a in "$@"; do _p=$_p$SEP$_a; done
	PATS=$_p awk 'BEGIN { n = split(ENVIRON["PATS"], p, "\001") }
		{ l = tolower($0); ok = 1; for (i = 1; i <= n; i++) if (l !~ tolower(p[i])) ok = 0; if (ok) found = 1 }
		END { exit !found }' "$w/paras.txt" 2>/dev/null
}
# chk <message> <regex>...: pass when one paragraph matches every regex.
chk() {
	_m=$1
	shift
	if para "$@"; then pass "S32-AC-6: $_m"; else fail "S32-AC-6: $_m"; fi
}

# 0: the section exists.
if [ -s "$w/sec.txt" ]; then pass "S32-AC-6: the README has a \"Model policy\" section with text"; else fail "S32-AC-6: the README has no \"Model policy\" section"; fi

# 1: the routed start.
chk "the section says a version 2 policy and a valid catalog decide every session's model and pool (the routed start)" \
	'routed start|router\.py start' 'version 2' 'valid catalog' 'decides?' 'every session|each session|all sessions' 'model' 'pool'
chk "the section says the start's status line names the model and the pool" \
	'status line' 'names? the model' 'pool'

# 2: the rung from failed starts.
chk "the section says a unit's start k uses rung k, capped at the ladder's length (the last rung)" \
	'start k[^.]*rung k' 'cap(ped)?[^.]*(length|last rung)|last rung' 'ladder'
chk "the section says only failed starts count towards the rung" \
	'only[^.]*failed starts?[^.]*count|only failed starts|failed starts? (alone|only)[^.]*count' 'rung'

# 3: the sideways move.
chk "the section says a hard limit, a provider error or a model's refusal uses no start" \
	'hard limit' 'provider error' 'refus' 'uses? no start|no start is (used|counted)|not counted|do(es)? not count'
chk "the section says the sideways move goes to another model of the same rung, never up" \
	'sideways' 'another model[^.]*same rung|same rung[^.]*another model' 'never (up|higher|to a higher|moves? up)|not (up|higher|to a higher)'
chk "the section says a refused model is held for its pool's COOLDOWN (300 s by default) in state/model-holds.json" \
	'model-holds\.json' 'cooldown' '300' 'held|hold' 'refus'

# 4: the wait.
chk "the section says that when nothing is eligible the unit waits with one status-log line" \
	'nothing is eligible|no candidate is eligible|none is eligible' 'wait' 'status[ -]log' 'one[^.]*line'
chk "the section says the wait line names the role, the rung and each candidate's reason" \
	'wait' 'line' 'names? the role' 'rung' 'each candidate' 'reason'

# 5: route.json.
chk "the section says route.json is written to the session's state folder with the pick" \
	'route\.json' 'state (folder|directory|dir)' 'written|writes' 'pick'
chk "the section says route.json carries the pool as its profile" \
	'route\.json' 'pool[^.]*`profile`|`profile`[^.]*pool' 'pick'
chk "the section says a version 2 session gets no NOODLEBOT_MODELS" \
	'version 2' 'session' 'route\.json' 'gets? no `?noodlebot_models|no `?noodlebot_models`? (is|are) (set|given)|without `?noodlebot_models'
chk "the section says S24's dispatch rules use the frontmatter until S34" \
	's24' 'dispatch' 'frontmatter' 's34' 'until'
chk "the section says version 1 and no file are unchanged" \
	'version 1' 'no file|without a file|no policy file' 'unchanged' 'route\.json'

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S32 README checks"
