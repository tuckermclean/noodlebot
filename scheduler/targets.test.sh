#!/bin/sh
# S49 inference target configuration (slice 1): scheduler/targets.py reads, validates and lists
# ~/.config/noodlebot/inference.json (SPEC §2 "Inference targets"). Covers S49-AC-1.
# The fixture scheduler/testdata/targets/valid.json is the valid file; every invalid case below is that file with exactly
# one defect, generated into a scratch folder. The word SENTINEL marks every secret-bearing place: no output may hold it.
# Each case is a PASS or FAIL line of its own and the file runs to its end while scheduler/targets.py is missing (status
# 127, so no case passes without the subject).
#
# The interface these tests pin:
#   python3 -I scheduler/targets.py check FILE          exit 0 and OK; exit 1 and "key.path[i]: kind" lines on stdout;
#                                                       exit 2 and stderr only when FILE cannot be read.
#   python3 -I scheduler/targets.py list FILE [--json]  the redacted view; for an invalid file the check's lines, exit 1.
#   targets.load(path) -> immutable snapshot (.subscriptions .providers .pools .targets .ladder .roles); raises
#                         targets.Invalid (.problems) or targets.Unreadable.
#
#   sh scheduler/targets.test.sh   (make test)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
. "$src/testdata/lib/common.sh"
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
unset NOODLEBOT_DATA NOODLEBOT_VERSION NOODLEBOT_MODELS NOODLEBOT_MODEL_ROLE USAGE_7D_MARGIN SCHED_PROFILE SCHED_HARNESS
valid=$src/testdata/targets/valid.json

# A scratch HOME whose credential files hold a secret: targets.py never opens one.
HOME=$tmp/home
export HOME
mkdir -p "$HOME/.config/noodlebot" "$tmp/cases" || exit 1
for f in SENTINEL-claude.token SENTINEL-go.key; do echo SENTINEL-file-content >"$HOME/.config/noodlebot/$f"; done
SENTINEL_GO_KEY=SENTINEL-env-value
SENTINEL_GO_QUOTA_KEY=SENTINEL-env-value
export SENTINEL_GO_KEY SENTINEL_GO_QUOTA_KEY

# tg <targets.py arguments...>: standard output in $tmp/out, standard error in $tmp/err, the status in $rc.
tg() {
	: >"$tmp/out"
	: >"$tmp/err"
	rc=0
	if [ ! -f "$src/targets.py" ]; then
		rc=127
		echo "no $src/targets.py" >"$tmp/err"
		return 0
	fi
	python3 -I -B "$src/targets.py" "$@" >"$tmp/out" 2>"$tmp/err"
	rc=$?
	return 0
}
why() { printf 'exit %s; stdout: %s; stderr: %s' "$rc" "$(tr '\n' '|' <"$tmp/out" | cut -c1-220)" "$(tr '\n' '|' <"$tmp/err" | cut -c1-220)"; }
# clean: the last run printed no sentinel and no traceback.
clean() { ! grep -qi sentinel "$tmp/out" "$tmp/err" && ! grep -q Traceback "$tmp/err"; }
# haspath <path[|path...]>: a line of the last stdout starts with one of the paths, then ":", "." or "[".
haspath() {
	while IFS= read -r _l || [ -n "$_l" ]; do
		_rest=$1
		while :; do
			_p=${_rest%%|*}
			case $_l in "$_p:"* | "$_p."* | "$_p["*) return 0 ;; esac
			[ "$_p" != "$_rest" ] || break
			_rest=${_rest#*|}
		done
	done <"$tmp/out"
	return 1
}
# tally <file>: show a python checker's PASS/FAIL lines and count the failures.
tally() {
	cat "$1"
	fails=$((fails + $(grep -c '^FAIL: ' "$1")))
}

# --- the valid file ----------------------------------------------------------------------------------------------------
tg check "$valid"
if [ "$rc" = 0 ] && [ "$(cat "$tmp/out")" = OK ] && clean; then pass "S49-AC-1 check accepts the valid file with OK"
else fail "S49-AC-1 check accepts the valid file with OK ($(why))"; fi

