#!/bin/sh
# W10 (W10-AC-1, W10-AC-2): `site.py build` publishes the router's last picks as `routes` in pools.json. Every check
# prints PASS or FAIL on a line of its own, and the file runs to its end whatever is missing.
#   sh scheduler/site-w10.test.sh   (make test)
#
# Capacity record, repository list and budget: testdata/site-w08/ (read only), --now 2026-11-19T12:00Z. The ledger
# state/routes.jsonl is made here, in the form of router.py's `choose`; every text that must not be published holds "MK".
#
# The contract (scheduler/site-routes-schema.json, in the type language of site-pools-schema.json):
#   routes [{time, role, rung, model, pool, moved_from}]   newest first (the reverse of the file), ten at most
# model and pool are the pick's; moved_from is the pool of the same unit's previous pick when it differs, else null.
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN GH_TOKEN
HOME=$tmp/home TZ=UTC CODEX_HOME=$tmp/codex-home SCHED_THROTTLE=0
export HOME TZ CODEX_HOME SCHED_THROTTLE GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
cat >"$tmp/check.py" <<'PY'
import json, os, shutil, subprocess, sys

src, tmp = sys.argv[1:3]
fx = src + "/testdata/site-w08"
home = os.environ["HOME"]
NOW = 1795089600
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

def put(path, body):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(body)

def get(path):
    with open(path, encoding="utf-8") as f:
        return f.read()

for name in ("zed", "paid"):
    put("%s/.config/noodlebot/profiles/%s" % (home, name),
        "AUTH=api-key\nTOKEN_FILE=%s/token\n%s" % (tmp, "METERED=1\nSPEND_LIMIT_USD=5.00\n" if name == "paid" else ""))
put(tmp + "/token", "credential\n")
put(home + "/.config/noodlebot/budget", get(fx + "/budget"))
base = tmp + "/data"
for name, vis in (("alpha", "public"), ("MKprivate-repo", "private")):
    put("%s/state/%s/visibility" % (base, name), vis + "\n")
shutil.copy(fx + "/capacities.json", base + "/state/capacities.json")

# ---- the ledger
def rec(minute, unit, pick, role="implementer", rung=1):
    """One line of the ledger; pick is (model, pool) or "none"."""
    if pick != "none":
        pick = {"name": "MKNAME", "pool": pick[1], "harness": "MKHARNESS", "model": pick[0], "tier": "MKTIER",
                "effort": "MKEFFORT", "rung": rung}
    return json.dumps({"time": "2026-11-19T10:%02d:00Z" % minute, "unit": unit, "role": role, "rung": rung,
                       "tiers": ["MKTIER"], "effort": "MKEFFORT",
                       "candidates": [{"name": "MKCAND", "key": "MKKEY", "outcome": "MKREASON"}], "pick": pick})

def route(minute, model, pool, moved=None, role="implementer", rung=1):
    return {"time": "2026-11-19T10:%02d:00Z" % minute, "role": role, "rung": rung, "model": model, "pool": pool,
            "moved_from": moved}

LINES = [
    rec(1, "MKUNIT-far", ("model-a", "zed")),                  # older than the ten published
    rec(2, "MKUNIT-old", ("model-old", "zed")),
    rec(3, "MKUNIT-old", ("model-old", "zed")),
    rec(4, "MKUNIT-moved", ("model-a", "zed")),
    rec(5, "MKUNIT-stay", ("model-b", "codex"), "tester", 2),
    rec(6, None, ("model-c", "zed")),
    rec(7, "MKUNIT-moved", "none"),                            # not a pick: left out, and no previous pool
    "not json MKJUNK",
    rec(8, "MKUNIT-moved", ("model-d", "paid"), "reviewer", 3),
    '["MKJUNK"]',
    rec(9, "MKUNIT-stay", ("model-e", "codex")),
    rec(10, None, ("model-f", "paid")),                        # no unit: never moved
    rec(11, "MKUNIT-other", ("model-g", "codex")),
    rec(12, "MKUNIT-moved", ("model-h", "paid")),              # same pool as its previous pick
    '{"time": "MKJUNK", "pick": {"model": "MKJUNK"}}',
    rec(13, "MKUNIT-far", ("model-i", "codex")),
    rec(14, "MKUNIT-moved", ("model-j", "zed")),
    rec(15, "MKUNIT-new", ("model-k", "zed")),
    rec(16, "MKUNIT-none", "none"),
]
WANT = [
    route(15, "model-k", "zed"),
    route(14, "model-j", "zed", "paid"),
    route(13, "model-i", "codex", "zed"),
    route(12, "model-h", "paid"),
    route(11, "model-g", "codex"),
    route(10, "model-f", "paid"),
    route(9, "model-e", "codex"),
    route(8, "model-d", "paid", "zed", "reviewer", 3),
    route(6, "model-c", "zed"),
    route(5, "model-b", "codex", None, "tester", 2),
]

