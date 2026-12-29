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

# --- review follow-up: endpoints, reused codex targets, metering, --profiles, unsupported keys, the token notice --------
p2=$tmp/profiles2
w2=$tmp/in2
mkdir "$p2" "$w2" || exit 1
key=$conf/SENTINEL-new.key
# Policies: every role opus/high (one); opus/xhigh, then the implementer also opus/max (two); the same in version 2 (two2);
# every role tier 3 high (solo).
python3 -I -B - "$w2" <<'PY' || exit 1
import json, sys
d = sys.argv[1]
roles = ("orchestrator", "pickup", "triage", "tester", "slice_reviewer", "final_reviewer")
def put(name, obj):
    json.dump(obj, open("%s/%s.json" % (d, name), "w"))
def v1(effort, ladder):
    p = {r: {"model": "opus", "effort": effort} for r in roles}
    p.update(version=1, implementer={"ladder": [{"model": "opus", "effort": e} for e in ladder]})
    return p
def v2(effort, ladder):
    p = {r: {"ladder": [{"tiers": [3, 3], "effort": effort}]} for r in roles + ("difficult",)}
    p.update(version=2, implementer={"ladder": [{"tiers": [3, 3], "effort": e} for e in ladder]})
    return p
def catalog(name, pool, efforts, cost):
    return {"version": 1, "token_mix": {"input": 3, "output": 1},
            "models": [{"name": name, "pool": pool, "model": "m-test", "efforts": efforts, "tier": 3, "cost": cost}]}
put("one", v1("high", ["high"]))
put("two", v1("xhigh", ["xhigh", "max"]))
put("two2", v2("xhigh", ["xhigh", "max"]))
put("solo", v2("high", ["high"]))
put("two2-catalog", catalog("cm", "codex", ["xhigh", "max"], "subscription"))
put("solo-catalog", catalog("am", "onlyalt", ["high"], {"input_usd_per_mtok": 1, "output_usd_per_mtok": 2}))
put("c0", {"roles": {"difficult": {"rung": 1}}})
put("plan", {"roles": {"difficult": {"rung": 1}}, "billing": {"planx": "subscription"}})
put("rates", {"roles": {"difficult": {"rung": 1}}, "billing": {"ometer": {"input_usd_per_mtok": 3, "output_usd_per_mtok": 9}}})
put("codex1", {"models": {"codex": {"opus": "g-test"}}, "efforts": {"codex": {"max": "xhigh"}}, "roles": {"difficult": {"rung": 1}}})
put("codex2", {"efforts": {"codex": {"max": "xhigh"}}})
put("tomax", {"models": {"codex": {"opus": "g-test"}}, "efforts": {"codex": {"high": "max"}}, "roles": {"difficult": {"rung": 1}}})
PY
profile "$p2/planx" AUTH=api-key BASE_URL=https://plan.example.test/api "TOKEN_FILE=$key" MODEL=m-test
profile "$p2/oplanx" AUTH=oauth BASE_URL=https://oplan.example.test/api "TOKEN_FILE=$key" MODEL=m-test
profile "$p2/owork" AUTH=oauth "TOKEN_FILE=$key" MODEL=m-test
profile "$p2/ometer" AUTH=oauth METERED=1 "TOKEN_FILE=$key" SPEND_LIMIT_USD=30 MODEL=m-test
profile "$p2/notok" AUTH=oauth MODEL=m-test
profile "$p2/onlyalt" AUTH=api-key BASE_URL=https://onlyalt.example.test/api "TOKEN_FILE=$key" METERED=1

# holds <criterion text> <python expression over c, the candidate at $o>: the last run exited 0, the candidate passes
# check and the expression is true. tok is the reference to $key.
holds() {
	if [ "$rc" = 0 ] && clean && [ "$(python3 -I -B "$src/targets.py" check "$o" 2>&1)" = OK ] &&
		python3 -I -B -c 'import json, sys
c = json.load(open(sys.argv[1]))
tok = {"file": sys.argv[2]}
sys.exit(not eval(sys.argv[3]))' "$o" "$key" "$2" 2>/dev/null; then
		pass "S49-AC-2 $1"
	else fail "S49-AC-2 $1 ($(why))"; fi
}
one="--policy $w2/one.json --profiles $p2"

