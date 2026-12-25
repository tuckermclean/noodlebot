#!/bin/sh
# W07 site-stats: `site.py build` / `publish` write stats.json, the daily counters of the public repositories' role runs.
#   sh scheduler/site-w07.test.sh   (make test)
#
# Fixture testdata/site-w07/: ledgers of acme/alpha and acme/bravo (public) and acme/hidden (private), TZ=XXX-2 (UTC+2),
# --now 2026-11-19T12:00Z. expected-stats.json holds the counters worked out by hand; site/test/stats.test.mjs renders
# the same file, so both copies of C04's formulas are pinned to the same figures.
#
# The contract of stats.json (scheduler/site-stats-schema.json is {"version": 1, "files": {"stats": T}} in the type
# language of site-schema.json, T as EXPECTED below): {"rows": [{repo, day "YYYY-MM-DD", role, model,
#   attempts {"1".."4": {total, green}}, fail {total, gate_failed, review_rejected, abandoned},
#   slices {count, passed, reached_4, stopped}, cost {known, unknown, usd}, reviews {count, request_changes}}]}
# A slice counts on its last run's local day, under its first implementer attempt's model; a slice review under the
# reviewed implementer run's model (role reviewer). Rows may be split or carry zeros; tester rows are not compared.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
fx=$src/testdata/site-w07
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset USAGE_7D_MARGIN GH_TOKEN
HOME=$tmp/home TZ=XXX-2
export HOME TZ GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
NOW=1795089600
mkdir -p "$HOME/.config/noodlebot" "$tmp/bin" "$tmp/ghd" "$tmp/cwd"
cp "$fx/repos" "$HOME/.config/noodlebot/repos"

# mkroot <dir> [ledger repo names...]: a runtime root with alpha, bravo public, hidden private, those ledgers
mkroot() {
	r=$1; shift
	for n in alpha bravo hidden; do mkdir -p "$r/state/$n"; echo public >"$r/state/$n/visibility"; done
	echo private >"$r/state/hidden/visibility"
	for n in "$@"; do cp "$fx/state/$n/role-runs.jsonl" "$r/state/$n/"; done
}
mkroot "$tmp/data" alpha bravo hidden
mkroot "$tmp/none"
mkroot "$tmp/private" hidden
build() { # <root> <out>
	(cd "$tmp/cwd" && python3 -I "$src/site.py" build --data-root "$1" --repos "$fx/repos" --out "$2" --now $NOW \
		>"$2.log" 2>&1 </dev/null)
	echo $? >"$2.rc"
}
build "$tmp/data" "$tmp/out"
build "$tmp/none" "$tmp/out-none"
build "$tmp/private" "$tmp/out-private"

# attempt_stats.py's own figures for the 90 days and for a sub-range
for range in 2026-08-22:2026-11-19 2026-11-10:2026-11-12; do
	NOODLEBOT_DATA=$tmp/data python3 -I "$src/attempt_stats.py" --json --since "${range%:*}" --until "${range#*:}" \
		>"$tmp/as-$range.json" 2>"$tmp/as.err" </dev/null
done

printf '#!/bin/sh\nprev=\nfor a in "$@"; do\n\t[ "$prev" = --input ] && cp "$a" "%s/body.json"\n\tprev=$a\ndone\necho "{}"\n' \
	"$tmp/ghd" >"$tmp/bin/gh"
chmod +x "$tmp/bin/gh"
(cd "$tmp/cwd" && GH_TOKEN=fake PATH=$tmp/bin:$PATH python3 -I "$src/site.py" publish --data-root "$tmp/data" \
	--repos "$fx/repos" --gist 0123abcd0123abcd --now $NOW >"$tmp/publish.log" 2>&1 </dev/null)

cat >"$tmp/check.py" <<'PY'
import json, os, sys
src, fx, tmp = sys.argv[1:4]
fails = 0

def check(name, fn):
    global fails
    try:
        why = fn()
    except Exception as e:  # a missing file or key is a failed check, never a crash
        why = "%s: %s" % (type(e).__name__, str(e)[:200])
    if why:
        fails += 1
        print("FAIL: %s (%s)" % (name, str(why)[:300]))
    else:
        print("PASS: " + name)

