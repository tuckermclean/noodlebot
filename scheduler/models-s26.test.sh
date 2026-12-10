#!/bin/sh
# S26 codex-profile (slice 2): scheduler/models.py check --profile under a codex profile. Covers S26-AC-7: with a valid
# policy naming haiku, sonnet and opus, the check passes for a codex profile (the built-in `codex` with a profile file of
# its name, and a file with HARNESS=codex) that maps every tier the policy names, accepts each of the five efforts under
# it, and exits 1 with a line naming the tier and the profile when the profile leaves a named tier unmapped, the built-in
# `codex` with no profile file included. The S23 cases of scheduler/models.test.sh stay as they are.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/models.py check FILE --profile NAME
#     HARNESS is a key a profile file may hold. NAME is a codex profile when it is the built-in `codex` (its file is
#     optional: an absent $HOME/.config/noodlebot/profiles/codex means no settings) or its file holds HARNESS=codex. For a
#     codex profile a tier is unmapped exactly when its MODEL_HAIKU / MODEL_SONNET / MODEL_OPUS key is missing or empty:
#     MODEL (no fallback under codex) and BASE_URL play no part. An unmapped tier is a stdout line as before:
#     "<key path>: tier <tier> is not mapped by profile NAME", exit 1. All five efforts are valid under it. Profiles that
#     are not codex profiles (no HARNESS, anthropic) are checked as before.
#
# Every case is a PASS or FAIL line of its own and the file runs to its end; while scheduler/models.py does not exist each
# case sees the status 127, so no case passes without the subject. All scratch is under one mktemp directory.
#
#   sh scheduler/models-s26.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_HARNESS
fx=$src/testdata/models
w=$tmp/S26
mkdir -p "$w" || exit 1
NL='
'
url=https://ds.example/anthropic

# Homes. $hnone: no ~/.config at all (the built-in codex with no profile file). $hbuilt: a profile file named codex that
# holds only tier keys (GPT marker names). $hfiles: profile files of other names.
hnone=$w/home-none
hbuilt=$w/home-builtin
hfiles=$w/home-files
mkdir -p "$hnone" "$hbuilt/.config/noodlebot/profiles" "$hfiles/.config/noodlebot/profiles" || exit 1
mkprof() { _h=$1 _p=$2; shift 2; printf '%s\n' "$@" >"$_h/.config/noodlebot/profiles/$_p"; }
mkprof "$hbuilt" codex MODEL_HAIKU=gpt-marker-haiku MODEL_SONNET=gpt-marker-sonnet MODEL_OPUS=gpt-marker-opus
mkprof "$hfiles" mycodex HARNESS=codex MODEL_HAIKU=gpt-marker-haiku MODEL_SONNET=gpt-marker-sonnet MODEL_OPUS=gpt-marker-opus
# only the tiers a policy names: MODEL_SONNET alone, and MODEL_HAIKU + MODEL_OPUS
mkprof "$hfiles" sonly HARNESS=codex MODEL_SONNET=gpt-marker-sonnet
mkprof "$hfiles" hoonly HARNESS=codex MODEL_HAIKU=gpt-marker-haiku MODEL_OPUS=gpt-marker-opus
# a tier unmapped: the sonnet gap, and the sonnet gap with MODEL set (MODEL is no fallback under codex)
mkprof "$hfiles" cxgap HARNESS=codex MODEL_HAIKU=gpt-marker-haiku MODEL_OPUS=gpt-marker-opus
mkprof "$hfiles" cxgapmodel HARNESS=codex MODEL=gpt-x MODEL_HAIKU=gpt-marker-haiku MODEL_OPUS=gpt-marker-opus
# an empty value is no value
mkprof "$hfiles" cxempty HARNESS=codex MODEL_HAIKU=gpt-marker-haiku MODEL_SONNET= MODEL_OPUS=gpt-marker-opus
# a BASE_URL and MODEL, no tier key: under codex BASE_URL plays no part, every tier is unmapped
mkprof "$hfiles" cxbase HARNESS=codex "BASE_URL=$url" MODEL=gpt-x
# no HARNESS: a profile with a BASE_URL and no sonnet mapping, as before (MODEL maps nothing: it is absent)
mkprof "$hfiles" plaingap AUTH=api-key "BASE_URL=$url" TOKEN_FILE="$w/no-such-key" MODEL_HAIKU=ds-haiku MODEL_OPUS=ds-opus
# no HARNESS and no BASE_URL: native, maps every tier whatever it has
mkprof "$hfiles" plainnative AUTH=oauth
# the built-in anthropic profile's file is never read
mkprof "$hfiles" anthropic HARNESS=codex AUTH=api-key "BASE_URL=$url"