fresh
# shellcheck disable=SC2086
cv $one --order planx,oplanx,owork --choices "$w2/plan.json" --out "$o"
for pl in planx:plan oplanx:oplan; do
	p=${pl%:*}
	holds "a subscription profile with BASE_URL keeps its endpoint ($p)" \
		"c['providers']['$p'] == {'api': 'anthropic-messages', 'endpoint': 'https://${pl#*:}.example.test/api', 'credential': tok, 'subscription': '$p'}"
	holds "a subscription profile with BASE_URL is not attributed to Claude ($p)" \
		"c['subscriptions']['$p']['service'] == '$p' and c['subscriptions']['$p']['quota']['source'] == 'none' and c['pools']['$p']['subscription'] == '$p'"
done
if [ "$rc" = 0 ] && grep owork "$tmp/out" | grep -q oauth-token && clean; then
	pass "S49-AC-2 using TOKEN_FILE for AUTH=oauth says the loop reads oauth-token"
else fail "S49-AC-2 using TOKEN_FILE for AUTH=oauth says the loop reads oauth-token ($(why))"; fi

fresh
# shellcheck disable=SC2086
cv $one --order notok --choices "$w2/c0.json" --out "$o"
if [ "$rc" = 1 ] && grep -qE '^(choices\.)?credentials\.notok: .*oauth-token' "$tmp/out" && nothing && clean; then
	pass "S49-AC-2 the credential asked for AUTH=oauth mentions oauth-token"
else fail "S49-AC-2 the credential asked for AUTH=oauth mentions oauth-token ($(why))"; fi

# shellcheck disable=SC2086
asks "AUTH=oauth with METERED=1 is metered and asks its price" "billing.ometer" $one --order ometer --choices "$w2/c0.json"
fresh
# shellcheck disable=SC2086
cv $one --order ometer --choices "$w2/rates.json" --out "$o"
holds "AUTH=oauth with METERED=1 keeps the spend guard and the rates" \
	"c['subscriptions'] == {} and 'subscription' not in c['pools']['ometer'] and 'subscription' not in c['providers']['ometer'] and c['pools']['ometer']['spend_cap_usd'] == 30 and [t['billing'] for t in c['targets'].values()] == [{'input_usd_per_mtok': 3, 'output_usd_per_mtok': 9}]"

reused="len(c['targets']) == 1 and c['ladder'] == [list(c['targets'])] * 2 and [t['effort'] for t in c['targets'].values()] == ['xhigh'] and c['roles']['implementer'] == {'rung': 1}"
fresh
cv --policy "$w2/two.json" --profiles "$p2" --order codex --choices "$w2/codex1.json" --out "$o"
holds "version 1: codex max chosen as xhigh reuses the xhigh target in both rungs" "$reused"
fresh
cv --policy "$w2/two2.json" --catalog "$w2/two2-catalog.json" --profiles "$p2" --choices "$w2/codex2.json" --out "$o"
holds "version 2: codex max chosen as xhigh reuses the xhigh target in both rungs" "$reused"

fresh
cv --policy "$w2/solo.json" --catalog "$w2/solo-catalog.json" --profiles "$p2" --out "$o"
holds "version 2 validates the catalog against the --profiles folder" "c['providers']['onlyalt']['credential'] == tok"

# unsupported <profile> <KEY> <value that no output may hold> <profile lines>...: exit 2 naming the profile and the key.
unsupported() {
	_p=$1 _k=$2 _v=$3
	shift 3
	profile "$p2/$_p" "$@" MODEL_OPUS=g-test
	fresh
	# shellcheck disable=SC2086
	cv $one --order "$_p" --choices "$w2/c0.json" --out "$o"
	if [ "$rc" = 2 ] && grep -qw "$_p" "$tmp/err" && grep -qw "$_k" "$tmp/err" && ! grep -qF -- "$_v" "$tmp/err" &&
		[ ! -s "$tmp/out" ] && clean && nothing; then
		pass "S49-AC-2 exit 2: unsupported $_k in profile $_p"
	else fail "S49-AC-2 exit 2: unsupported $_k in profile $_p ($(why))"; fi
}
unsupported badharness HARNESS codx HARNESS=codx
unsupported cxmetered METERED SENTINEL HARNESS=codex METERED=1
unsupported cxurl BASE_URL url.example.test HARNESS=codex BASE_URL=https://url.example.test/api
unsupported cxauth AUTH api-key HARNESS=codex AUTH=api-key
unsupported cxtoken TOKEN_FILE SENTINEL HARNESS=codex "TOKEN_FILE=$key"
unsupported cxsub MODEL_SUBAGENT sub-test HARNESS=codex MODEL_SUBAGENT=sub-test