tg list "$valid"
ok=1
[ "$rc" = 0 ] && clean || ok=0
for n in orchestrator pickup triage tester implementer slice_reviewer final_reviewer difficult \
	claude-haiku claude-opus gpt-medium go-a go-c go-kimi meter-x; do
	grep -qw -- "$n" "$tmp/out" || ok=0
done
[ "$(wc -l <"$tmp/out")" -ge 15 ] || ok=0
if [ "$ok" = 1 ]; then pass "S49-AC-1 list shows every role and target, redacted"
else fail "S49-AC-1 list shows every role and target, redacted ($(why))"; fi

tg list "$valid" --json
if [ "$rc" = 0 ] && [ -s "$tmp/out" ] && clean && ! grep -qE 'example\.test|nonexistent|x-tenant|\.config' "$tmp/out"; then
	pass "S49-AC-1 list --json holds no credential reference, endpoint or header"
else fail "S49-AC-1 list --json holds no credential reference, endpoint or header ($(why))"; fi

cp "$tmp/out" "$tmp/view.json"
python3 -I -B - "$tmp/view.json" "$valid" >"$tmp/view.res" 2>&1 <<'PY' || echo "FAIL: S49-AC-1 view checker ran" >>"$tmp/view.res"
import json, sys
try:
    v = json.load(open(sys.argv[1]))
except Exception:
    v = None
c = json.load(open(sys.argv[2]))
def check(name, f):
    try:
        ok = bool(f())
    except Exception:
        ok = False
    print(("PASS" if ok else "FAIL") + ": S49-AC-1 " + name)
T = lambda n: v["targets"][n]
check("view has exactly roles, ladder, targets, pools, subscriptions",
      lambda: set(v) == {"roles", "ladder", "targets", "pools", "subscriptions"})
check("fixed roles resolve to their exact target",
      lambda: all(v["roles"][r] == c["roles"][r] for r in ("orchestrator", "pickup", "final_reviewer")))
check("ladder roles resolve to their starting rung and attempts to the last rung",
      lambda: all(v["roles"][r] == {"rung": k, "attempts": n} for r, k, n in
                  (("triage", 1, 4), ("implementer", 1, 4), ("tester", 2, 3), ("slice_reviewer", 3, 2), ("difficult", 4, 1))))
check("exactly the eight roles", lambda: set(v["roles"]) == set(c["roles"]))
check("the single ladder keeps its rung and target order", lambda: v["ladder"] == c["ladder"])
check("every target is listed with exactly its resolved keys",
      lambda: set(v["targets"]) == set(c["targets"]) and all(set(t) == {"harness", "provider", "model", "effort", "pool",
              "subscription", "model_scope", "billing"} for t in v["targets"].values()))
check("every target keeps harness, provider, model, effort, pool and billing",
      lambda: all(T(n)[k] == t[k] for n, t in c["targets"].items() for k in t))
check("two Go routes, harnesses and API formats share one subscription and pool",
      lambda: all(T(n)["subscription"] == "go" and T(n)["pool"] == "go" for n in ("go-a", "go-c", "go-kimi")))
check("claude and openai targets resolve to their subscriptions",
      lambda: T("claude-opus")["subscription"] == "claude" and T("claude-haiku")["subscription"] == "claude"
      and T("gpt-medium")["subscription"] == "openai")
check("two route-specific ids of one model identity have one model_scope",
      lambda: T("go-a")["model_scope"] == "glm" and T("go-c")["model_scope"] == "glm")
check("an id outside every identity is its own model_scope",
      lambda: T("go-kimi")["model_scope"] == "kimi-k3" and T("gpt-medium")["model_scope"] == "gpt-6")
check("a metered target has no subscription and no model_scope",
      lambda: T("meter-x")["subscription"] is None and T("meter-x")["model_scope"] is None)
check("subscription pools are as configured", lambda: all(v["pools"][p] == c["pools"][p] for p in ("claude", "openai", "go")))
check("the metered pool is as configured with subscription null",
      lambda: v["pools"]["meter"] == dict(c["pools"]["meter"], subscription=None) and set(v["pools"]) == set(c["pools"]))
check("subscriptions keep service and configured windows",
      lambda: set(v["subscriptions"]) == set(c["subscriptions"]) and all(
          v["subscriptions"][n][k] == s[k] for n, s in c["subscriptions"].items() for k in ("service", "windows")))
