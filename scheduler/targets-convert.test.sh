#!/bin/sh
# S49 inference target converter (slice 2): scheduler/targets.py convert turns a model policy (version 1 or 2), the
# catalog and the profiles into a candidate inference.json, or says which choices are needed. Covers S49-AC-2.
# Fixtures: scheduler/testdata/targets/convert/ (@HOME@ in an expected file stands for the scratch HOME). The profiles
# are written here. SENTINEL marks profile text and secrets: no output may hold it.
#
# The interface these tests pin:
#   python3 -I scheduler/targets.py convert --policy FILE [--catalog FILE] [--profiles DIR] [--order a,b]
#                                           [--choices FILE] --out FILE
#   exit 0: the candidate is at --out (json, indent 2, sorted keys, mode 0600) and passes check.
#   exit 1: one stdout line per ambiguity, "PATH: ..." with PATH the choices path (a "choices." prefix is accepted);
#           nothing written.
#   exit 2: unreadable or invalid input, unknown choices key, --out that is an input or inside the profiles folder.
#
#   sh scheduler/targets-convert.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_PROFILES SCHED_HARNESS
fx=$src/testdata/targets/convert
umask 022

HOME=$tmp/home
export HOME
conf=$HOME/.config/noodlebot
prof=$conf/profiles
alt=$tmp/failover-profiles
in=$tmp/in
mkdir -p "$prof" "$alt" "$in" || exit 1
cp "$fx"/*-policy.json "$fx"/*-catalog.json "$fx"/*-choices.json "$in/" || exit 1
for f in paid work meter nometer; do echo SENTINEL-secret-content >"$conf/SENTINEL-$f.key"; done
echo MONTHLY_USD=987654.321 >"$conf/budget"

# profile <file> <KEY=value>...: a profile with a comment and an unknown key that no output may show.
profile() {
	_f=$1
	shift
	{ echo '# SENTINEL-comment'; printf '%s\n' "$@"; echo 'NOTE=SENTINEL-note'; } >"$_f"
}
profile "$prof/work" AUTH=oauth "TOKEN_FILE=$conf/SENTINEL-work.key" MAX_SESSIONS=1
profile "$prof/meter" AUTH=api-key BASE_URL=https://meter.example.test/api "TOKEN_FILE=$conf/SENTINEL-meter.key" METERED=1 \
	MAX_SESSIONS=2 COOLDOWN=45 SPEND_RESERVE_USD=1.5 SPEND_UNKNOWN_USD=2 SPEND_LIMIT_USD=25
profile "$prof/local" AUTH=none BASE_URL=http://127.0.0.1:8080 METERED=1
profile "$prof/nometer" AUTH=api-key BASE_URL=https://nometer.example.test/api "TOKEN_FILE=$conf/SENTINEL-nometer.key"
profile "$prof/noauth" BASE_URL=https://noauth.example.test/api METERED=1
profile "$prof/notoken" AUTH=oauth
profile "$alt/cx" HARNESS=codex MODEL=SENTINEL-unused-model MODEL_OPUS=gpt-big-test
profile "$alt/paid" AUTH=api-key BASE_URL=https://paid.example.test/api "TOKEN_FILE=$conf/SENTINEL-paid.key" METERED=1 \
	MODEL=paid-base-test MODEL_OPUS=paid-big-test MAX_SESSIONS=4 COOLDOWN=90 SPEND_RESERVE_USD=0.5 SPEND_UNKNOWN_USD=3 \
	SPEND_LIMIT_USD=40

snapshot() { find "$in" "$conf" "$alt" -type f -exec ls -l {} + -exec cksum {} +; }
snapshot >"$tmp/before"

# cv <convert arguments...>: standard output in $tmp/out, standard error in $tmp/err, the status in $rc.
cv() {
	rc=0
	python3 -I -B "$src/targets.py" convert "$@" >"$tmp/out" 2>"$tmp/err" || rc=$?
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-300)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-200)"; }
clean() { ! grep -qi sentinel "$tmp/out" "$tmp/err" && ! grep -q Traceback "$tmp/err"; }
# fresh: an empty folder for the next --out, $o.
n=0
fresh() {
	n=$((n + 1))
	mkdir "$tmp/out$n" || exit 1
	o=$tmp/out$n/inference.json
}
nothing() { [ -z "$(ls -A "$tmp/out$n")" ]; }

v1="--policy $in/v1-policy.json"
fo="--policy $in/failover-policy.json --profiles $alt --order anthropic,cx,paid"
v2="--policy $in/v2-policy.json --catalog $in/v2-catalog.json"
am="--policy $in/ambiguous-policy.json --catalog $in/ambiguous-catalog.json"

# same <criterion text> <expected fixture> <arguments...>: exit 0, the candidate is the expected one, written the pinned
# way, passes check, and a second run over it gives the same bytes. (The arguments hold no spaces within a word.)
same() {
	_name=$1 _exp=$2
	shift 2
	fresh
	cv "$@" --out "$o"
	if [ "$rc" != 0 ] || [ ! -f "$o" ] || ! clean; then
		fail "S49-AC-2 $_name ($(why))"
		fail "S49-AC-2 $_name: the candidate passes check and repeated runs are byte-identical (no candidate)"
		return
	fi
	if _msg=$(python3 -I -B - "$o" "$fx/$_exp" "$HOME" <<'PY' 2>&1
import json, os, stat, sys
path, expected, home = sys.argv[1:]
text = open(path).read()
got = json.loads(text)
want = json.loads(open(expected).read().replace("@HOME@", home))
assert stat.S_IMODE(os.stat(path).st_mode) == 0o600, "mode is not 0600"
assert text.rstrip("\n") == json.dumps(got, indent=2, sort_keys=True), "not indent 2 with sorted keys"
for w in ("SENTINEL-secret", "SENTINEL-comment", "SENTINEL-note", "SENTINEL-unused", "987654"):
    assert w not in text, "the candidate holds " + w
# a codex target whose max effort was chosen anew has no pinned name
if "cx-opus-X" in want["targets"]:
    old = [t for r in got["ladder"] for t in r if t.startswith("cx-opus-")]
    assert len(old) == 1, "one codex opus target in the ladder"
    got["targets"]["cx-opus-X"] = got["targets"].pop(old[0])
    got["ladder"] = [["cx-opus-X" if t == old[0] else t for t in r] for r in got["ladder"]]
for k in sorted(set(got) | set(want)):
    if got.get(k) != want.get(k):
        sys.exit("%s differs: %s" % (k, json.dumps(got.get(k), sort_keys=True)[:300]))
PY
	); then pass "S49-AC-2 $_name"; else fail "S49-AC-2 $_name ($(printf '%s' "$_msg" | tail -n 1))"; fi
	cp "$o" "$tmp/first"
	_chk=$(python3 -I -B "$src/targets.py" check "$o" 2>&1)
	cv "$@" --out "$o"
	if [ "$_chk" = OK ] && [ "$rc" = 0 ] && cmp -s "$o" "$tmp/first"; then
		pass "S49-AC-2 $_name: the candidate passes check and repeated runs are byte-identical"
	else fail "S49-AC-2 $_name: the candidate passes check and repeated runs are byte-identical (check: $_chk; $(why))"; fi
}

# asks <criterion text> <paths, sorted, space-separated> <arguments...>: exit 1, exactly one line per path, no file.
asks() {
	_name=$1 _want=$2
	shift 2
	fresh
	cv "$@" --out "$o"
	_got=$(sed -n 's/^\(choices\.\)\{0,1\}\([A-Za-z0-9_.-]*\): ..*/\2/p' "$tmp/out" | LC_ALL=C sort | tr '\n' ' ')
	if [ "$rc" = 1 ] && [ "${_got% }" = "$_want" ] && [ "$(wc -l <"$tmp/out")" = "$(echo "$_want" | wc -w)" ] &&
		nothing && clean; then
		pass "S49-AC-2 $_name"
	else fail "S49-AC-2 $_name, wants $_want ($(why))"; fi
}