def build(tag, ledger=None):
    """The files built from a copy of the runtime root, its state/routes.jsonl made by ledger(path)."""
    r, out = "%s/root-%s" % (tmp, tag), "%s/out-%s" % (tmp, tag)
    shutil.copytree(base, r)
    if ledger is not None:
        ledger(r + "/state/routes.jsonl")
    p = subprocess.run([sys.executable, "-I", "-B", src + "/site.py", "build", "--data-root", r, "--repos",
                        fx + "/repos", "--out", out, "--now", str(NOW)], cwd=tmp, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=10)
    files = {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}
    if p.returncode != 0 or "pools.json" not in files:
        raise AssertionError("build %s: rc %s, files %r, %r" % (tag, p.returncode, sorted(files), p.stderr[-150:]))
    return files

def text(body):
    return lambda path: put(path, body)

built = {}
def main_files():
    if not built:
        built.update(build("main", text("".join(x + "\n" for x in LINES))))
    return built

def routes():
    return json.loads(main_files()["pools.json"])["routes"]

# ---- W10-AC-1
def newest_ten():
    got = [(r.get("time"), r.get("model")) for r in routes()]
    want = [(r["time"], r["model"]) for r in WANT]
    return got != want and "got %r" % got

def fields(keys):
    got = routes()
    if len(got) != len(WANT):
        return "%d routes, want %d" % (len(got), len(WANT))
    bad = [(w["model"], {k: g.get(k, "absent") for k in keys}) for g, w in zip(got, WANT)
           if any(k not in g or g[k] != w[k] or type(g[k]) is not type(w[k]) for k in keys)]
    return bad and "wrong: %r" % bad[:3]

def only_these():
    bad = [sorted(r) for r in routes() if set(r) != set(WANT[0])]
    if bad:
        return "keys %r" % bad[0]
    body = main_files()["pools.json"]
    return "MK" in body and "unpublished text: %r" % body[body.index("MK") - 40:][:120]

def schema():
    want = {"version": 1, "files": {"routes": {"array": {"object": {
        "time": "string", "role": "string", "rung": "integer", "model": "string", "pool": "string",
        "moved_from": {"nullable": "string"}}}}}}
    got = json.loads(get(src + "/site-routes-schema.json"))
    return got != want and "site-routes-schema.json is %r" % got

check("W10-AC-1 routes is the last ten picks newest first, the none decisions and other lines left out", newest_ten)
check("W10-AC-1 each route has the pick's time, role, rung, model and pool",
      lambda: fields(("time", "role", "rung", "model", "pool")))
check("W10-AC-1 moved_from is the unit's earlier pool for a moved pick, else null", lambda: fields(("moved_from",)))
check("W10-AC-1 a route has only those six keys, and pools.json no unit, candidate or reason text", only_these)
check("W10-AC-1 scheduler/site-routes-schema.json names the keys and types of routes", schema)

# ---- W10-AC-2: without picks pools.json is W08's, byte for byte
KEYS = {"pools", "month", "recent", "summary"}

def no_ledger():
    routes()   # the control of these checks: with picks the same build does publish routes
    keys = set(json.loads(build("absent")["pools.json"]))
    return keys != KEYS and "keys %r" % sorted(keys)

def as_before(tag, ledger):
    routes()
    got = build(tag, ledger)["pools.json"]
    if set(json.loads(got)) != KEYS:
        return "keys %r" % sorted(json.loads(got))
    return got != build(tag + "-plain")["pools.json"] and "differs from the build without a ledger"

def locked(path):
    put(path, LINES[0] + "\n")
    os.chmod(path, 0)

check("W10-AC-2 with no ledger pools.json has no routes", no_ledger)
check("W10-AC-2 with an empty ledger pools.json is as without one", lambda: as_before("empty", text("")))
check("W10-AC-2 with only none decisions and lines that are no record pools.json is as without one",
      lambda: as_before("nopick", text(rec(1, "MKUNIT", "none") + '\nnot json\n[1]\n{"pick": "x"}\n')))
check("W10-AC-2 with a ledger that is a directory pools.json is as without one", lambda: as_before("dir", os.mkdir))
check("W10-AC-2 with a ledger that is a FIFO the build ends and pools.json is as without one",
      lambda: as_before("fifo", os.mkfifo))
if os.geteuid() != 0:   # root reads a mode 000 file
    check("W10-AC-2 with a ledger of mode 000 pools.json is as without one", lambda: as_before("locked", locked))

sys.exit(1 if fails else 0)
PY
python3 -I -B "$tmp/check.py" "$src" "$tmp" </dev/null