check("subscriptions keep model limits intact",
      lambda: v["subscriptions"]["go"]["models"] == c["subscriptions"]["go"]["models"]
      and all(not v["subscriptions"][n].get("models") for n in ("claude", "openai")))
check("a subscription view has only service, windows and models",
      lambda: v["subscriptions"] and all(set(s) <= {"service", "windows", "models"} for s in v["subscriptions"].values()))
PY
tally "$tmp/view.res"

# --- invalid files: one defect each ------------------------------------------------------------------------------------
python3 -I -B - "$valid" "$tmp/cases" >"$tmp/list" <<'PY' || fail "S49-AC-1 the invalid cases were generated"
import copy, json, sys
base = json.load(open(sys.argv[1]))
out = sys.argv[2]
n = 0
S = "SENTINEL-value"
def emit(name, path, text):
    global n
    n += 1
    f = "%s/%02d.json" % (out, n)
    open(f, "w").write(text)
    print("%s\t%s\t%s" % (f, path, name))
def case(name, path, keys, value=None, delete=False):
    d = copy.deepcopy(base)
    o = d
    for k in keys[:-1]:
        o = o[k]
    if delete:
        del o[keys[-1]]
    else:
        o[keys[-1]] = value
    emit(name, path, json.dumps(d, indent=1))
def raw(name, path, old, new):
    text = json.dumps(base, indent=1)
    assert old in text, name
    emit(name, path, text.replace(old, new, 1))

sub, pro, pool, tg = "subscriptions", "providers", "pools", "targets"
glm = [sub, "go", "models", "glm"]
pglm = "subscriptions.go.models.glm"
# references
case("unknown target provider", "targets.go-a.provider", [tg, "go-a", "provider"], S)
case("unknown target pool", "targets.go-a.pool", [tg, "go-a", "pool"], S)
case("unknown provider subscription", "providers.go-chat.subscription|targets.go-c|targets.go-kimi", [pro, "go-chat", "subscription"], S)
case("unknown pool subscription", "pools.openai.subscription|targets.gpt-medium", [pool, "openai", "subscription"], S)
case("unknown ladder target", "ladder[0]", ["ladder", 0, 0], S)
case("unknown role target", "roles.pickup", ["roles", "pickup", "target"], S)
case("rung zero", "roles.tester", ["roles", "tester", "rung"], 0)
case("rung beyond the ladder", "roles.tester", ["roles", "tester", "rung"], 5)
case("rung that is a boolean", "roles.tester", ["roles", "tester", "rung"], True)
case("role with both bindings", "roles.tester", ["roles", "tester", "target"], "go-a")
# roles and ladder
case("missing role", "roles.difficult", ["roles", "difficult"], delete=True)
case("unknown role", "roles.helper", ["roles", "helper"], {"rung": 1})
case("empty ladder", "ladder|roles", ["ladder"], [])
case("empty rung", "ladder[1]", ["ladder", 1], [])
case("target twice in a rung", "ladder[1]", ["ladder", 1], ["go-a", "go-a"])
# one pool per subscription, billing agrees with the pool
case("two pools for one subscription", "pools.go2|pools.go", [pool, "go2"], {"subscription": "go"})
case("subscription billing on a metered pool", "targets.meter-x", [tg, "meter-x", "billing"], "subscription")
case("rates on a subscription pool", "targets.go-a", [tg, "go-a", "billing"], {"input_usd_per_mtok": 1, "output_usd_per_mtok": 2})
case("provider of another subscription", "targets.go-a", [tg, "go-a", "provider"], "openai")
case("metered pool with a subscription provider", "targets.meter-x", [tg, "meter-x", "provider"], "openai")
# windows and model limits
case("unknown window", "subscriptions.claude.windows", [sub, "claude", "windows", "daily"], {})
case("window limit over 100", "subscriptions.claude.windows.five_hour", [sub, "claude", "windows", "five_hour", "max_utilization"], 101)
case("negative window limit", "subscriptions.claude.windows.five_hour", [sub, "claude", "windows", "five_hour", "max_utilization"], -1)
case("window limit that is a string", "subscriptions.claude.windows.five_hour", [sub, "claude", "windows", "five_hour", "max_utilization"], S)
case("model window the subscription lacks", pglm + ".windows", glm + ["windows", "five_hour"], {})
case("model window limit over 100", pglm + ".windows.monthly", glm + ["windows", "monthly", "max_utilization"], 101)
case("zero monthly equivalent", pglm + ".monthly_usd_equivalent", glm + ["monthly_usd_equivalent"], 0)
d = copy.deepcopy(base)
del d[sub]["go"]["windows"]["monthly"]
del d[sub]["go"]["models"]["glm"]["windows"]
emit("monthly equivalent without a monthly window", pglm + ".monthly_usd_equivalent", json.dumps(d))
case("empty model ids", pglm + ".ids", glm + ["ids"], [])
case("repeated model id", pglm + ".ids", glm + ["ids"], ["glm-5-chat", "glm-5-chat"])
case("one id in two identities", "subscriptions.go.models", [sub, "go", "models", "other"], {"ids": ["glm-5-chat"]})
case("pool quota for an undeclared window", "pools.go.quota.max_utilization", [pool, "go", "quota", "max_utilization", "five_hour"], 50)
case("pool quota over 100", "pools.go.quota.max_utilization", [pool, "go", "quota", "max_utilization", "rolling"], 101)
# pools
case("zero max_sessions", "pools.claude.max_sessions", [pool, "claude", "max_sessions"], 0)
case("negative cooldown", "pools.meter.cooldown_seconds", [pool, "meter", "cooldown_seconds"], -1)
case("spend cap on a subscription pool", "pools.go.spend_cap_usd", [pool, "go", "spend_cap_usd"], 5)
case("quota on a metered pool", "pools.meter.quota", [pool, "meter", "quota"], {"opt_out": True})
# nonfinite and bad prices
for word in ("NaN", "Infinity", "1e999"):
    raw("price " + word, "targets.meter-x.billing.input_usd_per_mtok|(top)", '"input_usd_per_mtok": 3', '"input_usd_per_mtok": ' + word)