def load(p):
    with open(p, encoding="utf-8") as f:
        return json.load(f)

S, I, N = "string", "integer", "number"
def obj(**kw): return {"object": kw}
pair = obj(total=I, green=I)
EXPECTED = obj(rows={"array": obj(repo=S, day=S, role=S, model=S, attempts={"object": {n: pair for n in "1234"}},
    fail=obj(total=I, gate_failed=I, review_rejected=I, abandoned=I),
    slices=obj(count=I, passed=I, reached_4=I, stopped=I), cost=obj(known=I, unknown=I, usd=N),
    reviews=obj(count=I, request_changes=I))})

def valid(v, t, at="stats"):
    if isinstance(t, str):
        ok = {"string": lambda: isinstance(v, str), "integer": lambda: type(v) is int,
              "number": lambda: type(v) in (int, float), "boolean": lambda: type(v) is bool}[t]()
        return None if ok else "%s is not %s: %r" % (at, t, v)
    if "nullable" in t:
        return None if v is None else valid(v, t["nullable"], at)
    if "array" in t:
        if not isinstance(v, list):
            return at + " is not a list"
        return next((w for w in (valid(x, t["array"], at + "[]") for x in v) if w), None)
    if not isinstance(v, dict) or set(v) != set(t["object"]):
        return "%s keys are %r, want %r" % (at, sorted(v) if isinstance(v, dict) else v, sorted(t["object"]))
    return next((w for w in (valid(v[k], t["object"][k], at + "." + k) for k in v) if w), None)

stats = lambda: load(tmp + "/out/stats.json")

def add(a, b):
    if isinstance(b, dict):
        return {k: add((a or {}).get(k), v) for k, v in b.items()}
    return (a or 0) + b

def by_key(doc):
    out = {}
    for r in doc["rows"]:
        if r["role"] == "tester":
            continue
        key = (r["repo"], r["day"], r["role"], r["model"])
        out[key] = add(out.get(key), {k: r[k] for k in ("attempts", "fail", "slices", "cost", "reviews")})
    def nonzero(v):
        return any(nonzero(x) for x in v.values()) if isinstance(v, dict) else v != 0
    def rounded(v):
        return {k: rounded(x) for k, x in v.items()} if isinstance(v, dict) else round(v, 9)
    return {k: rounded(v) for k, v in out.items() if nonzero(v)}

def ac1_schema():
    s = load(src + "/site-stats-schema.json")
    if s != {"version": 1, "files": {"stats": EXPECTED}}:
        return "site-stats-schema.json is not the contract in this test's header"
    return valid(stats(), s["files"]["stats"])

def ac1_counters():
    got, want = by_key(stats()), by_key(load(fx + "/expected-stats.json"))
    diff = sorted(k for k in set(got) | set(want) if got.get(k) != want.get(k))
    return diff and "differs at %r: got %r want %r" % (diff[0], got.get(diff[0]), want.get(diff[0]))

def rate(n, d): return n / d if d else None

def figures(rows, role):
    t = None
    for r in rows:
        t = add(t, {k: r[k] for k in ("attempts", "fail", "slices", "cost", "reviews")})
    if role == "reviewer":
        v = t["reviews"]
        return {"reviews": {"count": v["count"], "request_changes": v["request_changes"],
                            "rate": rate(v["request_changes"], v["count"])}}
    a = {n: {"green": p["green"], "total": p["total"], "rate": rate(p["green"], p["total"])}
         for n, p in t["attempts"].items()}
    f, s, c = t["fail"], t["slices"], t["cost"]
    return {"attempts": a, "first_attempt_pass_rate": a["1"],
            "fail": {k: {"count": f[k], "total": f["total"], "rate": rate(f[k], f["total"])}
                     for k in ("gate_failed", "review_rejected", "abandoned")},
            "slices": {"count": s["count"], **{k: {"count": s[k], "rate": rate(s[k], s["count"])}
                                               for k in ("reached_4", "stopped")}},
            "cost": {"passed": s["passed"], "mean_usd": c["usd"] / c["known"] if c["known"] else None,
                     "known": c["known"], "unknown": c["unknown"]}}

