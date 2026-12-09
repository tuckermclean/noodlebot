#!/bin/sh
# Tests S24-AC-1 .. S24-AC-5 and S24-AC-7: the wording of the escalation ladder and of the role dispatches.
#   plugin/skills/node/SKILL.md      the implementer budget (the ladder's length, 4 without the policy file), the rung of
#                                    attempt k as the dispatch's model and effort parameters, a new agent per attempt with the whole
#                                    history, the stop after the last rung, no other model for a rung, a refused rung is a
#                                    stop; the tester's, slice reviewer's, whole-node reviewer's and resolution review's
#                                    dispatch with its policy pair, and the frontmatter without the file
#   plugin/skills/triage/SKILL.md    update procedure step 4's resolution review: the final_reviewer pair (or none)
#   plugin/skills/adopt/SKILL.md     the resolution review: the final_reviewer pair (or none)
#   scheduler/unattended*.md         a grep for a budget or the strongest-model attempt; a template that states one names
#                                    the ladder
# Method (as skill-g10.test.sh): one statement within one sentence per check. A sentence is cut at ". " (emphasis and
# backticks removed, lower-cased); a check passes when one sentence matches every pattern; a pattern starting with "!" must not match that sentence. A "none" check passes when no sentence matches
# its pattern unless it also matches an exception. The pair of a role is named by its policy key: tester, slice_reviewer,
# final_reviewer (any separator), with "pair" (or "entry"); the dispatch passes it as its model and effort parameters.
# Neutral text: the skills are scanned by frozen tests (scheduler/agnostic.test.sh R02-AC-2 forbids the harness tool name
# "Agent tool" under plugin/; skill.test.sh G02-AC-4 and adopt.test.sh A01-AC-1 forbid the word noodlebot in the node and
# adopt skills outside noodlebot: and .noodlebot/). So no check requires either: the skills say "the model policy file the
# run names" and the dispatch's "model" and "effort" parameters, and the guard checks below show the neutral rule.
# Narrow checks (added after the slice review of the first GREEN): "without the model policy file" also matches the
# hasfile pattern, so a with-file check below also bars a sentence that says "without" or "no (model) policy file"; each
# with-file dispatch sentence is checked on its own for its pair, model, effort, parameter, overrid and frontmatter; the
# post-push new reviewer is checked too. Each session template that runs the node, triage or adopt skill names
# $NOODLEBOT_MODELS as the model policy file the run names when the variable is set, and no file when it is unset.
# S24_ROOT (default: this checkout) names the tree read; the test only reads.
#   sh plugin/skills/node/ladder.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
root=${S24_ROOT:-$(cd "$src/../../.." && pwd -P)}
nsk="$root/plugin/skills/node/SKILL.md"
tsk="$root/plugin/skills/triage/SKILL.md"
ask="$root/plugin/skills/adopt/SKILL.md"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
fails=0
total=0
ok() { echo "PASS: $1"; }
bad() { echo "FAIL: $1"; fails=$((fails + 1)); }