case("negative price", "targets.meter-x.billing.output_usd_per_mtok", [tg, "meter-x", "billing", "output_usd_per_mtok"], -1)
case("missing price", "targets.meter-x.billing", [tg, "meter-x", "billing", "output_usd_per_mtok"], delete=True)
raw("nonfinite spend cap", "pools.meter.spend_cap_usd|(top)", '"spend_cap_usd": 25', '"spend_cap_usd": Infinity')
# duplicate keys (the last value alone would be valid)
raw("duplicate target key", "targets.claude-haiku.effort", '"effort": "low"', '"effort": "%s",\n "effort": "low"' % S)
raw("duplicate top key", "version", '"version": 1', '"version": 1,\n "version": 1')
# types and enums
case("version 2", "version", ["version"], 2)
for key in ("version", "subscriptions", "providers", "pools", "targets", "ladder", "roles"):
    case("missing " + key, key, [key], delete=True)
case("unknown top key", "extra", ["extra"], S)
case("unknown target key", "targets.go-a.extra", [tg, "go-a", "extra"], S)
case("unknown harness", "targets.go-a.harness", [tg, "go-a", "harness"], S)
case("unknown effort", "targets.go-a.effort", [tg, "go-a", "effort"], S)
case("model with a space", "targets.go-a.model", [tg, "go-a", "model"], S + " x")
case("unknown quota source", "subscriptions.go.quota.source", [sub, "go", "quota", "source"], S)
case("quota that is empty", "subscriptions.go.quota.source", [sub, "go", "quota"], {})
case("quota with only a credential", "subscriptions.go.quota.source", [sub, "go", "quota"], {"credential": {"env": "SENTINEL_GO_QUOTA_KEY"}})
case("unknown api", "providers.go-chat.api", [pro, "go-chat", "api"], S)
# providers: endpoint, credential reference, headers
case("endpoint missing", "providers.go-chat.endpoint", [pro, "go-chat", "endpoint"], delete=True)
case("endpoint on a native provider", "providers.claude.endpoint", [pro, "claude", "endpoint"], "https://SENTINEL.example.test")
case("endpoint with userinfo", "providers.go-chat.endpoint", [pro, "go-chat", "endpoint"], "https://u:SENTINEL@go.example.test/v1")
case("endpoint with a query", "providers.go-chat.endpoint", [pro, "go-chat", "endpoint"], "https://go.example.test/v1?key=SENTINEL")
case("endpoint that is not http", "providers.go-chat.endpoint", [pro, "go-chat", "endpoint"], "file:///SENTINEL")
for name, url in (("a space in the host", "https://go.exa mple.test/SENTINEL"), ("a space in the path", "https://go.example.test/SENTINEL x"),
                  ("a leading space", " https://go.example.test/SENTINEL"), ("a newline", "https://go.example.test/SENTINEL\nx"),
                  ("a tab", "ht\ttps://go.example.test/SENTINEL"), ("a fragment", "https://go.example.test/v1#SENTINEL")):
    case("endpoint with " + name, "providers.go-chat.endpoint", [pro, "go-chat", "endpoint"], url)