H=$hnone
# mp <models.py arguments...>: models.py as the loop runs it, HOME=$H; stdout in $tmp/out, stderr in $tmp/err, status in
# $rc (127 when scheduler/models.py does not exist).
mp() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/models.py" ]; then
		rc=127
		echo "no $src/models.py" >"$tmp/err"
		return 0
	fi
	env HOME="$H" python3 -I "$src/models.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-260)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-160)"; }
nlines() { wc -l <"$1" | tr -d ' '; }
notrace() { ! grep -q Traceback "$tmp/err"; }
# named <key path> <tier> <profile>: a stdout line starts with "<key path>:" and holds "tier <tier> is not mapped by profile <profile>".
named() {
	while IFS= read -r _l || [ -n "$_l" ]; do
		case $_l in "$1:"*) ;; *) continue ;; esac
		case $_l in *"tier $2 is not mapped by profile $3") return 0 ;; esac
	done <"$tmp/out"
	return 1
}
# ok <name> <home> <file> <profile>: check exits 0 and prints the single line OK.
ok() {
	H=$2
	mp check "$3" --profile "$4"
	if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# key paths of valid.json per tier
kp_haiku="tester.model pickup.model implementer.ladder[0].model"
kp_sonnet="triage.model slice_reviewer.model implementer.ladder[1].model"
kp_opus="orchestrator.model final_reviewer.model implementer.ladder[2].model"
# unm <name> <home> <file> <profile> <tier>...: check exits 1, with one line per place of valid.json naming each given tier
# (and only those), each naming its key path, the tier and the profile.
unm() {
	_n=$1 H=$2 _f=$3 _p=$4; shift 4
	mp check "$_f" --profile "$_p"
	_ok=1 _c=0
	for _t in "$@"; do
		eval "_kps=\$kp_$_t"
		for _k in $_kps; do _c=$((_c + 1)); named "$_k" "$_t" "$_p" || _ok=0; done
	done
	{ [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = "$_c" ] && notrace; } || _ok=0
	if [ "$_ok" = 1 ]; then pass "$_n"; else fail "$_n ($(why))"; fi
}

# Policy copies, built from the fixtures by a small python edit.
python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
def walk(f):
    for r in ("orchestrator", "triage", "tester", "slice_reviewer", "final_reviewer", "pickup"):
        f(d[r])
    for rung in d["implementer"]["ladder"]:
        f(rung)
if sys.argv[3] == "sonnet":
    walk(lambda r: r.__setitem__("model", "sonnet"))
else:
    walk(lambda r: r.__setitem__("effort", sys.argv[3]))
json.dump(d, open(sys.argv[2], "w"))' "$fx/valid.json" "$w/sonnet-only.json" sonnet || fail "S26: harness: could not build the sonnet-only policy"
for e in low medium high xhigh max; do
	python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
for r in ("orchestrator", "triage", "tester", "slice_reviewer", "final_reviewer", "pickup"):
    d[r]["effort"] = sys.argv[3]
for rung in d["implementer"]["ladder"]:
    rung["effort"] = sys.argv[3]
json.dump(d, open(sys.argv[2], "w"))' "$fx/valid.json" "$w/effort-$e.json" "$e" || fail "S26: harness: could not build the $e policy"
done

echo "== S26-AC-7: a codex profile that maps every tier the policy names passes"
ok "S26-AC-7: the built-in codex with a profile file of its name keying haiku, sonnet and opus accepts a policy naming all three" "$hbuilt" "$fx/valid.json" codex
ok "S26-AC-7: a profile file with HARNESS=codex keying haiku, sonnet and opus accepts a policy naming all three" "$hfiles" "$fx/valid.json" mycodex
ok "S26-AC-7: a codex profile mapping only MODEL_SONNET accepts a policy naming only sonnet" "$hfiles" "$w/sonnet-only.json" sonly
ok "S26-AC-7: a codex profile mapping only MODEL_HAIKU and MODEL_OPUS accepts a policy naming only haiku and opus" "$hfiles" "$fx/valid-no-sonnet.json" hoonly

echo "== S26-AC-7: all five efforts are accepted under a codex profile"
for e in low medium high xhigh max; do
	ok "S26-AC-7: a policy whose every role has effort $e is accepted under a profile file with HARNESS=codex" "$hfiles" "$w/effort-$e.json" mycodex
	ok "S26-AC-7: a policy whose every role has effort $e is accepted under the built-in codex with its profile file" "$hbuilt" "$w/effort-$e.json" codex
done

echo "== S26-AC-7: a codex profile leaving a named tier unmapped exits 1 with a line naming the tier and the profile"
unm "S26-AC-7: a HARNESS=codex file with no MODEL_SONNET leaves sonnet unmapped: each place naming sonnet, with its key path, the tier and the profile" "$hfiles" "$fx/valid.json" cxgap sonnet
unm "S26-AC-7: MODEL is no fallback under codex: a HARNESS=codex file with MODEL=gpt-x and no MODEL_SONNET still leaves sonnet unmapped" "$hfiles" "$fx/valid.json" cxgapmodel sonnet
unm "S26-AC-7: an empty MODEL_SONNET is no mapping under codex" "$hfiles" "$fx/valid.json" cxempty sonnet
unm "S26-AC-7: BASE_URL plays no part under codex: a HARNESS=codex file with a BASE_URL and MODEL but no tier key leaves haiku, sonnet and opus unmapped" "$hfiles" "$fx/valid.json" cxbase haiku sonnet opus
unm "S26-AC-7: the built-in codex with no profile file leaves haiku, sonnet and opus unmapped, a line for each, naming the profile codex" "$hnone" "$fx/valid.json" codex haiku sonnet opus
# sonnet-only.json names sonnet in all nine places (six roles, three ladder rungs)
kp_sonnet_v=$kp_sonnet
kp_sonnet="orchestrator.model triage.model tester.model slice_reviewer.model final_reviewer.model pickup.model implementer.ladder[0].model implementer.ladder[1].model implementer.ladder[2].model"
unm "S26-AC-7: the built-in codex with no profile file leaves only sonnet unmapped for a policy naming only sonnet" "$hnone" "$w/sonnet-only.json" codex sonnet
kp_sonnet=$kp_sonnet_v
unm "S26-AC-7: a codex profile mapping only haiku and opus leaves sonnet unmapped for a policy naming all three tiers" "$hfiles" "$fx/valid.json" hoonly sonnet
unm "S26-AC-7: a codex profile mapping only MODEL_SONNET leaves haiku and opus unmapped for a policy naming all three tiers" "$hfiles" "$fx/valid.json" sonly haiku opus

echo "== S26-AC-7: profiles that are not codex profiles are checked as before"
unm "S26-AC-7: a profile without HARNESS, with a BASE_URL and no MODEL_SONNET and no MODEL still leaves sonnet unmapped" "$hfiles" "$fx/valid.json" plaingap sonnet
ok "S26-AC-7: a profile without HARNESS and without a BASE_URL still maps every tier natively" "$hfiles" "$fx/valid.json" plainnative
ok "S26-AC-7: the built-in anthropic profile with no profile file still accepts the valid policy" "$hnone" "$fx/valid.json" anthropic
ok "S26-AC-7: the built-in anthropic profile's file is never read (HARNESS=codex and a BASE_URL in it change nothing)" "$hfiles" "$fx/valid.json" anthropic

if [ "$fails" -ne 0 ]; then echo "FAIL: $fails check(s) failed"; exit 1; fi
echo "PASS: all S26 models.py codex-profile checks"
