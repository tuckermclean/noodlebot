#!/bin/sh
# S23 model policy (slice 1): scheduler/models.py checks the owner's policy file (~/.config/noodlebot/models.json) and
# resolves a role's pair from it. Covers S23-AC-2 and, for this file, S23-AC-7 (a file naming claude-opus-5-5 fails
# validation). The loop's use of the check (the hold, the copy, the argv) is scheduler/loop-s23*.test.sh's.
# The policy fixtures are scheduler/testdata/models/*.json; the fixture profiles are written below into a scratch
# $HOME/.config/noodlebot/profiles/, and no profile names a credential file that exists. Every case is a PASS or FAIL
# line of its own and the file runs to its end whatever is missing: while scheduler/models.py does not exist each case
# sees the status 127, so no case (an exit-2 case least of all) passes without the subject.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/models.py check FILE [--profile NAME]
#     FILE is valid: exit 0 and the single line OK on stdout.
#     FILE is invalid: exit 1 and one stdout line per problem, nothing else there. Each line starts with its key path and
#       a colon: "orchestrator.model: ...", "implementer.ladder[1].effort: ..." (rung indexes count from 0),
#       "version: ...", "allow_overage: ..." (an unknown key), "(top): ..." (not valid JSON, or not a JSON object). A tier
#       the profile does not map is such a line too and names the tier and the profile:
#       "final_reviewer.model: tier sonnet is not mapped by profile NAME". A problem is never a traceback.
#     FILE cannot be read (missing, a folder, no permission) or NAME is no profile (neither the built-in anthropic nor a
#       file $HOME/.config/noodlebot/profiles/NAME): exit 2, a message on stderr, nothing on stdout.
#     Without --profile no tier is checked against a profile. With it, the built-in anthropic (whatever file is named so:
#       S18 never reads it) and any profile without a BASE_URL map haiku, sonnet and opus natively; a profile with a
#       BASE_URL leaves a tier unmapped when its MODEL_HAIKU / MODEL_SONNET / MODEL_OPUS is missing or empty and its MODEL
#       is missing or empty. The profile file is KEY=value lines as S18's _read_profile reads them (blank and # lines
#       skipped, blanks around key and value cut); only BASE_URL, MODEL and MODEL_* are read, never a credential. The
#       script uses the standard library only.
#   python3 -I scheduler/models.py resolve FILE ROLE
#     ROLE is orchestrator, triage, tester, slice_reviewer, final_reviewer or pickup: one line "TIER EFFORT" on stdout and
#     exit 0. ROLE is implementer: one such line per ladder rung, in the ladder's order. An unknown ROLE, or a FILE that
#     is invalid (checked whole, without a profile): exit 1, a message on stderr, nothing on stdout. A FILE that cannot
#     be read: exit 2, a message on stderr, nothing on stdout.
#
#   sh scheduler/models.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE
fx=$src/testdata/models
w=$tmp/S23
mkdir -p "$w" || exit 1
NL='
'
PYOPT=-I

