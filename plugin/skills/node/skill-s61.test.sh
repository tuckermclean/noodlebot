#!/bin/sh
# Tests S61-AC-4: the orchestrator's rules for role rungs, refused, unlaunched and startup-failed role requests.
#   plugin/skills/node/SKILL.md      the sentences of Change 3
#   plugin/skills/triage/SKILL.md    the resolution review: own ladder per role, no repeated rejected step, the node
#   plugin/skills/adopt/SKILL.md     skill's rules apply
#   scheduler/unattended*.md         the same three, in every template that states the role request rule
# Method (as skill-s34.test.sh): one statement within one sentence per check. A sentence is cut at ". " (emphasis and
# backticks removed, lower-cased); a check passes when one sentence matches every pattern; a pattern starting with "!"
# must not match that sentence. The test only reads.
#   sh plugin/skills/node/skill-s61.test.sh
# The scratch folder is not used: a test file must stop when it cannot make one (scratch-guard.test.sh, D12-AC-3).
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=$(cd "$src/../../.." && pwd -P)
nsk="$root/plugin/skills/node/SKILL.md"
tsk="$root/plugin/skills/triage/SKILL.md"
ask="$root/plugin/skills/adopt/SKILL.md"
fails=0
total=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

# sen <label> <file> <ere>...: one sentence of the file matches every ERE (a leading "!" negates).
sen() {
	s_l=$1; s_f=$2; shift 2
	total=$((total + 1))
	s_pats=$(printf '%s\n' "$@")
	if [ -s "$s_f" ] && awk -v pats="$s_pats" '
		BEGIN { k = split(pats, P, "\n") }
		{ gsub(/[*`]/, ""); t = t " " tolower($0) }
		END {
			gsub(/e[.]g[.]/, "for example", t); gsub(/i[.]e[.]/, "that is", t)
			n = split(t, S, /[.] /)
			for (i = 1; i <= n; i++) {
				s = S[i]
				good = 1
				for (p = 1; p <= k; p++) {
					if (substr(P[p], 1, 1) == "!") { if (s ~ substr(P[p], 2)) { good = 0; break } }
					else if (s !~ P[p]) { good = 0; break }
				}
				if (good) exit 0
			}
			exit 1 }' "$s_f"; then ok "$s_l"; else bad "$s_l"; fi
}

n() { l=$1; shift; sen "S61-AC-4: the node skill says $l" "$nsk" "$@"; }
never='(never|not)'

# --- each role its own ladder ---
n "each role has its own ladder" '(each|every) role has its own ladder'
n "before a request above rung 1 the orchestrator runs ladder --role for that role" \
	'before' 'above rung 1' 'ladder --role <(that )?role>'
n "the implementer's number is the implementer's budget only" \
	'implementer.s (number|length)' 'implementer.s budget only|only the implementer.s budget'

# --- past the last rung ---
n "no rung past a ladder's last is asked" 'no rung (past|above|beyond) (a|the) ladder.s last( rung)? is (ever )?asked'
n "what follows the last rung is the one difficult request at rung 1 with the same agent and guard role, else step 7" \
	'last rung' 'difficult' 'rung 1' 'same agent' 'guard role' 'where the skill calls for it' 'otherwise' 'step 7'
n "a difficult request for a tester or a reviewer is no implementer attempt" \
	'difficult' 'tester' 'reviewer' '(is no|is not an?|not count as an) implementer attempt'

# --- a refused start ---
n "a rejected step is not repeated: a refused start used no rung and no attempt and the call is not made again at once" \
	'refused start' 'no rung' 'no attempt' 'same call is never (made|repeated)[a-z ]* at once'
n "a bad argument or an unreadable prompt file is corrected first" \
	'bad argument' 'unreadable prompt file' '(corrected|fixed) first'
n "after a refused rung or an unavailable policy the orchestrator first runs ladder --role" \
	'after' 'refused rung' 'unavailable policy' 'first runs? ladder --role'
n "a rung the ladder does not have is never asked again and the next request is the step the rules allow" \
	'rung the ladder does not have' 'never asked again' 'next request' 'step' '(these )?rules allow'
n "when the policy or the next allowed step cannot be established the run goes to step 7" \
	'policy' 'next allowed step' 'cannot be established' 'step 7'

# --- a published request that never launched ---
n "an eligible review stopped before launch (no route, or only refused, limit or error routes) uses no rung and no attempt" \
	'published request' 'rung the ladder has' 'no route' 'stopped before launch' 'refused' 'limit' 'error' \
	'no rung' 'no attempt'
n "that request is asked again at the same rung, a review by a new session, after the same ladder check" \
	'asked again at the same rung' 'review' 'new session' 'ladder( --role)?[^,]* check|same check'
n "a published request whose rung the ladder does not have used none either and is never asked again" \
	'published request' 'rung the ladder does not have' 'used (none|no rung)' 'never asked again'

# --- a startup failure ---
n "a startup failure is told by the shell's error in session.stderr and no harness output in session.jsonl" \
	'startup failure' 'roles/<n>/session[.]stderr' 'shell.s error' 'could not execute' 'runner' 'harness' \
	'argument list too long' '#506' 'session[.]jsonl' 'no harness output'
n "a startup failure used no rung and no attempt" '(it|startup failure)' 'used no rung and no attempt' \
	'!refused start|published request'
n "a startup-failed request is not made again and the run goes to step 7 naming the error" \
	'same request would fail' "$never made again" 'step 7' 'naming the error'

# --- launched, and not established ---
n "a launched run is one whose session.jsonl holds the harness's output" \
	'launched run' 'session[.]jsonl' 'holds the harness.s output'
n "a launched review without a verdict keeps the rule of one rung up, or difficult from the last rung" \
	'launched review' 'no verdict|without a verdict' 'keeps' 'one rung up' 'difficult' 'last rung'
n "a route alone does not show a launch and an empty log alone does not show that none happened" \
	'route alone does not show a launch' 'empty log alone does not show' 'none happened|no launch'
n "a run that shows neither (a route, no report, neither evidence) goes to step 7" \
	'a route' 'no report' 'neither' 'step 7'
n "waiting and sideways moves stay as they are and no rule adds a retry" \
	'waiting' 'sideways' 'stay as they are' 'no rule[a-z ]* adds a retry'

# --- triage, adopt and the session templates ---
spread() {
	b=${1#"$root"/}
	sen "S61-AC-4: $b says each role's rungs are counted by its own ladder" "$1" \
		'(each|every) role.s rungs are counted by its own ladder'
	sen "S61-AC-4: $b says a rejected step is not repeated" "$1" \
		'rejected step is (not|never) repeated'
	sen "S61-AC-4: $b says the node skill's rules for refused, unlaunched and startup-failed requests apply" "$1" \
		'node skill.s rules' 'refused' 'unlaunched' 'startup.failed' 'requests?' 'appl(y|ies)'
}
spread "$tsk"
spread "$ask"
tpl_n=0
for f in "$root"/scheduler/unattended*.md; do
	grep -q '^- Role requests:' "$f" || continue
	tpl_n=$((tpl_n + 1))
	spread "$f"
done
total=$((total + 1))
if [ "$tpl_n" -ge 7 ]; then ok "S61-AC-4: at least seven session templates state the role request rule"
else bad "S61-AC-4: expected at least seven templates that state the role request rule, found $tpl_n"; fi

if [ "$fails" -gt 0 ]; then echo "$fails of $total checks failed"; exit 1; fi
echo "all $total checks passed"