# s24_sen <label> <file> <ere>...: one sentence of the file matches every ERE (a leading "!" negates).
s24_sen() {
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

# s24_none <label> <file> <bad-ere> <except-ere>: no sentence matches <bad-ere> unless it also matches <except-ere>.
s24_none() {
	n_l=$1; n_f=$2; n_bad=$3; n_ex=$4
	total=$((total + 1))
	if [ -s "$n_f" ] && awk -v bad="$n_bad" -v ex="$n_ex" '
		{ gsub(/[*`]/, ""); t = t " " tolower($0) }
		END {
			gsub(/e[.]g[.]/, "for example", t); gsub(/i[.]e[.]/, "that is", t)
			n = split(t, S, /[.] /)
			for (i = 1; i <= n; i++) if (S[i] ~ bad && S[i] !~ ex) exit 1
			exit 0 }' "$n_f"; then ok "$n_l"; else bad "$n_l"; fi
}

for f in "$nsk" "$tsk" "$ask"; do
	[ -f "$f" ] || { bad "S24: ${f#$root/} is missing"; echo "$fails failed"; exit 1; }
done

# No policy file: "without the file", "no such file", "the file is absent" ...
nofile='(without|no|lacks|lacking|absent|missing)( such| the| a| that| model| policy)* (policy )?file|(policy file|model policy) (is |does )?(absent|missing|not exist|unset|not set)'
hasfile='policy file|model policy'
neither='neither|passes? no |passes? nothing|nothing is passed'
tpair='tester (pair|entry)|pair of the tester|tester.s (pair|entry|model)'
spair='slice.reviewer (pair|entry)|pair of the slice.reviewer|slice.reviewer.s (pair|entry|model)'
fpair='final.reviewer (pair|entry)|pair of the final.reviewer|final.reviewer.s (pair|entry|model)'
params="parameter"

# --- Neutral text (guards; the frozen scans of R02-AC-2, G02-AC-4 and A01-AC-1 stay satisfiable) ---
# No skill names the harness tool ("Agent tool"); the node and adopt skills name no "noodlebot" outside noodlebot: and
# .noodlebot/ (the triage skill already names the forge variable, so for it only the policy file's variable is barred).
for sk in "$nsk:node" "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	total=$((total + 1))
	if grep -qi 'agent tool' "$f"; then bad "S24: the $nm skill names the harness tool (Agent tool); say the dispatch's model and effort parameters"
	else ok "S24: the $nm skill does not name the harness tool (Agent tool)"; fi
	total=$((total + 1))
	if [ "$nm" = triage ]; then nre='noodlebot_models'; else nre='noodlebot'; fi
	if sed -e 's/noodlebot:/PLUGIN:/g' -e 's#[.]noodlebot/#.CONF/#g' "$f" | grep -qi "$nre"; then
		bad "S24: the $nm skill names the policy file by its variable (noodlebot); say the model policy file the run names"
	else ok "S24: the $nm skill names no noodlebot variable; the policy file is the model policy file the run names"; fi
done

# --- Budget (S24-AC-2, S24-AC-1) ---
s24_sen "S24-AC-2: the implementer retry budget is the number of rungs (the length) of implementer.ladder in the model policy file the run names" "$nsk" \
	'budget|attempts' 'implementer' 'ladder' 'number of rungs|length|rungs' 'policy file|model policy'
s24_sen "S24-AC-1: with no policy file the budget is 4" "$nsk" \
	"$nofile" 'budget' '(is|are|of|at most|up to) (4|four)([^0-9]|$)|(4|four) (implementer )?attempts'
s24_sen "S24-AC-1: with no policy file attempts 1-3 use the agent definition's model" "$nsk" \
	"$nofile" 'attempts 1( to |[^a-z0-9]+)3' 'agent' 'model' 'definition|frontmatter|agent.s model'
s24_sen "S24-AC-1: with no policy file attempt 4 uses the strongest model the harness offers, as an override" "$nsk" \
	"$nofile" 'attempt 4' 'strongest' 'harness' 'overrid'
s24_none "S24-AC-2: no sentence of the node skill names 4 as the implementer budget unless it is the no-file case" "$nsk" \
	'at most (4|four)|up to (4|four) (implementer )?attempts|(4|four) (implementer )?attempts|(budget|attempts)( is| of| are|:)? (4|four)([^0-9]|$)' "$nofile"

# --- The rung of each attempt (S24-AC-3) ---
s24_sen "S24-AC-3: attempt k is dispatched with rung k's model and effort as the dispatch's model and effort parameters" "$nsk" \
	'attempt [kni]([ ,]|$)' 'rung' 'model' 'effort' "$params" 'dispatch'
s24_sen "S24-AC-3: the rung's model and effort override the agent definition's frontmatter for that dispatch" "$nsk" \
	'overrid' 'frontmatter' 'rung|attempt' '!not overrid'

# --- Each attempt is fresh and gets the history (S24-AC-4) ---
s24_sen "S24-AC-4: every attempt is a new agent, never a resumed one" "$nsk" \
	'(every|each|all|any) (implementer )?attempts?' '(new|fresh) (agent|implementer)' '(never|not|no) [a-z ]*resum'
s24_sen "S24-AC-4: every attempt, not only the last, gets every earlier finding and the SHA of every failed diff of the slice" "$nsk" \
	'(every|each|all|any) (implementer )?attempts?' '(every|all) (earlier|previous|prior)|(earlier|previous|prior) findings' 'finding' 'sha' 'failed diff' \
	'(not|never) (only|just|merely)|not the last|rather than (only )?(the )?last' 'slice'

# --- After the last rung (S24-AC-5) ---
s24_sen "S24-AC-5: when the last rung's attempt fails, the slice goes to step 7" "$nsk" \
	'(last|final) rung' 'fail' 'step 7' '!not [a-z ]*step 7'
s24_sen "S24-AC-5: a rung is never retried on another model" "$nsk" \
	'rung' '(never|not|no) [a-z ]*retr|never retr' '(another|a different|other|different) model'
s24_sen "S24-AC-5: a rung the harness refuses ends the slice's attempt and goes to step 7 as a stop, not to the next rung" "$nsk" \
	'refus' 'rung' 'step 7' 'stop' '(not|never|instead of) [a-z ]*next rung'

# --- The role dispatches (S24-AC-7) ---
s24_sen "S24-AC-7: with the file the tester's dispatch (step 2) passes the tester pair as the dispatch's model and effort" "$nsk" \
	"$hasfile" "$tpair" 'model' 'effort' "$params"
s24_sen "S24-AC-7: the tester pair applies to every tester of the node, a pin's tester included" "$nsk" \
	"$tpair" 'pin' '(every|each|all) tester|tester of the node' 'included|including|too|also'
s24_sen "S24-AC-7: with the file the slice reviewer's dispatch (step 4) passes the slice_reviewer pair as the dispatch's model and effort" "$nsk" \
	"$hasfile" "$spair" 'model' 'effort' "$params"
s24_sen "S24-AC-7: with the file the whole-node reviewer of the fresh review passes the final_reviewer pair as the dispatch's model and effort" "$nsk" \
	"$hasfile" "$fpair" 'fresh review' 'model' 'effort' "$params"
s24_sen "S24-AC-7: with the file the whole-node reviewer of the re-review at a new head passes the final_reviewer pair as the dispatch's model and effort" "$nsk" \
	"$hasfile" "$fpair" 're-review|new head|final head' 'model' 'effort' "$params"
s24_sen "S24-AC-7: with the file the resolution review (node skill) passes the final_reviewer pair as the dispatch's model and effort" "$nsk" \
	"$hasfile" "$fpair" 'resolution review' 'model' 'effort' "$params"
s24_sen "S24-AC-7: the policy pair overrides the agent definition's frontmatter for the tester's and the reviewers' dispatches" "$nsk" \
	'overrid' 'frontmatter' 'tester|reviewer|these dispatches|those dispatches|each of these' '!not overrid'
s24_sen "S24-AC-7: without the file each of these dispatches passes neither model nor effort and the agent definition's frontmatter is used" "$nsk" \
	"$nofile" "$neither" 'frontmatter' 'is used|are used|applies|apply|stands|stay|remain' 'parameter|model|effort' 'tester|reviewer|dispatch'

# --- Triage update step 4 and adopt: the resolution review (S24-AC-7) ---
for sk in "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	s24_sen "S24-AC-7: with the file the $nm skill's resolution review passes the final_reviewer pair as the dispatch's model and effort" "$f" \
		'resolution review|merge commit' "$fpair" 'model' 'effort' "$params" "$hasfile"
	s24_sen "S24-AC-7: without the file the $nm skill's resolution review passes neither parameter and the agent definition's frontmatter is used" "$f" \
		'resolution review|merge commit|reviewer|dispatch' "$nofile" "$neither" 'frontmatter'
done

# --- The session templates (S24-AC-2): a template that states the budget or the strongest-model attempt names the ladder ---
total=$((total + 1))
tpl_bad=""
tpl_all=""
for f in "$root"/scheduler/unattended*.md; do
	[ -f "$f" ] || continue
	m=$(grep -n 'implementer attempts\|at most 4\|attempt 4\|strongest' "$f")
	[ -n "$m" ] || continue
	tpl_all="$tpl_all ${f#$root/}: $(printf '%s' "$m" | tr '\n' ' ')"
	grep -qi 'ladder' "$f" || tpl_bad="$tpl_bad ${f#$root/}"
done
if [ -z "$tpl_bad" ]; then ok "S24-AC-2: session templates scheduler/unattended*.md state no budget or strongest-model attempt without the ladder (grep matches: ${tpl_all:-none})"
else bad "S24-AC-2: session templates state a budget or the strongest-model attempt without naming the ladder:$tpl_bad (grep matches: $tpl_all)"; fi

# --- Narrow checks (S24-AC-7): each with-file dispatch sentence alone has its pair, model, effort, parameters, the
# override of the frontmatter, and is not a without-the-file sentence ---
wf='policy file|model policy'
nw='!without' ; np='!no (model )?(policy )?file'
dp='model' ; de='effort' ; dq="$params" ; dov='overrid' ; dfm='frontmatter'
s24_sen "S24-AC-7: one sentence: with the file the tester (every tester, a pin's tester included) gets the tester pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$tpair" 'every tester' 'pin' "$dp" "$de" "$dq" "$dov" "$dfm"
s24_sen "S24-AC-7: one sentence: with the file the slice reviewer gets the slice_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$spair" 'slice reviewer' "$dp" "$de" "$dq" "$dov" "$dfm"
s24_sen "S24-AC-7: one sentence: with the file the whole-node reviewer of the fresh review gets the final_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'whole.node reviewer' 'fresh review' "$dp" "$de" "$dq" "$dov" "$dfm"
s24_sen "S24-AC-7: one sentence: with the file the whole-node reviewer of the re-review at a new head gets the final_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'whole.node reviewer' 're-review' 'new head' "$dp" "$de" "$dq" "$dov" "$dfm"
s24_sen "S24-AC-7: one sentence: with the file the new reviewer after a push following the final review (the whole node or the diff) gets the final_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'new (final )?review' 'whole node or the diff|the diff' "$dp" "$de" "$dq" "$dov" "$dfm"
s24_sen "S24-AC-7: one sentence: with the file every resolution review (node skill) gets the final_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'resolution review' "$dp" "$de" "$dq" "$dov" "$dfm"
for sk in "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	s24_sen "S24-AC-7: one sentence: with the file the $nm skill's resolution review gets the final_reviewer pair as the dispatch's model and effort parameters, overriding the frontmatter" "$f" \
		"$wf" "$nw" "$np" "$fpair" 'resolution review' "$dp" "$de" "$dq" "$dov" "$dfm"
done

# --- The session templates name the policy file (S24-AC-2, Change 5): each template whose session runs the node,
# triage or adopt skill (all of scheduler/unattended*.md) names $NOODLEBOT_MODELS as the model policy file the run
# names when the variable is set, and no file when it is unset or empty, as it names $NOODLEBOT_FORGE ---
tpl_n=0
for f in "$root"/scheduler/unattended*.md; do
	[ -f "$f" ] || continue
	tpl_n=$((tpl_n + 1))
	b=${f#$root/}
	s24_sen "S24-AC-2: $b names \$NOODLEBOT_MODELS as the model policy file the run names" "$f" \
		'[$]noodlebot_models' 'model policy file' 'the run names|run names|names the'
	s24_sen "S24-AC-2: $b says the run names no model policy file when \$NOODLEBOT_MODELS is unset or empty" "$f" \
		'unset|not set|is empty|or empty' '(names|has|uses|gets) no (model )?(policy )?file|no (model )?policy file|without (a|the) (model )?policy file'
done
total=$((total + 1))
if [ "$tpl_n" -ge 7 ]; then ok "S24-AC-2: at least seven session templates scheduler/unattended*.md are checked for the policy file"
else bad "S24-AC-2: expected at least seven session templates scheduler/unattended*.md, found $tpl_n"; fi

# --- Narrow checks on the model parameter (S24-AC-7, added after the slice review at 54e9642): "model policy file" in a
# sentence already met the pattern 'model', so each with-file dispatch sentence is also required to say "the dispatch's
# model and effort parameters" as one phrase; dropping "model" from it fails the check ---
dmp="dispatch.s model and +effort parameters"
s24_sen "S24-AC-7: with the file the tester (every tester, a pin's tester included) passes the tester pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$tpair" 'every tester' 'pin' "$dmp"
s24_sen "S24-AC-7: with the file the slice reviewer passes the slice_reviewer pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$spair" 'slice reviewer' "$dmp"
s24_sen "S24-AC-7: with the file the whole-node reviewer of the fresh review passes the final_reviewer pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'whole.node reviewer' 'fresh review' "$dmp"
s24_sen "S24-AC-7: with the file the whole-node reviewer of the re-review at a new head passes the final_reviewer pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'whole.node reviewer' 're-review' 'new head' "$dmp"
s24_sen "S24-AC-7: with the file the new reviewer after a push following the final review passes the final_reviewer pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'new (final )?review' 'whole node or the diff|the diff' "$dmp"
s24_sen "S24-AC-7: with the file every resolution review (node skill) passes the final_reviewer pair as both the dispatch's model and its effort parameter" "$nsk" \
	"$wf" "$nw" "$np" "$fpair" 'resolution review' "$dmp"
for sk in "$tsk:triage" "$ask:adopt"; do
	f=${sk%:*}; nm=${sk#*:}
	s24_sen "S24-AC-7: with the file the $nm skill's resolution review passes the final_reviewer pair as both the dispatch's model and its effort parameter" "$f" \
		"$wf" "$nw" "$np" "$fpair" 'resolution review' "$dmp"
done

# --- Clause-by-clause checks (added after the second slice review, at 7350161): each fails when its clause is dropped from the
# retry rule of the node skill ---
s24_sen "S24-AC-3: attempt k is dispatched with rung k's model and effort (the rung of that attempt, both parameters) as the dispatch's model and effort parameters" "$nsk" \
	'attempt [kni]([ ,]|$)' "rung [kni].s model and +effort" "dispatch.s model and +effort parameters"
s24_sen "S24-AC-4: every attempt gets the SHA of every failed diff of the slice (every or each or all of the failed diffs, not one of them)" "$nsk" \
	'(every|each|all|any) (implementer )?attempts?' '(every|all) (earlier|previous|prior)|(earlier|previous|prior) findings' 'finding' 'sha' 'failed diff' \
	'(not|never) (only|just|merely)|not the last|rather than (only )?(the )?last' 'slice' \
	'sha of (every|each|all) failed diff|(every|all) failed diffs?'
s24_sen "S24-AC-7: without the file the tester, the slice reviewer, the whole-node reviewer and the resolution review are each named as passing neither model nor effort" "$nsk" \
	"$nofile" "$neither" 'frontmatter' 'is used|are used|applies|apply|stands|stay|remain' 'parameter|model|effort' 'tester|reviewer|dispatch' \
	'tester' 'slice reviewer' 'whole.node reviewer' 'resolution review'

# --- Phrase checks (added after the third slice review, at 840192f): the roles of the no-file attempts, the retry rule, the budget
# and the slice's SHAs are pinned as phrases of the node skill ---
s24_sen "S24-AC-1: with no policy file attempts 1-3 use the agent definition's model and attempt 4 uses the strongest model (the two are not swapped)" "$nsk" \
	"$nofile" 'attempts 1( to |[^a-z0-9]+)3 use the agent definition.s model' 'attempt 4 uses? the strongest model'
s24_sen "S24-AC-5: a rung is never retried on another (a different) model, and no sentence says it is retried on the same model" "$nsk" \
	'rung' 'never retried on (another|a different) model' '!retried on the same model'
s24_sen "S24-AC-2: the budget is the number of rungs of implementer.ladder, with no 'plus one' or other addition" "$nsk" \
	'budget|attempts' 'implementer' 'ladder' 'number of rungs|length|rungs' 'policy file|model policy' \
	'number of rungs of implementer.ladder' '!plus one|[+] *1|one more'
s24_sen "S24-AC-4: every attempt gets the SHA of every failed diff of the slice (the phrase, with the slice, not the attempt before)" "$nsk" \
	'(every|each|all|any) (implementer )?attempts?' '(every|all) (earlier|previous|prior)|(earlier|previous|prior) findings' 'finding' 'sha' 'failed diff' \
	'(not|never) (only|just|merely)|not the last|rather than (only )?(the )?last' 'slice' \
	'sha of every failed diff of the slice'

# --- Template checks (added after the fourth slice review, at ff94c5f): each template's own sentence says the model policy
# file the run names is "$NOODLEBOT_MODELS" (the unset sentence, "the run names no model policy file", no longer satisfies the
# earlier check alone), and no template sentence states 4 as the implementer budget or the strongest-model attempt unless it
# is the no-file case ---
for f in "$root"/scheduler/unattended*.md; do
	[ -f "$f" ] || continue
	b=${f#$root/}
	s24_sen "S24-AC-2: $b says in one sentence that the model policy file the run names is \$NOODLEBOT_MODELS" "$f" \
		'model policy file the run names is "?[$]noodlebot_models'
	s24_none "S24-AC-2: $b names no fixed implementer budget of 4 or strongest-model attempt unless it is the no-file case" "$f" \
		'at most (4|four)|up to (4|four) (implementer )?attempts|(4|four) (implementer )?attempts|(budget|attempts)( is| of| are|:)? (4|four)([^0-9]|$)|attempt 4|strongest model' "$nofile"
done

# --- Node skill (added after the whole-node review, at 71abe53): no sentence of the node skill names attempts 1-3, attempt 4 or the
# strongest model unless it is the no-file case (the earlier budget check barred only the budget forms) ---
s24_none "S24-AC-3: no sentence of the node skill names attempts 1-3, attempt 4 or the strongest model unless it is the no-file case" "$nsk" \
	'attempt 4|strongest model|attempts 1( to |[^a-z0-9]+)3' "$nofile"

if [ "$fails" -gt 0 ]; then echo "$fails of $total checks failed"; exit 1; fi
echo "all $total checks passed"
