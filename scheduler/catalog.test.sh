#!/bin/sh
# S30 model catalog (slice 1): scheduler/catalog.py checks the owner's model catalog (~/.config/noodlebot/catalog.json) and
# lists its models. Covers S30-AC-1 (the check) and S30-AC-2 (the list). The loop's use of the check (the hold) is
# scheduler/loop-s30.test.sh's; the README is scheduler/readme-s30.test.sh's.
# The catalogs are the fixtures scheduler/testdata/catalog/*.json (valid.json, and one invalid-*.json per rule, each with
# exactly one defect); the pools are written below into a scratch $HOME/.config/noodlebot/profiles/. Every case is a
# PASS or FAIL line of its own and the file runs to its end whatever is missing: while scheduler/catalog.py does not exist
# each case sees the status 127, so no case (an exit-2 case least of all) passes without the subject.
#
# The interface these tests pin (the implementer builds it):
#
#   python3 -I scheduler/catalog.py check FILE
#     FILE is valid: exit 0 and the single line OK on stdout.
#     FILE is invalid: exit 1 and one stdout line per problem, nothing else there. Each line starts with its key path and a
#       colon: "version: ...", "models[2].tier: ...", "models[0].efforts: ...", "token_mix: ...", "(top): ..." (not valid
#       JSON, or not a JSON object). A model's index counts from 0. The key path may go below the key a rule is about
#       ("models[1].cost.input_usd_per_mtok: ...", "models[0].efforts[1]: ...", "token_mix.input: ...") but starts with that
#       key. An unknown key is a line starting with its path ("allow_overage: ...", "models[0].color: ..."); a missing
#       required key is a line starting with the missing key's path ("version: ...", "models[0].tier: ..."). A metered cost
#       on a pool whose profile does not set METERED=1, and a subscription on a pool whose profile does, are lines
#       "models[I].cost: ..." that name the model (its name) and the pool. A problem is never a traceback.
#     FILE cannot be read (missing, a folder, no permission): exit 2, a message on stderr, nothing on stdout.
#     A pool is valid when it is the built-in anthropic or codex, or a file $HOME/.config/noodlebot/profiles/NAME; the
#       profile file is KEY=value lines (blank and # lines skipped, blanks around key and value cut); only METERED (T06's
#       key, "1" is on) is read from it. The script uses the standard library only.
#   python3 -I scheduler/catalog.py list FILE [--json]
#     FILE is valid: exit 0, and one stdout line per model, in the file's order: the whitespace-separated words name, pool,
#       harness, model id and tier come first and in this order, then the efforts and the cost, each effort word and the
#       cost ("subscription", or both prices as the JSON writes them) appearing on the line after them. The harness is the
#       pool's (S26's selection: a profile file's HARNESS naming a backend, else SCHED_HARNESS, else claude-code). With
#       --json: stdout is one JSON list, one object per model in the file's order, with exactly the keys name, pool,
#       harness, model, efforts, tier, cost (cost as in the catalog); nothing else on stdout.
#
#   sh scheduler/catalog.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_HARNESS
fx=$src/testdata/catalog
w=$tmp/S30
mkdir -p "$w" || exit 1
PYOPT=-I

# Two homes: $bare has no ~/.config at all (only the built-in pools exist); $home holds the fixture profiles: meter (a
# metered pool, no HARNESS) and cxfile (an unmetered pool whose file names the codex harness). None names a credential.
bare=$w/home-bare
home=$w/home
pd=$home/.config/noodlebot/profiles
mkdir -p "$bare" "$pd" || exit 1
printf '%s\n' '# a metered pool' 'AUTH=api-key' 'METERED=1' >"$pd/meter"
printf '%s\n' 'AUTH=oauth' 'HARNESS=codex' >"$pd/cxfile"

H=$home
SH=
# cp_ <catalog.py arguments...>: catalog.py as the loop runs it, HOME=$H, SCHED_HARNESS=$SH when set. Standard output in
# $tmp/out, standard error in $tmp/err, the status in $rc; 127 when scheduler/catalog.py does not exist.
cp_() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/catalog.py" ]; then
		rc=127
		echo "no $src/catalog.py" >"$tmp/err"
		return 0
	fi
	env HOME="$H" ${SH:+SCHED_HARNESS=$SH} python3 $PYOPT "$src/catalog.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-220)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-220)"; }
