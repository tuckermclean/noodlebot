#!/bin/sh
# S31 market-router (slice A): scheduler/models.py reads a version 2 policy file (role ladders over the S30 catalog's tiers),
# checks it against the catalog (--catalog) and prints a rung (the rung command). Covers S31-AC-1. The router (S31-AC-2..5) is
# scheduler/router.test.sh's; the README is scheduler/readme-s31.test.sh's; every version 1 case of S23 stays
# scheduler/models.test.sh's (unchanged, its PASS lines the same at the node's base and head).
# The policies are the fixtures scheduler/testdata/router/*.json: valid.json, and one invalid-*.json per rule of the node's
# Change 1, each with exactly one defect; the catalog is scheduler/testdata/router/catalog.json (the shape of S30's valid.json:
# opus-sub tier 5 [low, high], flash-paid tier 2 [medium], gpt-sub tier 4 [medium, high]); its pools are written below into a
# scratch $HOME/.config/noodlebot/profiles/. Every case is a PASS or FAIL line of its own and the file runs to its end
# whatever is missing: a subject that does not know version 2 or `rung` fails each case, never passes it.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/models.py check FILE --catalog CATALOG [--profile NAME]
#     FILE has "version": 2, every one of the roles orchestrator, triage, pickup, tester, slice_reviewer, final_reviewer,
#       implementer and difficult, each {"ladder": [rung, ...]}, a rung being {"tiers": [LO, HI], "effort": E}; and each rung
#       has a catalog model whose tier is in LO..HI and whose efforts include E: exit 0 and the single line OK on stdout.
#       --profile is ignored for version 2 (the pools are the catalog's): with it, the same result.
#     FILE is invalid: exit 1 and one stdout line per problem. Every problem line starts with its key path and a colon, the path
#       naming the role and, for a rung, the rung: "implementer.ladder[1]: ..." (the rung's index counts from 0). The path may go
#       below that key ("implementer.ladder[1].tiers: ...") but starts with it. A missing role is "tester: missing ...", an empty
#       ladder "slice_reviewer.ladder: ...", more than one rung of difficult a line starting "difficult.ladder"; a rung that is
#       not an object (a catalog model's name, or a version 1 pair holding a raw model id, where a rung belongs), a rung with no
#       tiers, tiers outside 0-6 or reversed, a rung lower than the one before, an effort outside the five levels and a rung no
#       catalog model qualifies for are each a line starting with that rung's path. A problem is never a traceback.
#   python3 -I scheduler/models.py check FILE            (a version 2 FILE, no --catalog)
#     exit 1 and a stdout line starting "version:" and saying "version 2 needs the catalog".
#   python3 -I scheduler/models.py rung FILE --role ROLE --rung K
#     FILE is a valid version 2 policy and K (from 0) a rung of ROLE's ladder: exit 0 and the single stdout line
#       "LO HI EFFORT LENGTH" (the rung's two tiers, its effort and the ladder's length, blank-separated, e.g. "4 4 high 3").
#     K is past the ladder's end: exit 1, nothing on stdout.
#
#   sh scheduler/models-s31.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_HARNESS
fx=$src/testdata/router
w=$tmp/S31
mkdir -p "$w" || exit 1
PYOPT=-I

# $home holds the catalog fixture's pools: meter (a metered pool) and cxfile (an unmetered pool on the codex harness).
home=$w/home
pd=$home/.config/noodlebot/profiles
mkdir -p "$pd" || exit 1
printf '%s\n' '# a metered pool' 'AUTH=api-key' 'METERED=1' >"$pd/meter"
printf '%s\n' 'AUTH=oauth' 'HARNESS=codex' >"$pd/cxfile"
cat_=$fx/catalog.json

# mp <models.py arguments...>: models.py with HOME=$home. Standard output in $tmp/out, standard error in $tmp/err, the status in
# $rc; 127 when scheduler/models.py does not exist.
mp() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/models.py" ]; then
		rc=127
		echo "no $src/models.py" >"$tmp/err"
		return 0
	fi
	env HOME="$home" python3 $PYOPT "$src/models.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-220)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-220)"; }