# --- unambiguous version 2 -----------------------------------------------------------------------------------------------
# shellcheck disable=SC2086
same "a version 2 policy converts to the exact candidate, old attempt budgets kept" v2-expected.json $v2

# --- version 1 with choices ----------------------------------------------------------------------------------------------
models_and_difficult="models.anthropic.haiku models.anthropic.opus models.anthropic.sonnet roles.difficult"
asks "version 1 asks each anthropic model and the difficult role" "$models_and_difficult" $v1
echo '{"models": {"anthropic": {"haiku": "h-test", "sonnet": "s-test", "opus": "o-test"}}}' >"$tmp/models-only.json"
asks "choices given in part leave only the rest asked" "roles.difficult" $v1 --choices "$tmp/models-only.json"
same "version 1 with choices converts to the exact candidate, old attempt budgets kept" v1-expected.json \
	$v1 --choices "$in/v1-choices.json"

asks "a failover order asks each model, price, codex max effort and unmatched role" \
	"billing.paid efforts.cx.max models.anthropic.haiku models.anthropic.opus models.cx.haiku roles.difficult roles.triage" $fo
if grep -qE '^(choices\.)?efforts\.cx\.max: .*xhigh' "$tmp/out"; then pass "S49-AC-2 the codex max line offers the efforts"
else fail "S49-AC-2 the codex max line offers the efforts ($(why))"; fi
same "choices resolve the failover order into rungs in that order" failover-expected.json $fo --choices "$in/failover-choices.json"