# Two homes: $bare has no ~/.config at all (the built-in anthropic profile, no profile file); $home holds the fixture
# profiles. None of them has an OAuth token or a key file: the check must not need a credential.
bare=$w/home-bare
home=$w/home
pd=$home/.config/noodlebot/profiles
mkdir -p "$bare" "$pd" || exit 1
url=https://ds.example/anthropic
cred="TOKEN_FILE=$w/no-such-key"
mkprof() { _p=$1; shift; printf '%s\n' "$@" >"$pd/$_p"; }
# every tier keyed
mkprof fulldeep AUTH=api-key "BASE_URL=$url" "$cred" MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus
# no tier keyed, MODEL maps them all
mkprof onemodel AUTH=api-key "BASE_URL=$url" "$cred" MODEL=ds-one
# MODEL_HAIKU keyed, MODEL maps sonnet and opus
mkprof modelplus AUTH=api-key "BASE_URL=$url" "$cred" MODEL=ds-one MODEL_HAIKU=ds-haiku
# a BASE_URL, and one tier with no key and no MODEL: haiku, sonnet or opus is the gap
mkprof dsgapS AUTH=api-key "BASE_URL=$url" "$cred" MODEL_HAIKU=ds-haiku MODEL_OPUS=ds-opus
mkprof dsgapH AUTH=api-key "BASE_URL=$url" "$cred" MODEL_SONNET=ds-sonnet MODEL_OPUS=ds-opus
mkprof dsgapO AUTH=api-key "BASE_URL=$url" "$cred" MODEL_HAIKU=ds-haiku MODEL_SONNET=ds-sonnet
# the sonnet gap written the way S18's reader tolerates: comments (one indented), an empty and a blank line, blanks
# around keys and values
mkprof spacedgap '# a fixture profile' '' '   ' '   # an indented comment' "  BASE_URL = $url  " "AUTH = api-key" "TOKEN_FILE = $w/no-such-key" ' MODEL_HAIKU = ds-haiku' 'MODEL_OPUS = ds-opus '
# an empty value is no value (S18's _model_values): the sonnet gap again
mkprof emptysonnet AUTH=api-key "BASE_URL=$url" "$cred" MODEL_HAIKU=ds-haiku MODEL_SONNET= MODEL_OPUS=ds-opus
mkprof emptymodel AUTH=api-key "BASE_URL=$url" "$cred" MODEL= MODEL_HAIKU=ds-haiku MODEL_OPUS=ds-opus
# a profile that maps its one model and also is the one a raw id would name
mkprof flashds AUTH=api-key "BASE_URL=$url" "$cred" 'MODEL=deepseek-flash[1m]'
# no BASE_URL: the native endpoint, whatever MODEL_* it has
mkprof nobase AUTH=oauth MODEL_HAIKU=custom-haiku
mkprof nobase2 AUTH=oauth
# the built-in anthropic profile's file is never read: this one names an endpoint and maps nothing
mkprof anthropic AUTH=api-key BASE_URL=https://hostile.example/anthropic "$cred"

H=$bare
# mp <models.py arguments...>: models.py as the loop runs it, HOME=$H. Standard output in $tmp/out, standard error in
# $tmp/err, the status in $rc; 127 when scheduler/models.py does not exist.
mp() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/models.py" ]; then
		rc=127
		echo "no $src/models.py" >"$tmp/err"
		return 0
	fi
	env HOME="$H" python3 $PYOPT "$src/models.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