notrace() { ! grep -q Traceback "$tmp/err" && ! grep -q Traceback "$tmp/out"; }
# named <key path> <word>...: a line of the last stdout starts with the key path, then ":" or "." or "[" (a deeper path), and
# holds every word.
named() {
	_k=$1; shift
	while IFS= read -r _l || [ -n "$_l" ]; do
		case $_l in "$_k:"* | "$_k."* | "$_k["*) ;; *) continue ;; esac
		_all=1
		for _w in "$@"; do case $_l in *"$_w"*) ;; *) _all=0 ;; esac; done
		[ "$_all" = 1 ] && return 0
	done <"$tmp/out"
	return 1
}
# bad <name> <fixture> <key path> [word...]: check --catalog exits 1 and a line starts with the key path and holds each word.
bad() {
	_n=$1 _f=$2 _k=$3; shift 3
	mp check "$fx/$_f" --catalog "$cat_"
	if [ "$rc" -eq 1 ] && notrace && named "$_k" "$@"; then pass "$_n"; else fail "$_n ($(why))"; fi
}
# rung <name> <role> <k> <expected stdout line>: rung prints that single line and exits 0.
rung() {
	mp rung "$fx/valid.json" --role "$2" --rung "$3"
	if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = "$4" ] && [ "$(wc -l <"$tmp/out" | tr -d ' ')" = 1 ] && notrace; then
		pass "$1"
	else
		fail "$1 ($(why))"
	fi
}

# S31-AC-1: the check against the catalog
mp check "$fx/valid.json" --catalog "$cat_"
if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && notrace; then
	pass "S31-AC-1: the valid version 2 fixture is accepted with --catalog"
else
	fail "S31-AC-1: the valid version 2 fixture is accepted with --catalog ($(why))"
fi
mp check "$fx/valid.json" --catalog "$cat_" --profile nosuchprofile
if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && notrace; then
	pass "S31-AC-1: --profile is ignored for version 2 (an unknown profile changes nothing)"
else
	fail "S31-AC-1: --profile is ignored for version 2 (an unknown profile changes nothing) ($(why))"
fi
bad "S31-AC-1: a missing role (tester) is a line naming the role" invalid-missing-role.json tester
bad "S31-AC-1: an empty ladder (slice_reviewer) is a line naming the role's ladder" invalid-empty-ladder.json slice_reviewer.ladder
bad "S31-AC-1: a rung with no tiers is a line naming the role and the rung" invalid-no-tiers.json 'implementer.ladder[1]'
bad "S31-AC-1: tiers outside 0-6 are a line naming the role and the rung" invalid-range-out.json 'implementer.ladder[2]'
bad "S31-AC-1: a reversed range is a line naming the role and the rung" invalid-reversed.json 'implementer.ladder[1]'
bad "S31-AC-1: a rung lower than the one before is a line naming the role and the rung" invalid-lower-rung.json 'implementer.ladder[1]'
bad "S31-AC-1: an effort outside the five levels is a line naming the role and the rung" invalid-bad-effort.json 'orchestrator.ladder[0]'
bad "S31-AC-1: difficult with more than one rung is a line naming its ladder" invalid-difficult-two.json difficult.ladder
bad "S31-AC-1: a rung no catalog model qualifies for is a line naming the role and the rung" invalid-no-model.json 'tester.ladder[0]'
bad "S31-AC-1: a catalog model's name where a rung belongs is a line naming the role and the rung" invalid-model-name.json 'implementer.ladder[1]'
bad "S31-AC-1: a raw model id where a rung belongs is a line naming the role and the rung" invalid-raw-model-id.json 'implementer.ladder[1]'

# S31-AC-1: a version 2 file needs the catalog
mp check "$fx/valid.json"
if [ "$rc" -eq 1 ] && notrace && named version 'version 2 needs the catalog'; then
	pass "S31-AC-1: a version 2 file without --catalog exits 1 with a line saying version 2 needs the catalog"
else
	fail "S31-AC-1: a version 2 file without --catalog exits 1 with a line saying version 2 needs the catalog ($(why))"
fi

# S31-AC-1: the rung
rung "S31-AC-1: rung prints the first rung of the implementer's ladder: LO HI EFFORT LENGTH" implementer 0 "2 2 medium 3"
rung "S31-AC-1: rung prints a middle rung of the implementer's ladder and the ladder's length" implementer 1 "4 4 high 3"
rung "S31-AC-1: rung prints the last rung of the implementer's ladder" implementer 2 "5 6 high 3"
rung "S31-AC-1: rung prints difficult's one rung and a length of 1" difficult 0 "5 6 high 1"
mp rung "$fx/valid.json" --role implementer --rung 3
if [ "$rc" -eq 1 ] && [ ! -s "$tmp/out" ] && notrace; then
	pass "S31-AC-1: rung past the ladder's end (implementer, 3 of 3) exits 1 with nothing on stdout"
else
	fail "S31-AC-1: rung past the ladder's end (implementer, 3 of 3) exits 1 with nothing on stdout ($(why))"
fi
mp rung "$fx/valid.json" --role difficult --rung 1
if [ "$rc" -eq 1 ] && [ ! -s "$tmp/out" ] && notrace; then
	pass "S31-AC-1: rung past the end of difficult's one rung exits 1 with nothing on stdout"
else
	fail "S31-AC-1: rung past the end of difficult's one rung exits 1 with nothing on stdout ($(why))"
fi

[ "$fails" -eq 0 ]
