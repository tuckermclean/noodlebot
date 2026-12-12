#!/bin/sh
# Tests S34-AC-1 .. S34-AC-5: the wording of routed dispatch, its rungs, its difficult attempt, S24's rules without a
# role request command, and its spread to triage, adopt and the session templates.
#   plugin/skills/node/SKILL.md      the routed dispatch (a role request with its role, rung, agent and prompt, then
#                                    wait --id until a result; a waiting or running answer is never a failure); the rungs
#                                    (implementer attempt k is rung k, the budget is the implementer ladder's length from
#                                    ladder --role implementer, a new tester after blocked or an invalid RED and a reviewer
#                                    with no verdict take the next rung, another model of a rung is a sideways move and
#                                    not a new attempt); the difficult request after a role's last rung, with the same
#                                    agent and history, then step 7; S24's budget and dispatch sentences scoped by "no
#                                    role request command"; the ten rows of Change 5's table
#   plugin/skills/triage/SKILL.md    update step 4's resolution review: the routed sentence
#   plugin/skills/adopt/SKILL.md     the resolution review: the routed sentence
#   scheduler/unattended*.md         each template that repeats a dispatch names $NOODLEBOT_ROLES as the role request
#                                    command and turns each role dispatch into a role request waited on
# Method (as ladder.test.sh): one statement within one sentence per check. A sentence is cut at ". " (emphasis and
# backticks removed, lower-cased); a check passes when one sentence matches every pattern; a pattern starting with "!"
# must not match that sentence.
# Neutral text: the skills are under plugin/, where frozen scans forbid the harness tool name "Agent tool" and (for
# the node and adopt skills) the word noodlebot outside noodlebot: and .noodlebot/. So the skills say "the role request
# command the run names" for the owner's variable, and the guard checks below show the neutral rule. The session
# templates are outside plugin/ and may (and must) name $NOODLEBOT_ROLES.
# S34_ROOT (default: this checkout) names the tree read; the test only reads.
#   sh plugin/skills/node/skill-s34.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=${S34_ROOT:-$(cd "$src/../../.." && pwd -P)}
nsk="$root/plugin/skills/node/SKILL.md"
tsk="$root/plugin/skills/triage/SKILL.md"
ask="$root/plugin/skills/adopt/SKILL.md"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
total=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