nlines() { wc -l <"$1" | tr -d ' '; }
notrace() { ! grep -q Traceback "$tmp/err"; }
# haspath <key path>: a line of the last stdout starts with the key path, then ":" or "." or "[" (a deeper path).
haspath() {
	while IFS= read -r _l || [ -n "$_l" ]; do
		case $_l in "$1:"* | "$1."* | "$1["*) return 0 ;; esac
	done <"$tmp/out"
	return 1
}
# named <key path> <word>...: a line of the last stdout starts with the key path (as haspath) and holds every word.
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
# ok <name> <file>: check exits 0 and prints the single line OK.
ok() {
	cp_ check "$2"
	if [ "$rc" -eq 0 ] && [ "$(cat "$tmp/out")" = OK ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# bad <name> <file> <key path> [word...]: check exits 1 and prints exactly one line, starting with the key path and
# holding each word.
bad() {
	_n=$1 _f=$2 _k=$3; shift 3
	cp_ check "$_f"
	if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace && named "$_k" "$@"; then pass "$_n"; else fail "$_n ($(why))"; fi
}
# exit2 <name> <file>: check exits 2 with a message on stderr and nothing on stdout.
exit2() {
	cp_ check "$2"
	if [ "$rc" -eq 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] && notrace; then pass "$1"; else fail "$1 ($(why))"; fi
}
# mut <out> <python statement>: a copy of valid.json after the statement ran on its parsed object d.
mut() {
	python3 -I -c 'import json, sys
d = json.load(open(sys.argv[1]))
exec(sys.argv[3])
with open(sys.argv[2], "w") as f:
    json.dump(d, f)' "$fx/valid.json" "$1" "$2" || { fail "S30: harness: could not build $1 from valid.json ($2)"; return 1; }
}

# S30-AC-1: the check
ok "S30-AC-1: the valid fixture (a subscription model on anthropic, a metered one on a METERED=1 pool) is accepted" "$fx/valid.json"
mut "$w/codex-pool.json" 'd["models"][2]["pool"] = "codex"'
ok "S30-AC-1: the built-in codex pool is a pool" "$w/codex-pool.json"
H=$bare
cp_ check "$fx/valid.json"
if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 2 ] && notrace && haspath 'models[1].pool' && haspath 'models[2].pool'; then
	pass "S30-AC-1: a pool is a profile file under HOME: with none, meter and cxfile are unknown pools"
else
	fail "S30-AC-1: a pool is a profile file under HOME: with none, meter and cxfile are unknown pools ($(why))"
fi
H=$home

bad "S30-AC-1: an unknown top-level key is named" "$fx/invalid-unknown-key.json" allow_overage
bad "S30-AC-1: an unknown model key is named" "$fx/invalid-model-unknown-key.json" 'models[0].color'
bad "S30-AC-1: no version is named" "$fx/invalid-no-version.json" version
bad "S30-AC-1: a version other than 1 is named" "$fx/invalid-bad-version.json" version
bad "S30-AC-1: an empty models list is named" "$fx/invalid-no-models.json" models
bad "S30-AC-1: a missing model key is named" "$fx/invalid-missing-key.json" 'models[0].tier'
bad "S30-AC-1: a duplicate name is named" "$fx/invalid-duplicate-name.json" 'models[1].name'
bad "S30-AC-1: an unknown pool is named" "$fx/invalid-unknown-pool.json" 'models[0].pool'
bad "S30-AC-1: an empty model id is named" "$fx/invalid-empty-model.json" 'models[0].model'
bad "S30-AC-1: an empty efforts list is named" "$fx/invalid-empty-efforts.json" 'models[0].efforts'
bad "S30-AC-1: an unknown effort is named" "$fx/invalid-unknown-effort.json" 'models[0].efforts'
bad "S30-AC-1: a duplicate effort is named" "$fx/invalid-duplicate-effort.json" 'models[0].efforts'
bad "S30-AC-1: a tier above 6 is named" "$fx/invalid-tier-high.json" 'models[0].tier'
bad "S30-AC-1: a negative tier is named" "$fx/invalid-tier-negative.json" 'models[0].tier'
bad "S30-AC-1: a tier that is not an integer (2.5) is named" "$fx/invalid-tier-float.json" 'models[0].tier'
bad "S30-AC-1: a tier that is a string is named" "$fx/invalid-tier-string.json" 'models[0].tier'
bad "S30-AC-1: a tier that is a boolean is named" "$fx/invalid-tier-bool.json" 'models[0].tier'
bad "S30-AC-1: a cost that is neither subscription nor two prices is named" "$fx/invalid-cost-word.json" 'models[1].cost'
bad "S30-AC-1: a negative price is named" "$fx/invalid-cost-negative.json" 'models[1].cost'
bad "S30-AC-1: a cost with no output price is named" "$fx/invalid-cost-no-output.json" 'models[1].cost'
bad "S30-AC-1: a price that is a string is named" "$fx/invalid-cost-string-price.json" 'models[1].cost'
bad "S30-AC-1: a metered cost on a pool without METERED=1 names the model and the pool" "$fx/invalid-metered-on-unmetered.json" 'models[0].cost' opus-sub anthropic
bad "S30-AC-1: a subscription on a METERED=1 pool names the model and the pool" "$fx/invalid-subscription-on-metered.json" 'models[1].cost' flash-paid meter
bad "S30-AC-1: a metered model with no token_mix is named" "$fx/invalid-no-token-mix.json" token_mix
bad "S30-AC-1: a token_mix of 0 and 0 is named" "$fx/invalid-token-mix-zero.json" token_mix
bad "S30-AC-1: a negative token_mix is named" "$fx/invalid-token-mix-negative.json" token_mix
bad "S30-AC-1: a catalog that is not an object is named (top)" "$fx/invalid-array.json" '(top)'
bad "S30-AC-1: a file that is not JSON is named (top)" "$fx/invalid-notjson.json" '(top)'
exit2 "S30-AC-1: a missing file exits 2" "$w/no-such-catalog.json"
exit2 "S30-AC-1: a folder exits 2" "$w"

# S30-AC-2: the list
exp_line() { sed -n "$1p" "$tmp/out"; }
# lcase <name> <line number> <the five leading words>: the line of the last list starts with those five words, in order,
# and has more words after them (the efforts and the cost). lrest <name> <line number> <word>...: those words are among
# the ones after the first five.
lcase() {
	_n=$1 _i=$2 _lead=$3
	_line=$(exp_line "$_i")
	_ok=1
	[ "$(printf '%s' "$_line" | wc -w | tr -d ' ')" -ge 6 ] || _ok=0
	_got=$(printf '%s\n' "$_line" | awk '{print $1, $2, $3, $4, $5}')
	[ "$_got" = "$_lead" ] || _ok=0
	if [ "$_ok" = 1 ]; then pass "$_n"; else fail "$_n (line $_i: $_line; want first words: $_lead)"; fi
}
lrest() {
	_n=$1 _i=$2; shift 2
	_rest=$(exp_line "$_i" | awk '{$1 = $2 = $3 = $4 = $5 = ""; print}')
	_ok=1
	for _w in "$@"; do case $_rest in *"$_w"*) ;; *) _ok=0 ;; esac; done
	if [ "$_ok" = 1 ] && [ -n "$_rest" ]; then pass "$_n"; else fail "$_n (line $_i after its five words: $_rest; want: $*)"; fi
}
cp_ list "$fx/valid.json"
if [ "$rc" -eq 0 ] && [ "$(nlines "$tmp/out")" = 3 ] && notrace; then pass "S30-AC-2: list prints one line per model and exits 0"; else fail "S30-AC-2: list prints one line per model and exits 0 ($(why))"; fi
lcase "S30-AC-2: the subscription model's line: name, pool, harness, model id, tier" 1 "opus-sub anthropic claude-code claude-opus-4-7 5"
lrest "S30-AC-2: the subscription model's line: efforts and cost" 1 low high subscription
lcase "S30-AC-2: the metered model's line: name, pool, harness (the pool's, no HARNESS: claude-code), model id, tier" 2 "flash-paid meter claude-code deepseek-flash 2"
lrest "S30-AC-2: the metered model's line: effort and both prices" 2 medium 0.27 1.1
lcase "S30-AC-2: the codex pool's model line: the harness is the pool file's HARNESS" 3 "gpt-sub cxfile codex gpt-5-fast 4"
lrest "S30-AC-2: the codex pool's model line: efforts and cost" 3 medium high subscription
SH=codex
cp_ list "$fx/valid.json"
lcase "S30-AC-2: a pool whose file names no HARNESS takes SCHED_HARNESS" 2 "flash-paid meter codex deepseek-flash 2"
SH=
cp_ list "$fx/valid.json" --json
python3 -I -c 'import json, sys
want = [
 {"name": "opus-sub", "pool": "anthropic", "harness": "claude-code", "model": "claude-opus-4-7", "efforts": ["low", "high"], "tier": 5, "cost": "subscription"},
 {"name": "flash-paid", "pool": "meter", "harness": "claude-code", "model": "deepseek-flash", "efforts": ["medium"], "tier": 2, "cost": {"input_usd_per_mtok": 0.27, "output_usd_per_mtok": 1.1}},
 {"name": "gpt-sub", "pool": "cxfile", "harness": "codex", "model": "gpt-5-fast", "efforts": ["medium", "high"], "tier": 4, "cost": "subscription"},
]
sys.exit(0 if json.load(open(sys.argv[1])) == want else 1)' "$tmp/out" 2>/dev/null
jrc=$?
if [ "$rc" -eq 0 ] && [ "$jrc" -eq 0 ] && notrace; then pass "S30-AC-2: list --json is the same fields as a JSON list"; else fail "S30-AC-2: list --json is the same fields as a JSON list ($(why))"; fi

