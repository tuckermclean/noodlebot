#!/bin/sh
# S61-AC-5: the README's table of a role request's states, and how to find a stranded request.
# The table is the one whose header row names `wait` and roles/<n>/; each state is one row of it, its name in the first
# cell. The prose checks are one paragraph each. The test only reads.
# The scratch folder is not used: a test file must stop when it cannot make one (scratch-guard.test.sh, D12-AC-3).
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
src=$(cd "$(dirname "$0")" && pwd -P)
readme="$src/../README.md"
fails=0
# The table's rows, and the paragraphs one a line; backticks and emphasis removed, lower-cased.
rows=$(awk '{ gsub(/[*`]/, ""); $0 = tolower($0) }
	/^\|/ { if (!in_t) { in_t = 1; want = ($0 ~ /wait/ && $0 ~ /roles\/<n>/); next } if (want) print; next }
	{ in_t = 0 }' "$readme")
paras=$(awk '{ gsub(/[*`]/, ""); $0 = tolower($0) }
	/^[[:space:]]*$/ { if (p != "") print p; p = ""; next }
	{ p = p " " $0 }
	END { if (p != "") print p }' "$readme")

# match <label> <text, one window a line> <ere>...: one window matches every ERE.
match() {
	m_l=$1; m_t=$2; shift 2
	for m_p in "$@"; do m_t=$(printf '%s\n' "$m_t" | grep -E -- "$m_p"); done
	if [ -n "$m_t" ]; then
		echo "PASS: S61-AC-5 README $m_l"
	else
		echo "FAIL: S61-AC-5 README $m_l"
		fails=1
	fi
}
# row <state> <first-cell ere> <ere>...: the state's row.
row() {
	r_l=$1; r_c=$2; shift 2
	match "table has the state: $r_l" "$rows" "^\\|[^|]*($r_c)" "$@"
}

row "refused at start" 'refused at (the )?start' 'exits? 2' 'no roles/<n>|nothing is written|no request'
row "not served yet" 'not served' 'waiting: not served yet' 'no status|request[.]json'
row "a rung that does not exist" 'does not exist|no such rung|missing rung' \
	'waiting: <role> rung <k> does not exist: its ladder has <n> rungs' 'status'
row "an unavailable policy" 'unavailable' 'waiting: the policy is unavailable: ' 'status'
row "a router failure" 'router' 'waiting: the router could not pick \(exit <n>\)' 'status'
row "no model can take it (a quota or capacity hold)" 'no model' 'waiting: no model can take it' 'quota|capacity' 'status'
row "running" 'running' '\|[^|]*running[^|]*\|[^|]*running' 'status|session[.]pid|route[.]json'
row "ended with no route (never launched)" 'no route' 'result' 'result[.]json' 'never launched|stopped'
row "a startup failure" 'startup' 'argument list too long|shell.s error' 'session[.]stderr' 'session[.]jsonl' \
	'no harness output' '#506'
row "launched with no verdict" 'no verdict|without a verdict' 'result' 'session[.]jsonl' 'harness' 'no report|empty report'
row "not established" 'not established' 'a route|route[.]json' 'no report' 'neither'

match "says how to find stranded requests" "$paras" \
	'stranded' 'no result[.]json' 'no route[.]json' 'rung in (its )?request[.]json' 'above' 'ladder' 'models[.]json'
match "says noodlebot does not edit or reassign them" "$paras" \
	'stranded' 'noodlebot (does not|never|neither) (edits?|ends?)[^.]*reassigns?'
match "says ending the unit's session stops such a request with no route" "$paras" \
	'ending the unit.s session stops (such a|a stranded|that|the) request[^.]*with no route'

exit "$fails"