case("provider without a credential", "providers.go-chat.credential", [pro, "go-chat", "credential"], delete=True)
for name, ref in (("literal", S), ("two kinds", {"native": True, "env": "SENTINEL_X"}), ("lower-case env", {"env": "sentinel"}),
                  ("relative file", {"file": "SENTINEL/key"}), ("unknown kind", {"value": S}), ("empty", {})):
    case("credential " + name, "providers.go-chat.credential", [pro, "go-chat", "credential"], ref)
case("quota credential literal", "subscriptions.go.quota.credential", [sub, "go", "quota", "credential"], S)
for name, f in (("a NUL", "/SENTINEL\x00key"), ("a newline", "/SENTINEL\nkey")):
    case("credential file with " + name, "providers.go-chat.credential", [pro, "go-chat", "credential"], {"file": f})
case("header value with control characters", "providers.go-anthropic.headers[0].value", [pro, "go-anthropic", "headers", 0, "value"],
     "a\r\nAuthorization: Bearer SENTINEL")
for h in ("Authorization", "proxy-authorization", "X-API-Key", "api-key", "Cookie"):
    case("secret header " + h, "providers.go-anthropic.headers[0]", [pro, "go-anthropic", "headers", 0, "name"], h)
# secret-bearing fields, reported as such
for key, keys in (("api_key", [pro, "meter"]), ("token", [sub, "go", "quota"]), ("secret", [tg, "go-a"]),
                  ("password", [pro, "go-chat"]), ("credential_value", [pool, "meter"])):
    case("secret field " + key, ".".join(keys + [key]), keys + [key], S)
# names that are not safe to echo
case("a name that is not a NAME", "targets.?|targets", [tg, "SENTINEL bad name"], base[tg]["go-a"])
case("a name over 32 characters is not echoed", "?", ["SENTINEL" + "x" * 30], 1)
PY

ncases=0
while IFS='	' read -r file path name; do
	ncases=$((ncases + 1))
	tg check "$file"
	cp "$tmp/out" "$tmp/check.out"
	ok=1
	[ "$rc" = 1 ] && haspath "$path" && clean || ok=0
	grep -qvE '^[^ ]+: .' "$tmp/out" && ok=0
	case $name in "secret field "*) grep -qi secret "$tmp/out" || ok=0 ;; esac
	seen=$(why)
	tg list "$file" --json
	[ "$rc" = 1 ] && clean && cmp -s "$tmp/out" "$tmp/check.out" || { ok=0; seen="$seen; list --json: $(why)"; }
	if [ "$ok" = 1 ]; then pass "S49-AC-1 rejects $name"; else fail "S49-AC-1 rejects $name, at $path ($seen)"; fi
done <"$tmp/list"
[ "$ncases" -gt 80 ] || fail "S49-AC-1 all invalid cases ran (only $ncases)"

# Not JSON, and not an object: "(top): ...". The plain list shows no partial view either.
printf '{"version": 1, "x": "SENTINEL"' >"$tmp/notjson.json"
printf '["SENTINEL"]\n' >"$tmp/array.json"
for f in notjson array; do
	tg check "$tmp/$f.json"
	if [ "$rc" = 1 ] && haspath '(top)' && clean; then pass "S49-AC-1 rejects $f at (top)"
	else fail "S49-AC-1 rejects $f at (top) ($(why))"; fi