# S30-AC-1 (rework): a name, a pool or a model id with a lone surrogate (JSON "\ud800", which no UTF-8 output can write) or a
# control character (ESC, "\u001b") is a problem line at its key path, never a traceback, never an OK that a later list
# cannot print. Each fixture holds that one defect. quiet: nothing on stderr. badq: bad, and nothing on stderr.
quiet() { [ ! -s "$tmp/err" ]; }
badq() {
	_n=$1 _f=$2 _k=$3
	cp_ check "$_f"
	if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace && quiet && haspath "$_k"; then pass "$_n"; else fail "$_n ($(why))"; fi
}
badq "S30-AC-1: a name with a lone surrogate is named (check: one line, no traceback, nothing on stderr)" "$fx/invalid-name-surrogate.json" 'models[0].name'
badq "S30-AC-1: a name with a control character is named" "$fx/invalid-name-control.json" 'models[0].name'
badq "S30-AC-1: a model id with a lone surrogate is named" "$fx/invalid-model-surrogate.json" 'models[0].model'
badq "S30-AC-1: a model id with a control character is named" "$fx/invalid-model-control.json" 'models[0].model'
badq "S30-AC-1: a pool with a lone surrogate is named" "$fx/invalid-pool-surrogate.json" 'models[0].pool'
badq "S30-AC-1: a pool with a control character is named" "$fx/invalid-pool-control.json" 'models[0].pool'
# a cost-mismatch line used to show the name: with such a name it is its own line and the cost line still prints
cp_ check "$fx/invalid-name-surrogate-subscription-on-metered.json"
if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 2 ] && notrace && quiet && haspath 'models[1].name' && haspath 'models[1].cost'; then
	pass "S30-AC-1: a lone-surrogate name on a subscription in a METERED=1 pool: its name line and its cost line, no traceback"