echo '{"models": {"anthropic": {"haiku": "h-test", "sonnet": "s-test", "opus": "o-test"}}, "roles": {"difficult": {"rung": 1}}, "ladder": [["anthropic-haiku-high"], ["anthropic-opus-max"]]}' >"$tmp/ladder.json"
asks "a chosen ladder that the implementer's rungs do not match asks its binding" "roles.implementer" $v1 --choices "$tmp/ladder.json"

# --- version 2 with pools lacking a price or a credential ----------------------------------------------------------------
asks "version 2 asks the missing price, credentials and role" \
	"billing.nometer credentials.noauth credentials.notoken roles.orchestrator" $am
fresh
cv $am --choices "$in/ambiguous-choices.json" --out "$o"
if [ "$rc" = 0 ] && clean && _msg=$(python3 -I -B - "$o" <<'PY' 2>&1
import json, sys
c = json.load(open(sys.argv[1]))
tok = {"file": "~/.config/noodlebot/notoken.token"}
assert c["roles"]["orchestrator"] == {"target": "b-high"}, "role choice"
assert c["ladder"] == [["a-low", "b-low", "c-low"]], "ladder"
assert c["targets"]["a-low"]["billing"] == {"input_usd_per_mtok": 2, "output_usd_per_mtok": 8}, "billing choice"
assert "subscription" not in c["pools"]["nometer"] and "subscription" not in c["providers"]["nometer"], "nometer is metered"
assert c["providers"]["noauth"]["credential"] == {"env": "NOAUTH_KEY"}, "noauth credential"
assert c["providers"]["notoken"]["credential"] == tok, "notoken provider credential"
assert c["subscriptions"]["notoken"]["quota"]["credential"] == tok, "notoken quota credential"
PY
); then pass "S49-AC-2 choices give the price, credentials and role"
else fail "S49-AC-2 choices give the price, credentials and role ($(why) ${_msg:-})"; fi

# A name collision after "_" replacement.
cat >"$tmp/collide.json" <<'EOC'
{"version": 1, "models": [
 {"name": "a/b", "pool": "anthropic", "model": "one-test", "efforts": ["low"], "tier": 1, "cost": "subscription"},
 {"name": "a_b", "pool": "anthropic", "model": "two-test", "efforts": ["low"], "tier": 1, "cost": "subscription"}]}
EOC
fresh
# the ambiguous policy's orchestrator rung needs effort high, which neither model has: it gets low here
sed 's/"high"/"low"/' "$in/ambiguous-policy.json" >"$tmp/low-policy.json"
cv --policy "$tmp/low-policy.json" --catalog "$tmp/collide.json" --out "$o"
if [ "$rc" = 1 ] && [ -s "$tmp/out" ] && nothing && clean; then pass "S49-AC-2 two names that become one are refused"
else fail "S49-AC-2 two names that become one are refused ($(why))"; fi

fresh
echo old >"$o"
cv $v1 --out "$o"
if [ "$rc" = 1 ] && [ "$(cat "$o")" = old ] && [ "$(ls -A "$tmp/out$n")" = inference.json ]; then
	pass "S49-AC-2 an unresolved run leaves an existing output as it was"
else fail "S49-AC-2 an unresolved run leaves an existing output as it was ($(why))"; fi