done
two=$(awk -F'\t' '$3 == "unknown target pool" {print $1}' "$tmp/list")
tg check "$two"
cp "$tmp/out" "$tmp/check.out"
tg list "$two"
if [ "$rc" = 1 ] && [ -s "$tmp/out" ] && cmp -s "$tmp/out" "$tmp/check.out" && clean; then
	pass "S49-AC-1 the plain list of an invalid file is the check's lines only"
else fail "S49-AC-1 the plain list of an invalid file is the check's lines only ($(why))"; fi
for f in "$tmp/absent.json" "$tmp/cases"; do
	for cmd in check list; do
		tg "$cmd" "$f"
		if [ "$rc" = 2 ] && [ ! -s "$tmp/out" ] && [ -s "$tmp/err" ] && clean; then
			pass "S49-AC-1 $cmd of ${f##*/} (unreadable) is exit 2, stderr only"
		else fail "S49-AC-1 $cmd of ${f##*/} (unreadable) is exit 2, stderr only ($(why))"; fi
	done
done

# --- load(): a typed, immutable snapshot -------------------------------------------------------------------------------
python3 -I -B - "$src/targets.py" "$valid" "$two" "$tmp/absent.json" >"$tmp/load.res" 2>&1 <<'PY' || echo "FAIL: S49-AC-1 load checker ran" >>"$tmp/load.res"
import collections.abc, dataclasses, importlib.util, numbers, pathlib, sys
path, valid, invalid, absent = sys.argv[1:]
m = snap = None
try:
    spec = importlib.util.spec_from_file_location("targets", path)
    m = importlib.util.module_from_spec(spec)
    sys.modules["targets"] = m
    spec.loader.exec_module(m)
    snap = m.load(valid)
except Exception:
    pass
def check(name, f):
    try:
        ok = bool(f())
    except BaseException:
        ok = False
    print(("PASS" if ok else "FAIL") + ": S49-AC-1 " + name)
def raises(f):
    try:
        f()
    except Exception:
        return True
    return False
def frozen(x):
    if isinstance(x, (str, bytes, numbers.Number, pathlib.PurePath, type(None), frozenset)):
        return True
    if dataclasses.is_dataclass(x):
        return all(raises(lambda: setattr(x, f.name, None)) and frozen(getattr(x, f.name)) for f in dataclasses.fields(x))
    if isinstance(x, collections.abc.Mapping):
        def put():
            x["new"] = None
        return raises(put) and all(frozen(v) for v in x.values())
    if isinstance(x, tuple):
        return all(frozen(v) for v in x)
    return False
parts = ("subscriptions", "providers", "pools", "targets", "ladder", "roles")
check("load returns a dataclass with the six parts",
      lambda: dataclasses.is_dataclass(snap) and all(len(getattr(snap, p)) for p in parts))
check("the snapshot's names and ladder are the file's",
      lambda: len(snap.ladder) == 4 and tuple(snap.ladder[0]) is not None and set(snap.roles) >= {"difficult", "tester"}
      and len(snap.roles) == 8 and len(snap.targets) == 7 and set(snap.pools) == {"claude", "openai", "go", "meter"})
check("the snapshot is immutable all the way down", lambda: snap is not None and frozen(snap))
def bad(file, exc):
    try:
        m.load(file)
    except exc as e:
        return e
    return None
def invalid_ok():
    e = bad(invalid, m.Invalid)
    text = " ".join(map(str, e.problems)) + str(e)
    return e.problems and "targets.go-a.pool" in text and "sentinel" not in text.lower()
check("load raises Invalid with redacted path-specific problems", invalid_ok)
check("load raises Unreadable for a missing file",
      lambda: bad(absent, m.Unreadable) is not None and "sentinel" not in str(bad(absent, m.Unreadable)).lower())
def no_source_invalid():
    import json
    d = json.load(open(valid))
    d["subscriptions"]["go"]["quota"] = {}
    f = pathlib.Path(absent).parent / "nosource.json"
    f.write_text(json.dumps(d))
    e = bad(str(f), m.Invalid)
    return e is not None and "subscriptions.go.quota.source" in " ".join(map(str, e.problems))
check("load raises Invalid for a quota without a source", no_source_invalid)
PY
tally "$tmp/load.res"

echo "targets.test.sh: $fails failure(s)"
[ "$fails" -eq 0 ]