# s34_sen <label> <file> <ere>...: one sentence of the file matches every ERE (a leading "!" negates).
s34_sen() {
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

for f in "$nsk" "$tsk" "$ask"; do
	[ -f "$f" ] || { bad "S34: ${f#$root/} is missing"; echo "$fails failed"; exit 1; }
done

nrc='(no|without) (a |the )?role request command'

# --- Neutral text (guards; the frozen scans of R02-AC-2, G02-AC-4 and A01-AC-1 stay satisfiable): no skill names the
# harness tool, and no skill names the owner's role request variable (say "the role request command the run names") ---
for sk in "$nsk:node" "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	total=$((total + 1))
	if grep -qi 'agent tool' "$f"; then bad "S34-AC-1: the $nm skill names the harness tool (Agent tool); say a role request"
	else ok "S34-AC-1: the $nm skill does not name the harness tool (Agent tool)"; fi
	total=$((total + 1))
	if sed -e 's/noodlebot:/PLUGIN:/g' -e 's#[.]noodlebot/#.CONF/#g' "$f" | grep -qi 'noodlebot_roles'; then
		bad "S34-AC-1: the $nm skill names the role request variable; say the role request command the run names"
	else ok "S34-AC-1: the $nm skill names no role request variable; it is the role request command the run names"; fi
done

# --- Change 1: the routed dispatch (S34-AC-1) ---
s34_sen "S34-AC-1: with the role request command every role dispatch is a role request starting with its role, rung, agent and prompt file" "$nsk" \
	'role request command' '(every|each) (role )?dispatch' 'start --role' '--rung' '--agent' '--prompt.file'
s34_sen "S34-AC-1: the role request is waited on with wait --id until it has a result" "$nsk" \
	'role request' 'wait --id' 'result'
s34_sen "S34-AC-1: a waiting or running answer is waited through and is never a failure" "$nsk" \
	'waiting' 'running' '(not|never)' 'fail'
s34_sen "S34-AC-1: the prompt is the one the dispatch would otherwise get" "$nsk" \
	'prompt' 'otherwise' 'dispatch|agent'

# --- Change 2: the rungs (S34-AC-2) ---
s34_sen "S34-AC-2: the slice budget is the implementer ladder's length from ladder --role implementer" "$nsk" \
	'budget' 'ladder' 'ladder --role implementer' 'length|number of rungs'
s34_sen "S34-AC-2: the implementer's attempt k is the role request at rung k" "$nsk" \
	'implementer' 'attempt [kni]([ ,:]|$)' 'rung [kni]([ ,.:]|$)' 'role request'
s34_sen "S34-AC-2: a new tester after blocked or an invalid RED takes the next rung" "$nsk" \
	'tester' 'blocked' 'invalid' '(next rung|one rung up|rung above|rung higher)'
s34_sen "S34-AC-2: a reviewer with no verdict is run again one rung up" "$nsk" \
	'reviewer' 'verdict' '(again|rerun|one rung up|next rung)' 'rung'
s34_sen "S34-AC-2: another model of the same rung is the scheduler's sideways move, not a new attempt" "$nsk" \
	'(another|a different|other|different) model' 'rung' '(sideways|horizontal)' '(not|never) (a )?new attempt|not another attempt'

# --- Change 3: the difficult attempt (S34-AC-3) ---
s34_sen "S34-AC-3: a role's failed last rung is followed by a difficult request with the same agent and history" "$nsk" \
	'difficult' '(last|final) rung|last attempt' '(same|the) agent' 'history|every earlier finding|everything'
s34_sen "S34-AC-3: the difficult request is one more request, --role difficult --rung 1 --as the role's guard role" "$nsk" \
	'difficult' '(one more|one further|one last|a final|once more)' '--role difficult' '--rung 1' '--as' 'tester|implementer|reviewer'
s34_sen "S34-AC-3: when the difficult request fails too the slice goes to step 7" "$nsk" \
	'difficult' 'fail' 'step 7'

# --- Change 4: without the role request command, S24's rules (S34-AC-4) ---
s34_sen "S34-AC-4: with no role request command the budget is the implementer ladder's rungs in the model policy file (4 without one)" "$nsk" \
	"$nrc" 'budget' 'ladder|rung' 'policy file'
s34_sen "S34-AC-4: with no role request command each role dispatch passes its policy pair as the dispatch's model and effort (or neither)" "$nsk" \
	"$nrc" 'dispatch' 'pair' 'model' 'effort|frontmatter|neither'

# --- Change 5: the table, row by row (S34-AC-5) ---
s34_sen "S34-AC-5: table row 1 - the brief, the slices and the criteria each slice takes stay with the orchestrator" "$nsk" \
	'brief' 'slices' 'criteria' 'stays with the orchestrator'
s34_sen "S34-AC-5: table row 2 - the dispatch of a tester, implementer or reviewer moves to the loop as a role request in a new role session in the worktree" "$nsk" \
	'dispatch' 'moves to the loop' 'role request' 'new role session' 'worktree'
s34_sen "S34-AC-5: table row 3 - the orchestrator picks the rung (vertical) and the router the model within it (horizontal)" "$nsk" \
	'model' 'rung' 'vertical' 'horizontal' 'router'
s34_sen "S34-AC-5: table row 4 - the RED check (only test paths, the red targets fail for the stated reason) stays with the orchestrator" "$nsk" \
	'red check' 'test paths' 'stays with the orchestrator'
s34_sen "S34-AC-5: table row 5 - the GREEN check (no test line changed, the red targets and the quick gate pass) stays with the orchestrator" "$nsk" \
	'green check' 'quick gate' 'stays with the orchestrator'
s34_sen "S34-AC-5: table row 6 - frozen test lines are unchanged (the orchestrator's checks, the PR's checks and the auto-gate's point)" "$nsk" \
	'frozen.test lines' 'unchanged' 'auto.gate'
s34_sen "S34-AC-5: table row 7 - role separation keeps the role guard and the orchestrator's handoff checks" "$nsk" \
	'role separation' 'role guard' 'handoff'
s34_sen "S34-AC-5: table row 8 - independent review is a new session that has seen no earlier transcript" "$nsk" \
	'independent review' 'new session' 'no earlier transcript' 'fresh'
s34_sen "S34-AC-5: table row 9 - the retry budget stays with the orchestrator: the ladder's length, then difficult, then step 7" "$nsk" \
	'retry budget' 'ladder' 'difficult' 'step 7'
s34_sen "S34-AC-5: table row 10 - the evidence table stays, with each run's model and pool from its result" "$nsk" \
	'evidence table' 'model and pool' 'result'

# --- Change 5: the triage and adopt skills' resolution review carries the routed sentence (S34-AC-5) ---
for sk in "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	s34_sen "S34-AC-5: the $nm skill's resolution review is a role request at a rung under the role request command" "$f" \
		'role request command' 'resolution review' 'role request' 'rung'
done

# --- Change 5: each session template that repeats a dispatch carries the routed rule (S34-AC-5). The templates are
# outside plugin/ and name $NOODLEBOT_ROLES; each one that repeats a dispatch names it as the role request command. ---
tpl_n=0
for f in "$root"/scheduler/unattended*.md; do
	[ -f "$f" ] || continue
	grep -q 'implementer attempts\|dispatch' "$f" || continue
	tpl_n=$((tpl_n + 1))
	b=${f#$root/}
	s34_sen "S34-AC-5: $b names \$NOODLEBOT_ROLES as the role request command" "$f" \
		'[$]noodlebot_roles' 'role request command'
	s34_sen "S34-AC-5: $b says each role dispatch is a role request waited on until it has a result" "$f" \
		'role request' 'dispatch' 'wait'
done
total=$((total + 1))
if [ "$tpl_n" -ge 7 ]; then ok "S34-AC-5: at least seven session templates scheduler/unattended*.md carry the routed rule"
else bad "S34-AC-5: expected at least seven session templates that repeat a dispatch, found $tpl_n"; fi

if [ "$fails" -gt 0 ]; then echo "$fails of $total checks failed"; exit 1; fi
echo "all $total checks passed"