def same(a, b):
    if isinstance(a, dict):
        return isinstance(b, dict) and set(a) == set(b) and all(same(a[k], b[k]) for k in a)
    if isinstance(a, float) or isinstance(b, float):
        return a is not None and b is not None and abs(a - b) < 1e-9
    return a == b

def ac1_formulas(rng):
    since, until = rng.split(":")
    doc = load("%s/as-%s.json" % (tmp, rng))
    rows = [r for r in stats()["rows"] if since <= r["day"] <= until]
    seen = 0
    for g in doc["groups"]:
        if g["repo"] not in ("acme/alpha", "acme/bravo") or g["role"] == "tester":
            continue
        mine = [r for r in rows if r["repo"] == g["repo"] and r["role"] == g["role"] and g["model"] in ("all", r["model"])]
        if not mine:
            return "no rows for %s %s %s" % (g["repo"], g["role"], g["model"])
        want = {k: v for k, v in g.items() if k not in ("repo", "role", "model", "outcomes")}
        got = figures(mine, g["role"])
        if not same(got, want):
            return "%s %s %s: %r != %r" % (g["repo"], g["role"], g["model"], got, want)
        seen += 1
    if not seen:
        return "attempt_stats.py gave no group"
    models = {(g["repo"], g["role"], g["model"]) for g in doc["groups"]}
    extra = [k for k in by_key({"rows": rows}) if (k[0], k[2], k[3]) not in models]
    return extra and "rows attempt_stats.py has no group for: %r" % extra[:3]

def outputs():
    out = {n: open(os.path.join(tmp, "out", n), encoding="utf-8").read() for n in os.listdir(tmp + "/out")}
    if "stats.json" not in out:
        raise AssertionError("no stats.json")
    return out

def ac1_private():
    for n, body in outputs().items():
        for bad in ("acme/hidden", "private-model", "H99", "LABEL-SECRET", "SESSION-ID", tmp):
            if bad in n or bad in body:
                return "%r in %s" % (bad, n)

def ac1_sorted():
    body = outputs()["stats.json"]
    want = json.dumps(json.loads(body), sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n"
    return body != want and "not sorted-key compact JSON like the other files"

W01 = ["activity.json", "repo.acme.alpha.json", "repo.acme.bravo.json", "throttle.json"]
def files_of(out):
    rc = open("%s/%s.rc" % (tmp, out)).read().strip()
    got = sorted(os.listdir("%s/%s" % (tmp, out)))
    return (rc != "0" or got != W01) and "rc=%s files=%r" % (rc, got)

def ac2_publish():
    files = load(tmp + "/ghd/body.json")["files"]
    if "stats.json" not in files:
        return "PATCH files: %r" % sorted(files)
    if files["stats.json"]["content"] != open(tmp + "/out/stats.json", encoding="utf-8").read():
        return "the sent stats.json is not the built one"
    if "stats.json" not in json.loads(files["manifest.json"]["content"])["files"]:
        return "the manifest does not list stats.json"

check("W07-AC-1 stats.json is valid against scheduler/site-stats-schema.json", ac1_schema)
check("W07-AC-1 the counters by repository, local day, role and model are the fixture's, 90 days only", ac1_counters)
check("W07-AC-1 C04's formulas over the counters give attempt_stats.py --json for the 90 days",
      lambda: ac1_formulas("2026-08-22:2026-11-19"))
check("W07-AC-1 C04's formulas over the counters give attempt_stats.py --json for 2026-11-10..12",
      lambda: ac1_formulas("2026-11-10:2026-11-12"))
check("W07-AC-1 no private repository, ledger label, session id or local path in any output file", ac1_private)
check("W07-AC-1 stats.json is sorted-key JSON without spaces", ac1_sorted)
check("W07-AC-2 with no ledger the build writes exactly W01's files and no stats.json", lambda: files_of("out-none"))
check("W07-AC-2 with a ledger only in a private repository no stats.json is written", lambda: files_of("out-private"))
check("W07-AC-2 a publish of the fixture with ledgers sends stats.json in its PATCH", ac2_publish)
sys.exit(1 if fails else 0)
PY
python3 -I "$tmp/check.py" "$src" "$fx" "$tmp"