# --- exit 2 --------------------------------------------------------------------------------------------------------------
# refused <what> <arguments...>: exit 2, a message on stderr that is not the usage line, no stdout.
refused() {
	_name=$1
	shift
	cv "$@"
	if [ "$rc" = 2 ] && [ -s "$tmp/err" ] && ! grep -q '^usage:' "$tmp/err" && [ ! -s "$tmp/out" ] && clean && nothing; then
		pass "S49-AC-2 exit 2: $_name"
	else fail "S49-AC-2 exit 2: $_name ($(why))"; fi
}
printf '{"version": 1, "SENTINEL-value": 1}\n' >"$tmp/bad-policy.json"
printf 'SENTINEL not json\n' >"$tmp/notjson.json"
printf '{"version": 1, "models": "SENTINEL-value"}\n' >"$tmp/bad-catalog.json"
printf '{"SENTINEL-key": {}}\n' >"$tmp/bad-key.json"
mkdir "$tmp/bad-profiles"
printf 'AUTH=oauth\nSENTINEL-not-a-setting\n' >"$tmp/bad-profiles/broken"
fresh
refused "an absent policy" --policy "$tmp/absent.json" --out "$o"
refused "an invalid policy" --policy "$tmp/bad-policy.json" --out "$o"
refused "a version 2 policy without a catalog" --policy "$in/v2-policy.json" --out "$o"
refused "an absent catalog" --policy "$in/v2-policy.json" --catalog "$tmp/absent.json" --out "$o"
refused "an invalid catalog" --policy "$in/v2-policy.json" --catalog "$tmp/bad-catalog.json" --out "$o"
refused "an absent choices file" $v1 --choices "$tmp/absent.json" --out "$o"
refused "a choices file that is not JSON" $v1 --choices "$tmp/notjson.json" --out "$o"
refused "an unknown choices key" $v1 --choices "$tmp/bad-key.json" --out "$o"
refused "an absent profile in the order" $v1 --profiles "$alt" --order anthropic,absent --out "$o"
refused "a profile with a line that is no setting" $v1 --profiles "$tmp/bad-profiles" --order broken --out "$o"

# --out that is an input, or inside the profiles folder.
cp "$in/v1-choices.json" "$tmp/choices.json"
cp "$in/v1-policy.json" "$tmp/policy.json"
cp "$in/v2-catalog.json" "$tmp/catalog.json"
ln -s "$tmp/policy.json" "$tmp/link.json"
cksum "$tmp/choices.json" "$tmp/policy.json" "$tmp/catalog.json" >"$tmp/sums"
w="--policy $tmp/policy.json --choices $tmp/choices.json"
refused "--out is the policy" $w --out "$tmp/policy.json"
refused "--out is a link to the policy" $w --out "$tmp/link.json"
refused "--out is the choices file" $w --out "$tmp/choices.json"
refused "--out is the catalog" --policy "$in/v2-policy.json" --catalog "$tmp/catalog.json" --out "$tmp/catalog.json"
refused "--out inside the profiles folder" $w --out "$prof/inference.json"
refused "--out inside the --profiles folder" $fo --choices "$in/failover-choices.json" --out "$alt/inference.json"
if cksum "$tmp/choices.json" "$tmp/policy.json" "$tmp/catalog.json" | cmp -s - "$tmp/sums" && [ "$rc" = 2 ] &&
	! grep -q '^usage:' "$tmp/err"; then pass "S49-AC-2 a refused --out leaves the inputs as they were"
else fail "S49-AC-2 a refused --out leaves the inputs as they were ($(why))"; fi

# Every policy, catalog, choices, profile, key and budget file is what it was, after all runs; some run converted.
if snapshot | cmp -s - "$tmp/before" && [ -s "$tmp/first" ]; then pass "S49-AC-2 conversion leaves every input file intact"
else fail "S49-AC-2 conversion leaves every input file intact (or nothing was converted)"; fi

# --- README ----------------------------------------------------------------------------------------------------------------
if awk '
	function judge() {
		if (s ~ /targets\.py convert/ && s ~ /targets\.py check/ && s ~ /inference\.json/ && s ~ /--choices/ &&
			tolower(s) ~ /roll(s|ed|ing)?[ -]?back/) found = 1
	}
	/^## / { judge(); s = "" }
	{ s = s "\n" $0 }
	END { judge(); exit !found }
' "$src/../README.md"; then pass "S49-AC-2 a README section gives targets.py convert, check, the choices file and rollback"
else fail "S49-AC-2 a README section gives targets.py convert, check, the choices file and rollback"; fi

echo "targets-convert.test.sh: $fails failure(s)"
[ "$fails" -eq 0 ]