chk() { if [ "$2" = - ]; then mp check "$1"; else mp check "$1" --profile "$2"; fi; }
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-220)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-220)"; }
nlines() { wc -l <"$1" | tr -d ' '; }
notrace() { ! grep -q Traceback "$tmp/err"; }
# has <prefix>: a line of the last stdout starts with the prefix.
has() {
	while IFS= read -r _l || [ -n "$_l" ]; do
		case $_l in "$1"*) return 0 ;; esac
	done <"$tmp/out"
	return 1
}
# named <key path> <word> <word>: a line of the last stdout starts with "<key path>:" and holds both words after it.
named() {
	while IFS= read -r _l || [ -n "$_l" ]; do
		case $_l in "$1:"*) ;; *) continue ;; esac
		_r=${_l#"$1:"}
		case $_r in *"$2"*) ;; *) continue ;; esac
		case $_r in *"$3"*) return 0 ;; esac
	done <"$tmp/out"
	return 1
}
# mut <out> <python statement>: a copy of valid.json after the statement ran on its parsed object d.
mut() {
	python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
exec(sys.argv[3])
with open(sys.argv[2], "w") as f:
    json.dump(d, f)' "$fx/valid.json" "$1" "$2" || { fail "S23: harness: could not build $1 from valid.json ($2)"; return 1; }
}
# ok <name> <file> <profile or ->: check exits 0 and prints the single line OK.
ok() {
	chk "$2" "$3"
	if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# bad <name> <file> <profile or -> <key path>...: check exits 1 and prints one line per key path given, each starting
# with its key path and a colon, and nothing else.
bad() {
	_n=$1 _f=$2 _p=$3; shift 3
	chk "$_f" "$_p"
	_ok=1
	{ [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = "$#" ] && notrace; } || _ok=0
	for _k in "$@"; do has "$_k:" || _ok=0; done
	if [ "$_ok" = 1 ]; then pass "$_n"; else fail "$_n ($(why))"; fi
}
# bad_in <name> <file> <profile or -> <key path>: check exits 1 and a line starts with the key path and a colon (the
# file may have more problems than the one the case is about).
bad_in() {
	chk "$2" "$3"
	if [ "$rc" -eq 1 ] && has "$4:" && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# unm <name> <file> <profile> <tier> <key path>...: check --profile exits 1 with one line per key path, each starting with
# it and naming the tier and the profile.
unm() {
	_n=$1 _f=$2 _p=$3 _t=$4; shift 4
	chk "$_f" "$_p"
	_ok=1
	{ [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = "$#" ] && notrace; } || _ok=0
	for _k in "$@"; do named "$_k" "$_t" "$_p" || _ok=0; done
	if [ "$_ok" = 1 ]; then pass "$_n"; else fail "$_n ($(why))"; fi
}
# exit2 <name> <models.py arguments...>: exit 2, a message on stderr, nothing on stdout.
exit2() {
	_n=$1; shift
	mp "$@"
	if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] && notrace; then pass "$_n"; else fail "$_n ($(why))"; fi
}
# rs <name> <file> <role> <expected stdout>: resolve exits 0 and prints exactly the expected lines.
rs() {
	mp resolve "$2" "$3"
	if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = "$4" ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# rsfail <name> <status> <file> <role>: resolve exits with the status, a message on stderr, nothing on stdout.
rsfail() {
	mp resolve "$3" "$4"
	if [ "$rc" -eq "$2" ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}

echo "== S23-AC-2: a valid file is accepted"
H=$bare
ok "S23-AC-2: check accepts the valid file naming haiku, sonnet and opus and all five efforts (exit 0, the single line OK)" "$fx/valid.json" -
ok "S23-AC-2: check accepts a valid file that names no sonnet" "$fx/valid-no-sonnet.json" -
mut "$w/one-rung.json" "d['implementer']['ladder'] = d['implementer']['ladder'][:1]" &&
	ok "S23-AC-2: a ladder of one rung is a non-empty ladder and is accepted" "$w/one-rung.json" -
PYOPT='-I -S'
ok "S23-AC-2: check runs under python3 -I -S, so it needs nothing but the standard library" "$fx/valid.json" -
PYOPT=-I

echo "== S23-AC-2: one invalid fixture per rule, exit 1 and a line naming the key path"
bad "S23-AC-2: an unknown key (invalid-unknown-key.json) is named: allow_overage" "$fx/invalid-unknown-key.json" - allow_overage
bad "S23-AC-2: a file with no version (invalid-no-version.json) is rejected naming version" "$fx/invalid-no-version.json" - version
bad "S23-AC-2: a missing role (invalid-missing-role.json) is named: final_reviewer" "$fx/invalid-missing-role.json" - final_reviewer
bad "S23-AC-2: an empty ladder (invalid-empty-ladder.json) is named: implementer.ladder" "$fx/invalid-empty-ladder.json" - implementer.ladder
bad "S23-AC-2: an effort outside the five levels (invalid-effort.json) is named: triage.effort" "$fx/invalid-effort.json" - triage.effort
bad "S23-AC-2: a raw model id (invalid-raw-model-id.json) is named: orchestrator.model" "$fx/invalid-raw-model-id.json" - orchestrator.model
bad "S23-AC-2: a file that is a JSON array, not an object (invalid-not-object.json), is named: (top)" "$fx/invalid-not-object.json" - "(top)"
bad "S23-AC-2: a file that is not valid JSON (invalid-not-json.json) is named: (top), without a traceback" "$fx/invalid-not-json.json" - "(top)"
bad "S23-AC-2: a file with three problems (invalid-multiple.json) gets one line for each, naming its key path" "$fx/invalid-multiple.json" - version tester.effort "implementer.ladder[1].model"
H=$home
unm "S23-AC-2: with a profile that has a BASE_URL, no MODEL_SONNET and no MODEL, a file naming sonnet (invalid-unmapped-tier.json) is rejected with a line naming the key path, the tier and the profile" "$fx/invalid-unmapped-tier.json" dsgapS sonnet final_reviewer.model
H=$bare
n=0 sweep=0
for f in "$fx"/invalid-*.json; do
	[ -f "$f" ] || continue
	n=$((n + 1))
	H=$home
	chk "$f" dsgapS
	if [ "$rc" -eq 1 ] && [ -s "$tmp/out" ] && notrace; then pass "S23-AC-2: $(basename "$f") is rejected (exit 1, a problem line)"; else sweep=$((sweep + 1)); fail "S23-AC-2: $(basename "$f") is rejected ($(why))"; fi
done
H=$bare
if [ "$n" -ge 8 ] && [ "$sweep" -eq 0 ]; then
	pass "S23-AC-2: scheduler/testdata/models/ holds an invalid file for each of the eight rules that make a file, and check rejects every one (found $n)"
else
	fail "S23-AC-2: scheduler/testdata/models/ holds an invalid file for each of the eight rules that make a file, and check rejects every one (found $n, $sweep not rejected)"
fi

echo "== S23-AC-2: an unreadable path exits 2"
exit2 "S23-AC-2: a missing file exits 2, a message on stderr, nothing on stdout" check "$w/no-such-policy.json"
exit2 "S23-AC-2: a missing file exits 2 with --profile too" check "$w/no-such-policy.json" --profile anthropic
mkdir "$w/a-folder"
exit2 "S23-AC-2: a folder in the file's place exits 2" check "$w/a-folder"
: >"$w/a-plain-file"
exit2 "S23-AC-2: a path below a regular file exits 2" check "$w/a-plain-file/models.json"
: >"$w/mode000.json"
chmod 000 "$w/mode000.json"
if [ -r "$w/mode000.json" ]; then
	echo "# note: this user reads a mode 000 file (it is root), so the no-permission case is not run; the folder cases stand for an unreadable path"
else
	exit2 "S23-AC-2: a file without read permission exits 2" check "$w/mode000.json"
fi
exit2 "S23-AC-2: resolve on a missing file exits 2" resolve "$w/no-such-policy.json" orchestrator
exit2 "S23-AC-2: resolve on a folder exits 2" resolve "$w/a-folder" orchestrator

echo "== S23-AC-2: the keys and values of the format, one problem each"
for r in orchestrator triage tester slice_reviewer final_reviewer pickup implementer; do
	mut "$w/missing-$r.json" "del d['$r']" &&
		bad "S23-AC-2: a file without the $r role is rejected naming $r" "$w/missing-$r.json" - "$r"
done
printf '{}\n' >"$w/empty-object.json"
bad "S23-AC-2: an empty object has a problem for version and for each of the seven roles" "$w/empty-object.json" - version orchestrator triage tester slice_reviewer final_reviewer pickup implementer
mut "$w/version-2.json" "d['version'] = 2" && bad "S23-AC-2: version 2 is rejected naming version" "$w/version-2.json" - version
mut "$w/version-true.json" "d['version'] = True" && bad "S23-AC-2: version true is not the number 1: rejected naming version" "$w/version-true.json" - version
mut "$w/version-str.json" "d['version'] = '1'" && bad "S23-AC-2: version \"1\" is not the number 1: rejected naming version" "$w/version-str.json" - version
mut "$w/unknown-role-key.json" "d['orchestrator']['thinking'] = 'on'" &&
	bad "S23-AC-2: an unknown key inside a role is named: orchestrator.thinking" "$w/unknown-role-key.json" - orchestrator.thinking
mut "$w/unknown-impl-key.json" "d['implementer']['budget'] = 3" &&
	bad "S23-AC-2: an unknown key inside implementer is named: implementer.budget" "$w/unknown-impl-key.json" - implementer.budget
mut "$w/unknown-rung-key.json" "d['implementer']['ladder'][1]['budget'] = 3" &&
	bad "S23-AC-2: an unknown key inside a rung is named: implementer.ladder[1].budget" "$w/unknown-rung-key.json" - "implementer.ladder[1].budget"
mut "$w/role-string.json" "d['orchestrator'] = 'opus'" &&
	bad_in "S23-AC-2: a role that is a string, not an object, is named: orchestrator" "$w/role-string.json" - orchestrator
mut "$w/impl-string.json" "d['implementer'] = 'opus'" &&
	bad_in "S23-AC-2: implementer as a string is named: implementer" "$w/impl-string.json" - implementer
mut "$w/role-list.json" "d['pickup'] = ['haiku', 'low']" &&
	bad_in "S23-AC-2: a role that is a list is named: pickup" "$w/role-list.json" - pickup
mut "$w/no-model.json" "del d['tester']['model']" &&
	bad "S23-AC-2: a role without model is named: tester.model" "$w/no-model.json" - tester.model
mut "$w/no-effort.json" "del d['tester']['effort']" &&
	bad "S23-AC-2: a role without effort is named: tester.effort" "$w/no-effort.json" - tester.effort
i=0
for e in "'ultra'" "'High'" "''" "5" "None" "['high']"; do
	i=$((i + 1))
	mut "$w/effort-$i.json" "d['tester']['effort'] = $e" &&
		bad "S23-AC-2: an effort of $e is outside the five levels: named tester.effort" "$w/effort-$i.json" - tester.effort
done
i=0
for m in "'deepseek-flash[1m]'" "'inherit'" "'fast'" "'Opus'" "''" "3" "None" "['opus']" "{'a': 1}"; do
	i=$((i + 1))
	mut "$w/model-$i.json" "d['tester']['model'] = $m" &&
		bad "S23-AC-2: a model of $m is no tier alias: named tester.model" "$w/model-$i.json" - tester.model
done
mut "$w/ladder-obj.json" "d['implementer']['ladder'] = {}" &&
	bad_in "S23-AC-2: a ladder that is an object is named: implementer.ladder" "$w/ladder-obj.json" - implementer.ladder
mut "$w/ladder-str.json" "d['implementer']['ladder'] = 'opus'" &&
	bad_in "S23-AC-2: a ladder that is a string is named: implementer.ladder" "$w/ladder-str.json" - implementer.ladder
mut "$w/ladder-null.json" "d['implementer']['ladder'] = None" &&
	bad_in "S23-AC-2: a null ladder is named: implementer.ladder" "$w/ladder-null.json" - implementer.ladder
mut "$w/ladder-gone.json" "d['implementer'] = {}" &&
	bad "S23-AC-2: implementer without a ladder is named: implementer.ladder" "$w/ladder-gone.json" - implementer.ladder
mut "$w/impl-flat.json" "d['implementer'] = {'model': 'opus', 'effort': 'high'}" &&
	bad_in "S23-AC-2: implementer given as a model and effort pair, not a ladder, is named: implementer.ladder" "$w/impl-flat.json" - implementer.ladder
mut "$w/rung-string.json" "d['implementer']['ladder'][0] = 'opus'" &&
	bad_in "S23-AC-2: a rung that is a string is named: implementer.ladder[0]" "$w/rung-string.json" - "implementer.ladder[0]"
mut "$w/rung-no-model.json" "del d['implementer']['ladder'][0]['model']" &&
	bad "S23-AC-2: a rung without model is named: implementer.ladder[0].model" "$w/rung-no-model.json" - "implementer.ladder[0].model"
mut "$w/rung-no-effort.json" "del d['implementer']['ladder'][2]['effort']" &&
	bad "S23-AC-2: a rung without effort is named: implementer.ladder[2].effort" "$w/rung-no-effort.json" - "implementer.ladder[2].effort"
mut "$w/rung-effort.json" "d['implementer']['ladder'][1]['effort'] = 'ultra'" &&
	bad "S23-AC-2: an effort outside the five levels in a rung is named: implementer.ladder[1].effort" "$w/rung-effort.json" - "implementer.ladder[1].effort"
mut "$w/rung-inherit.json" "d['implementer']['ladder'][0]['model'] = 'inherit'" &&
	bad "S23-AC-2: inherit as a rung's model is named: implementer.ladder[0].model" "$w/rung-inherit.json" - "implementer.ladder[0].model"
: >"$w/empty-file.json"
bad "S23-AC-2: an empty file is not valid JSON: named (top), exit 1" "$w/empty-file.json" - "(top)"
printf 'null\n' >"$w/null.json"
bad "S23-AC-2: a file holding null is not an object: named (top)" "$w/null.json" - "(top)"
printf '"opus"\n' >"$w/string.json"
bad "S23-AC-2: a file holding a string is not an object: named (top)" "$w/string.json" - "(top)"
{ cat "$fx/valid.json"; echo 'trailing'; } >"$w/trailing.json"
bad "S23-AC-2: a valid object followed by other text is not valid JSON: named (top)" "$w/trailing.json" - "(top)"
printf '\377\376{}\n' >"$w/not-utf8.json"
bad "S23-AC-2: a file that is not UTF-8 text is not valid JSON: named (top), exit 1, no traceback" "$w/not-utf8.json" - "(top)"

echo "== S23-AC-7: a file naming claude-opus-5-5 fails validation, under every profile"
H=$bare
bad "S23-AC-7: a file naming claude-opus-5-5 fails validation, naming orchestrator.model" "$fx/invalid-raw-model-id.json" - orchestrator.model
bad "S23-AC-7: a file naming claude-opus-5-5 fails validation under --profile anthropic with no profile file" "$fx/invalid-raw-model-id.json" anthropic orchestrator.model
H=$home
bad "S23-AC-7: a file naming claude-opus-5-5 fails validation under a profile that maps every tier (fulldeep)" "$fx/invalid-raw-model-id.json" fulldeep orchestrator.model
mut "$w/flash.json" "d['final_reviewer']['model'] = 'deepseek-flash[1m]'" &&
	bad "S23-AC-7: the one model a profile maps (deepseek-flash[1m]) is still a raw id, not a tier: named final_reviewer.model" "$w/flash.json" flashds final_reviewer.model
H=$bare
for r in orchestrator triage tester slice_reviewer final_reviewer pickup; do
	mut "$w/raw-$r.json" "d['$r']['model'] = 'claude-opus-5-5'" &&
		bad "S23-AC-7: claude-opus-5-5 as the $r model fails validation, naming $r.model" "$w/raw-$r.json" - "$r.model"
done
for i in 0 1 2; do
	mut "$w/raw-rung$i.json" "d['implementer']['ladder'][$i]['model'] = 'claude-opus-5-5'" &&
		bad "S23-AC-7: claude-opus-5-5 as the model of rung $i fails validation, naming implementer.ladder[$i].model" "$w/raw-rung$i.json" - "implementer.ladder[$i].model"
done
rsfail "S23-AC-7: resolve refuses a file naming claude-opus-5-5 (exit 1, a message on stderr, nothing on stdout)" 1 "$fx/invalid-raw-model-id.json" triage

echo "== S23-AC-2: the profile cases"
H=$bare
ok "S23-AC-2: with --profile anthropic and no profile file, a file naming haiku, sonnet and opus is accepted" "$fx/valid.json" anthropic
exit2 "S23-AC-2: a profile with no file in this home is no profile: exit 2" check "$fx/valid.json" --profile fulldeep
exit2 "S23-AC-2: an unknown profile name exits 2" check "$fx/valid.json" --profile nosuchprofile
H=$home
exit2 "S23-AC-2: an unknown profile name exits 2 when other profiles exist" check "$fx/valid.json" --profile nosuchprofile
ok "S23-AC-2: with --profile anthropic and a profile file naming a BASE_URL (S18 never reads it), a file naming haiku, sonnet and opus is accepted" "$fx/valid.json" anthropic
ok "S23-AC-2: a profile that keys every tier accepts a file naming haiku, sonnet and opus" "$fx/valid.json" fulldeep
ok "S23-AC-2: a profile with only MODEL accepts a file naming haiku, sonnet and opus (MODEL maps each tier)" "$fx/valid.json" onemodel
ok "S23-AC-2: a profile with MODEL and MODEL_HAIKU accepts a file naming haiku, sonnet and opus" "$fx/valid.json" modelplus
ok "S23-AC-2: a profile without a BASE_URL and one MODEL_HAIKU maps every tier natively: a file naming haiku, sonnet and opus is accepted" "$fx/valid.json" nobase
ok "S23-AC-2: a profile without a BASE_URL and no MODEL key maps every tier natively: a file naming haiku, sonnet and opus is accepted" "$fx/valid.json" nobase2
ok "S23-AC-2: under the profile with no sonnet mapping a file that names only haiku and opus is accepted" "$fx/valid-no-sonnet.json" dsgapS
ok "S23-AC-2: without --profile no tier is checked against a profile: a file naming sonnet is accepted" "$fx/invalid-unmapped-tier.json" -
unm "S23-AC-2: a profile with a BASE_URL, no MODEL_SONNET and no MODEL rejects each place a file names sonnet, with its key path, the tier and the profile" "$fx/valid.json" dsgapS sonnet triage.model slice_reviewer.model "implementer.ladder[1].model"
unm "S23-AC-2: a profile with a BASE_URL, no MODEL_HAIKU and no MODEL rejects each place a file names haiku, and only those" "$fx/valid.json" dsgapH haiku tester.model pickup.model "implementer.ladder[0].model"
unm "S23-AC-2: a profile with a BASE_URL, no MODEL_OPUS and no MODEL rejects each place a file names opus, and only those" "$fx/valid.json" dsgapO opus orchestrator.model final_reviewer.model "implementer.ladder[2].model"
unm "S23-AC-2: a profile file written with comments, blank lines and blanks around keys and values is read as S18 reads it: sonnet is unmapped" "$fx/invalid-unmapped-tier.json" spacedgap sonnet final_reviewer.model
unm "S23-AC-2: an empty MODEL_SONNET is no mapping: sonnet is unmapped" "$fx/invalid-unmapped-tier.json" emptysonnet sonnet final_reviewer.model
unm "S23-AC-2: an empty MODEL is no mapping: sonnet is unmapped" "$fx/invalid-unmapped-tier.json" emptymodel sonnet final_reviewer.model
bad "S23-AC-2: an unknown key is a problem under every profile (fulldeep)" "$fx/invalid-unknown-key.json" fulldeep allow_overage
bad "S23-AC-2: a missing role is a problem under every profile (onemodel)" "$fx/invalid-missing-role.json" onemodel final_reviewer
H=$bare

echo "== S23-AC-2: resolve prints a role's tier and effort"
rs "S23-AC-2: resolve orchestrator prints its tier and effort" "$fx/valid.json" orchestrator "opus high"
rs "S23-AC-2: resolve triage prints its tier and effort" "$fx/valid.json" triage "sonnet medium"
rs "S23-AC-2: resolve tester prints its tier and effort" "$fx/valid.json" tester "haiku xhigh"
rs "S23-AC-2: resolve slice_reviewer prints its tier and effort" "$fx/valid.json" slice_reviewer "sonnet high"
rs "S23-AC-2: resolve final_reviewer prints its tier and effort" "$fx/valid.json" final_reviewer "opus max"
rs "S23-AC-2: resolve pickup prints its tier and effort" "$fx/valid.json" pickup "haiku low"
rs "S23-AC-2: resolve implementer prints one line per rung, in the ladder's order" "$fx/valid.json" implementer "haiku medium${NL}sonnet max${NL}opus xhigh"
rs "S23-AC-2: resolve implementer of a one-rung ladder prints one line" "$w/one-rung.json" implementer "haiku medium"
rsfail "S23-AC-2: resolve of an unknown role exits 1, a message on stderr, nothing on stdout" 1 "$fx/valid.json" nosuchrole
rsfail "S23-AC-2: resolve of a key that is no role (version) exits 1" 1 "$fx/valid.json" version
rsfail "S23-AC-2: resolve takes the role's exact name (Orchestrator is unknown)" 1 "$fx/valid.json" Orchestrator
rsfail "S23-AC-2: resolve of an invalid file (unknown key) exits 1 although the role's pair is fine" 1 "$fx/invalid-unknown-key.json" orchestrator
rsfail "S23-AC-2: resolve of an invalid file (empty ladder) exits 1" 1 "$fx/invalid-empty-ladder.json" implementer
rsfail "S23-AC-2: resolve of an invalid file checks the whole file: a bad effort of triage stops resolve of orchestrator" 1 "$fx/invalid-effort.json" orchestrator
rsfail "S23-AC-2: resolve of a file that is not valid JSON exits 1" 1 "$fx/invalid-not-json.json" orchestrator
rsfail "S23-AC-2: resolve of a file that is not an object exits 1" 1 "$fx/invalid-not-object.json" orchestrator

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S23 models.py checks"