else
	fail "S30-AC-1: a lone-surrogate name on a subscription in a METERED=1 pool: its name line and its cost line, no traceback ($(why))"
fi
cp_ check "$fx/invalid-name-surrogate-metered-on-unmetered.json"
if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 2 ] && notrace && quiet && haspath 'models[0].name' && haspath 'models[0].cost'; then
	pass "S30-AC-1: a lone-surrogate name on a metered cost in an unmetered pool: its name line and its cost line, no traceback"
else
	fail "S30-AC-1: a lone-surrogate name on a metered cost in an unmetered pool: its name line and its cost line, no traceback ($(why))"
fi
bad "S30-AC-1: a model entry that is not an object (a string) is named" "$fx/invalid-model-entry-string.json" 'models[0]'
# the same files under list: the check's lines, exit 1, no traceback, nothing on stderr
for _f in invalid-name-surrogate invalid-name-control invalid-model-surrogate invalid-model-control; do
	cp_ list "$fx/$_f.json"
	case $_f in invalid-name-*) _k='models[0].name' ;; *) _k='models[0].model' ;; esac
	if [ "$rc" -eq 1 ] && [ "$(nlines "$tmp/out")" = 1 ] && notrace && quiet && haspath "$_k"; then
		pass "S30-AC-2: list of $_f prints the problem line at $_k, no traceback"
	else
		fail "S30-AC-2: list of $_f prints the problem line at $_k, no traceback ($(why))"
	fi
done
cp_ list "$fx/invalid-name-surrogate.json" --json
if [ "$rc" -eq 1 ] && notrace && quiet && haspath 'models[0].name'; then
	pass "S30-AC-2: list --json of a lone-surrogate name prints the problem line, no traceback"
else
	fail "S30-AC-2: list --json of a lone-surrogate name prints the problem line, no traceback ($(why))"
fi
cp_ list "$fx/invalid-name-surrogate-subscription-on-metered.json"
if [ "$rc" -eq 1 ] && notrace && quiet && haspath 'models[1].cost'; then
	pass "S30-AC-2: list of a lone-surrogate name with a cost mismatch prints its lines, no traceback"
else
	fail "S30-AC-2: list of a lone-surrogate name with a cost mismatch prints its lines, no traceback ($(why))"
fi

[ "$fails" -eq 0 ] || exit 1