fresh
# shellcheck disable=SC2086
refused "a chosen codex effort of max" $one --order codex --choices "$w2/tomax.json" --out "$o"

# --- second review follow-up: one account, --order with version 2, an uncapped metered profile, blank values --------------
# The choices below resolve everything else, so only the finding under test decides the outcome.
m='"roles": {"difficult": {"rung": 1}}'
echo "{\"models\": {\"codex\": {\"opus\": \"g-test\"}}, $m}" >"$w2/twocx.json"
echo "{\"models\": {\"anthropic\": {\"opus\": \"o-test\"}}, $m}" >"$w2/anth.json"
echo "{\"models\": {\"anthropic\": {\"opus\": \"o-test\"}}, $m, \"credentials\": {\"notok\": {\"file\": \"~/.config/noodlebot/oauth-token\"}}}" >"$w2/tilde.json"
echo "{\"models\": {\"anthropic\": {\"opus\": \"o-test\"}}, $m, \"credentials\": {\"notok\": {\"file\": \"$conf/oauth-token\"}}}" >"$w2/abs.json"
echo "{\"models\": {\"anthropic\": {\"opus\": \"o-test\"}}, $m, \"billing\": {\"planx\": \"subscription\"}}" >"$w2/spaced.json"
echo "{$m, \"billing\": {\"nocap\": {\"input_usd_per_mtok\": 3, \"output_usd_per_mtok\": 9}}}" >"$w2/nocap.json"
profile "$p2/cxtwo" HARNESS=codex MODEL_OPUS=g-test
profile "$p2/owork2" AUTH=oauth "TOKEN_FILE=$key" MODEL=m-test

# shared <what> <name> <name> <arguments...>: one account under two names: exit 2, stderr names both, nothing written.
shared() {
	_name=$1 _a=$2 _b=$3
	shift 3
	fresh
	cv "$@" --out "$o"
	if [ "$rc" = 2 ] && grep -qw "$_a" "$tmp/err" && grep -qw "$_b" "$tmp/err" && ! grep -q '^usage:' "$tmp/err" &&
		[ ! -s "$tmp/out" ] && clean && nothing; then
		pass "S49-AC-2 exit 2: one account is not two subscriptions, $_name"
	else fail "S49-AC-2 exit 2: one account is not two subscriptions, $_name ($(why))"; fi
}
# shellcheck disable=SC2086
shared "two codex profiles" codex cxtwo $one --order codex,cxtwo --choices "$w2/twocx.json"
# shellcheck disable=SC2086
shared "anthropic's oauth-token under ~/" anthropic notok $one --order anthropic,notok --choices "$w2/tilde.json"
# shellcheck disable=SC2086
shared "anthropic's oauth-token by its absolute path" anthropic notok $one --order anthropic,notok --choices "$w2/abs.json"
# shellcheck disable=SC2086
shared "two AUTH=oauth profiles with one TOKEN_FILE" owork owork2 $one --order owork,owork2 --choices "$w2/c0.json"

fresh
# shellcheck disable=SC2086
cv $v2 --order anthropic --out "$o"
if [ "$rc" = 2 ] && grep -q -e '--order' "$tmp/err" && ! grep -q '^usage:' "$tmp/err" && [ ! -s "$tmp/out" ] && clean &&
	nothing; then pass "S49-AC-2 exit 2: --order with a version 2 policy"
else fail "S49-AC-2 exit 2: --order with a version 2 policy ($(why))"; fi

profile "$p2/nocap" AUTH=api-key BASE_URL=https://nocap.example.test/api "TOKEN_FILE=$key" METERED=1 MODEL=m-test
fresh
# shellcheck disable=SC2086
cv $one --order nocap --choices "$w2/nocap.json" --out "$o"
if [ "$rc" = 0 ] && grep -w nocap "$tmp/out" | grep -q SPEND_LIMIT_USD && clean; then
	pass "S49-AC-2 a metered profile without SPEND_LIMIT_USD converts with a note"
else fail "S49-AC-2 a metered profile without SPEND_LIMIT_USD converts with a note ($(why))"; fi

profile "$p2/blank" AUTH=api-key BASE_URL=https://blank.example.test/api "TOKEN_FILE=$key" METERED=1 MODEL=m-test \
	COOLDOWN= MAX_SESSIONS= SPEND_LIMIT_USD=30
echo "{$m, \"billing\": {\"blank\": {\"input_usd_per_mtok\": 3, \"output_usd_per_mtok\": 9}}}" >"$w2/blank.json"
fresh
# shellcheck disable=SC2086
cv $one --order blank --choices "$w2/blank.json" --out "$o"
holds "blank COOLDOWN and MAX_SESSIONS are unset" \
	"'cooldown_seconds' not in c['pools']['blank'] and 'max_sessions' not in c['pools']['blank']"

profile "$p2/cxblank" HARNESS=codex MODEL_OPUS=
# shellcheck disable=SC2086
asks "a blank codex MODEL_OPUS asks the model" "models.cxblank.opus" $one --order cxblank --choices "$w2/c0.json"

fresh
# shellcheck disable=SC2086
cv $one --order "anthropic, planx" --choices "$w2/spaced.json" --out "$o"
holds "--order takes spaces after its commas" "sorted(c['pools']) == ['anthropic', 'planx']"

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

# --- third review follow-up: role questions name targets, the oauth-token, notes on prices ----------------------------------
# named <what> <role> <target name pattern>...: the last run asked roles.<role> and its one line names every target.
named() {
	_name=$1 _role=$2
	shift 2
	_line=$(grep -E "^(choices\.)?roles\.$_role: " "$tmp/out")
	_miss=
	for _t; do
		printf '%s\n' "$_line" | grep -qE -- "(^|[^A-Za-z0-9_.-])$_t([^A-Za-z0-9_-]|\$)" || _miss="$_miss $_t"
	done
	if [ "$rc" = 1 ] && [ -n "$_line" ] && [ "$(printf '%s\n' "$_line" | wc -l)" = 1 ] && [ -z "$_miss" ] && clean; then
		pass "S49-AC-2 $_name"
	else fail "S49-AC-2 $_name, roles.$_role lacks:$_miss ($(why))"; fi
}
python3 -I -B -c 'import json, sys
c = json.load(open(sys.argv[1]))
del c["roles"]
json.dump(c, sys.stdout)' "$in/failover-choices.json" >"$tmp/no-roles.json" || exit 1
fresh
# shellcheck disable=SC2086
cv $fo --choices "$tmp/no-roles.json" --out "$o"
for r in difficult triage; do
	# the codex target of the newly chosen effort has no pinned name
	named "the failover roles.$r question names the targets of every rung" "$r" \
		anthropic-haiku-high cx-haiku-high paid-haiku-high anthropic-opus-max 'cx-opus-[A-Za-z0-9_-]+' paid-opus-max
done
fresh
# shellcheck disable=SC2086
cv $am --out "$o"
named "the version 2 roles.orchestrator question names the ladder's targets" orchestrator a-low b-low c-low

echo SENTINEL-secret-content >"$conf/oauth-token"
cp "$conf/oauth-token" "$tmp/oauth-before"
fresh
# shellcheck disable=SC2086
cv $v1 --choices "$in/v1-choices.json" --out "$conf/oauth-token"
if [ "$rc" = 2 ] && [ -s "$tmp/err" ] && ! grep -q '^usage:' "$tmp/err" && [ ! -s "$tmp/out" ] && clean &&
	cmp -s "$conf/oauth-token" "$tmp/oauth-before"; then
	pass "S49-AC-2 exit 2: --out is the anthropic oauth-token, which stays as it was"
else fail "S49-AC-2 exit 2: --out is the anthropic oauth-token, which stays as it was ($(why))"; fi

fresh
# shellcheck disable=SC2086
cv $v2 --out "$o"
grep -v '^wrote ' "$tmp/out" >"$tmp/plain-notes"
if [ "$rc" = 0 ] && grep -qw token_mix "$tmp/plain-notes" && clean; then
	pass "S49-AC-2 a version 2 conversion with a metered model notes that token_mix is not carried over"
else fail "S49-AC-2 a version 2 conversion with a metered model notes that token_mix is not carried over ($(why))"; fi
echo '{"billing": {"meter": {"input_usd_per_mtok": 3, "output_usd_per_mtok": 9}}}' >"$tmp/replace.json"
fresh
# shellcheck disable=SC2086
cv $v2 --choices "$tmp/replace.json" --out "$o"
# a note the run without the chosen rates did not print
if [ "$rc" = 0 ] && grep -v '^wrote ' "$tmp/out" | grep -vxF -f "$tmp/plain-notes" | grep -qw meter && clean; then
	pass "S49-AC-2 chosen rates that replace a catalog price are noted with the pool"
else fail "S49-AC-2 chosen rates that replace a catalog price are noted with the pool ($(why))"; fi

echo "targets-convert.test.sh: $fails failure(s)"
[ "$fails" -eq 0 ]
