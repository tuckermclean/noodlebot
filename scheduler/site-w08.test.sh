#!/bin/sh
# W08 slice 2 (W08-AC-3 to AC-6): `site.py build` / `publish` write pools.json when the capacity record holds two or more
# pools. Every check prints PASS or FAIL on a line of its own, and the file runs to its end whatever is missing.
#   sh scheduler/site-w08.test.sh   (make test)
#
# Fixture testdata/site-w08/: capacities.json (zed a subscription pool, eligible; paid metered, cooling down until
# NOW+900; codex eligible), the repository list (acme/alpha public, acme/MKprivate-repo private) and the budget file.
# --now 2026-11-19T12:00Z. Profile files (they name local paths), usage.json and session folders (their mtimes) are
# made here.
#
# The contract of pools.json (scheduler/site-pools-schema.json is {"version": 1, "files": {"pools": T}} in the type
# language of site-schema.json, T as EXPECTED below):
#   {pools [{name, harness?, state, reason?, reopens?, windows [{name, utilization?, resets_at?, status?}], running,
#       max_sessions?, spend? {settled_usd, unknown_usd, reserved_usd, limit_usd?}, history [{t, u}]}],
#    month? {month "YYYY-MM", spend_usd, budget_usd}, recent [{pool, harness?, kind, started}],
#    summary {open [name], reopens?}}       (? = may be null)
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset USAGE_5H_LIMIT USAGE_7D_PACE USAGE_7D_MARGIN GH_TOKEN
HOME=$tmp/home TZ=UTC CODEX_HOME=$tmp/codex-home SCHED_THROTTLE=0
export HOME TZ CODEX_HOME SCHED_THROTTLE GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
cat >"$tmp/check.py" <<'PY'
import copy, json, os, re, shutil, subprocess, sys

src, tmp = sys.argv[1:3]
fx = src + "/testdata/site-w08"
home = os.environ["HOME"]
NOW = 1795089600
RESET = NOW + 3600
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

def put(path, body, mtime=None):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(body)
    if mtime is not None:
        os.utime(path, (mtime, mtime))

def get(path):
    with open(path, encoding="utf-8") as f:
        return f.read()

# ---- profile files, each with a marker in its credential path, endpoint, model and key
put(tmp + "/MK-tokenpath", "MK-credential\n")
marks = "AUTH=api-key\nTOKEN_FILE=%s/MK-tokenpath\nANTHROPIC_BASE_URL=https://MK-endpoint.example\n" \
        "ANTHROPIC_MODEL=MK-model\nAPI_KEY=MK-key\n" % tmp
profiles = home + "/.config/noodlebot/profiles/"
put(profiles + "zed", marks + "MAX_SESSIONS=2\n")
put(profiles + "paid", marks + "METERED=1\nSPEND_LIMIT_USD=5.00\nSPEND_RESERVE_USD=0.40\n")
put(profiles + "broken", marks + "MK-not-a-setting\n")
budget = home + "/.config/noodlebot/budget"
put(budget, get(fx + "/budget"))

# ---- the runtime root: usage.json and session folders
root = tmp + "/data"
for name, vis in (("alpha", "public"), ("MKprivate-repo", "private")):
    put("%s/state/%s/visibility" % (root, name), vis + "\n")
good = [[NOW - 700 + 10 * k, k / 200, RESET] for k in range(70)]
put(root + "/state/usage.json", json.dumps({"updated": NOW - 60, "windows": {}, "samples5h": [], "profiles": {
    "zed": {"windows": {"five_hour": {"resetsAt": RESET, "utilization": 0.4, "status": "allowed", "observed": NOW - 60}},
            "samples5h": [[NOW - 20000, 0.9, RESET - 18000]] + good + [[NOW + 100, 0.8, RESET]]},
    "paid": {"windows": {}, "samples5h": [[NOW - 100, 0.5, RESET]]}}}))
thinned = good if len(good) <= 60 else [good[round(k * (len(good) - 1) / 59)] for k in range(60)]

def unit(repo, kind, uid, files, **content):
    """A unit folder; files is {file name: seconds before NOW of its mtime}."""
    d = "%s/state/%s/%s/%s" % (root, repo, kind, uid)
    os.makedirs(d, exist_ok=True)
    for n, ago in files.items():
        n = n.replace("_", ".")
        put(d + "/" + n, content.get(n.replace(".", "_"), "") + ("\n" if n in ("profile", "harness") else ""), NOW - ago)

A, H = "alpha", "MKprivate-repo"
unit(A, "node", "MKUNIT1", {"profile": 100, "starts": 5, "session_jsonl": 1}, profile="zed")   # profile's mtime, not later files'
unit(H, "issue", "7", {"profile": 200}, profile="paid")
unit(A, "pr", "8", {"starts": 300, "session_pid": 3})                       # no profile: anthropic; starts before pid
unit(H, "adopt", "MKUNIT2", {"profile": 400, "harness": 2}, profile="codex", harness="codex")
unit(A, "node", "MKUNIT3", {"session_pid": 500, "session_jsonl": 4})
unit(H, "node", "MKUNIT4", {"session_jsonl": 600})
unit(A, "issue", "9", {"profile": 700}, profile="codex")                    # no harness file: the pool's
unit(H, "pr", "10", {"profile": 800}, profile="gone")                       # not a recorded pool: harness null
unit(A, "adopt", "MKUNIT5", {"profile": 900, "harness": 900}, profile="zed", harness="codex")   # the folder's harness wins
unit(H, "node", "MKUNIT6", {"profile": 1000}, profile="paid")
unit(A, "node", "MKUNIT7", {"profile": 1100}, profile="zed")                # eleventh and on: left out
unit(H, "issue", "11", {"profile": 1200}, profile="zed")
unit(A, "node", "MKNOSESSION", {"harness": 10}, harness="codex")            # none of the four files: no session
unit(A, "node", "MKUNIT1/roles/tester", {"profile": 6}, profile="codex")    # a role subfolder: not counted

def rec(pool, harness, kind, ago):
    return {"pool": pool, "harness": harness, "kind": kind, "started": NOW - ago}
RECENT = [rec("zed", "claude-code", "node", 100), rec("paid", "claude-code", "triage", 200),
          rec("anthropic", None, "update", 300), rec("codex", "codex", "adopt", 400),
          rec("anthropic", None, "node", 500), rec("anthropic", None, "node", 600),
          rec("codex", "codex", "triage", 700), rec("gone", None, "update", 800),
          rec("zed", "codex", "adopt", 900), rec("paid", "claude-code", "node", 1000)]

def win(name, u, reset):
    return {"name": name, "utilization": u, "resets_at": reset, "status": "allowed"}

def pool(name, harness, **kw):
    p = {"name": name, "harness": harness, "state": "eligible", "reason": None, "reopens": None, "windows": [],
         "running": 0, "max_sessions": None, "spend": None, "history": []}
    p.update(kw)
    return p

POOLS = [pool("zed", "claude-code", max_sessions=2, history=[{"t": s[0], "u": s[1]} for s in thinned],
              windows=[win("five_hour", 0.4, RESET), win("seven_day", 0.2, NOW + 3 * 86400)]),
         pool("paid", "claude-code", state="hard_hold", reason="cooldown until %d" % (NOW + 900), reopens=NOW + 900,
              spend={"settled_usd": 0.6, "unknown_usd": 0.25, "reserved_usd": 0.4, "limit_usd": 5.0}),
         pool("codex", "codex")]

# ---- the builds
def run(args, cwd=tmp, env=None):
    return subprocess.run([sys.executable, "-I", "-B", src + "/site.py"] + args, cwd=cwd, env=env,
                          stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=60)

def build(r, out):
    p = run(["build", "--data-root", r, "--repos", fx + "/repos", "--out", out, "--now", str(NOW)])
    return {"rc": p.returncode, "err": p.stderr,
            "files": {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}}

LEDGER = json.loads(get(fx + "/capacities.json"))

def variant(tag, ledger):
    """A copy of the runtime root with that capacity record (None: no record), and its build."""
    r = "%s/root-%s" % (tmp, tag)
    shutil.copytree(root, r)
    if ledger is not None:
        put(r + "/state/capacities.json", json.dumps(ledger, indent=1))
    return r, build(r, "%s/out-%s" % (tmp, tag))

def led(names=("zed", "paid", "codex"), **cool):
    d = {"profiles": {n: copy.deepcopy(LEDGER["profiles"].get(n, {})) for n in names}}
    for n, ahead in cool.items():
        d["profiles"][n]["cooldown_until"] = NOW + ahead
    return d

def snap(r):
    out = {}
    for d, dirs, files in os.walk(r):
        for n in dirs:
            out[os.path.join(d, n)] = None
        for n in files:
            with open(os.path.join(d, n), "rb") as f:
                out[os.path.join(d, n)] = (f.read(), os.stat(os.path.join(d, n)).st_mtime_ns)
    return out

main_root = "%s/root-main" % tmp
shutil.copytree(root, main_root)
shutil.copy(fx + "/capacities.json", main_root + "/state/capacities.json")
before = snap(main_root)
first = build(main_root, tmp + "/out-main")
after = snap(main_root)
second = build(main_root, tmp + "/out-main2")
_, norecord = variant("norecord", None)

def doc(b=first):
    if "pools.json" not in b["files"]:
        raise AssertionError("no pools.json (rc %s, %r)" % (b["rc"], b["err"][-150:]))
    return json.loads(b["files"]["pools.json"])

def same(a, b):
    if isinstance(b, dict):
        return isinstance(a, dict) and set(a) == set(b) and all(same(a[k], b[k]) for k in b)
    if isinstance(b, list):
        return isinstance(a, list) and len(a) == len(b) and all(map(same, a, b))
    if isinstance(b, float):
        return type(a) in (int, float) and abs(a - b) < 1e-9
    return a == b

def equal(got, want):
    if same(got, want):
        return None
    if isinstance(want, list) and isinstance(got, list):
        if len(got) != len(want):
            return "%d entries, want %d: %r" % (len(got), len(want), got[:3])
        got, want = next((g, w) for g, w in zip(got, want) if not same(g, w))
    if isinstance(want, dict) and isinstance(got, dict) and set(got) == set(want):
        k = next(k for k in want if not same(got[k], want[k]))
        return "%s: got %r want %r" % (k, got[k], want[k])
    return "got %r want %r" % (got, want)

S, I, N = "string", "integer", "number"
def obj(**kw): return {"object": kw}
def arr(t): return {"array": t}
def opt(t): return {"nullable": t}
EXPECTED = obj(
    pools=arr(obj(name=S, harness=opt(S), state=S, reason=opt(S), reopens=opt(I),
                  windows=arr(obj(name=S, utilization=opt(N), resets_at=opt(I), status=opt(S))), running=I,
                  max_sessions=opt(I), spend=opt(obj(settled_usd=N, unknown_usd=N, reserved_usd=N, limit_usd=opt(N))),
                  history=arr(obj(t=I, u=N)))),
    month=opt(obj(month=S, spend_usd=N, budget_usd=N)),
    recent=arr(obj(pool=S, harness=opt(S), kind=S, started=I)),
    summary=obj(open=arr(S), reopens=opt(I)))

def valid(v, t, at="pools"):
    if isinstance(t, str):
        ok = {"string": isinstance(v, str), "integer": type(v) is int, "number": type(v) in (int, float)}[t]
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

def ac3_schema():
    s = json.loads(get(src + "/site-pools-schema.json"))
    if s != {"version": 1, "files": {"pools": EXPECTED}}:
        return "site-pools-schema.json is not the contract in this test's header"
    return valid(doc(), s["files"]["pools"])

def ac3_pool(k):
    got = doc()["pools"]
    names = [p["name"] for p in got]
    return equal(got[k], POOLS[k]) if names == ["zed", "paid", "codex"] else "pools are %r" % names

def ac3_identical():
    doc()
    body = first["files"]["pools.json"]
    if first["files"] != second["files"]:
        return "the two builds differ"
    want = json.dumps(json.loads(body), sort_keys=True, separators=(",", ":"), ensure_ascii=False) + "\n"
    return body != want and "not sorted-key compact JSON like the other files"

check("W08-AC-3 pools.json is valid against scheduler/site-pools-schema.json", ac3_schema)
for k, name in enumerate(("subscription pool zed", "metered pool paid", "codex pool")):
    check("W08-AC-3 the %s is the fixture's, history included" % name, lambda: ac3_pool(k))
check("W08-AC-3 month is the month's metered spend and budget",
      lambda: equal(doc()["month"], {"month": "2026-11", "spend_usd": 1.25, "budget_usd": 50.0}))
check("W08-AC-3 recent is the last ten sessions of both repositories, newest first: pool, harness, kind, started only",
      lambda: equal(doc()["recent"], RECENT))
check("W08-AC-3 summary names the eligible pools and the held pool's reopening",
      lambda: equal(doc()["summary"], {"open": ["zed", "codex"], "reopens": NOW + 900}))
check("W08-AC-3 two builds are byte-identical, sorted-key JSON without spaces", ac3_identical)

def month_without_metered():
    _, b = variant("unmetered", led(("zed", "codex")))
    return equal(doc(b)["month"], None)
check("W08-AC-3 with no metered pool month is null though the budget file is there", month_without_metered)

def summary(tag, cool, want_open, want_reopens):
    _, b = variant(tag, led(**cool))
    return equal(doc(b)["summary"], {"open": want_open, "reopens": want_reopens})
check("W08-AC-4 with every pool held open is empty and reopens is the earliest time",
      lambda: summary("held", {"zed": 1800, "paid": 900, "codex": 2400}, [], NOW + 900))
check("W08-AC-4 with one pool eligible open names it",
      lambda: summary("oneopen", {"zed": 1800, "paid": 900}, ["codex"], NOW + 900))

W01 = ["activity.json", "repo.acme.alpha.json", "throttle.json"]
def unchanged(b):
    doc()   # the control: the same build does write pools.json for three pools
    if b["rc"] != 0 or sorted(b["files"]) != W01:
        return "rc=%s files=%r" % (b["rc"], sorted(b["files"]))
    diff = [n for n in W01 if b["files"][n] != norecord["files"].get(n)]
    return diff and "differs from the build without capacities.json: %r" % diff

check("W08-AC-5 with one pool exactly W01's files, no pools.json", lambda: unchanged(variant("one", led(("zed",)))[1]))
check("W08-AC-5 with no pool exactly W01's files, no pools.json", lambda: unchanged(variant("none", led(()))[1]))
check("W08-AC-5 with no capacity record exactly W01's files, no pools.json", lambda: unchanged(norecord))

def ac5_throttle():
    doc()
    return first["files"]["throttle.json"] != norecord["files"]["throttle.json"] and "throttle.json differs"
check("W08-AC-5 with three pools throttle.json is as without a capacity record", ac5_throttle)

def ac5_readonly():
    doc()
    diff = sorted(k for k in set(before) | set(after) if before.get(k, 0) != after.get(k, 0))
    return diff and "changed under the runtime root: %r" % diff[:3]
check("W08-AC-5 the build of three pools writes nothing under the runtime root", ac5_readonly)

def ac5_publish():
    built = first["files"].get("pools.json")
    r = tmp + "/root-publish"
    shutil.copytree(root, r)
    shutil.copy(fx + "/capacities.json", r + "/state/capacities.json")
    put(tmp + "/bin/gh", '#!/bin/sh\nprev=\nfor a in "$@"; do\n\t[ "$prev" = --input ] && cp "$a" "%s/body.json"\n'
        '\tprev=$a\ndone\necho "{}"\n' % tmp)
    os.chmod(tmp + "/bin/gh", 0o755)
    p = run(["publish", "--data-root", r, "--repos", fx + "/repos", "--gist", "0123abcd0123abcd", "--now", str(NOW)],
            env=dict(os.environ, GH_TOKEN="fake", PATH=tmp + "/bin:" + os.environ["PATH"]))
    files = json.loads(get(tmp + "/body.json"))["files"]
    if "pools.json" not in files:
        return "rc %s, PATCH files: %r" % (p.returncode, sorted(files))
    return files["pools.json"]["content"] != built and "the sent pools.json is not the built one"
check("W08-AC-5 a publish of the fixture with pools sends pools.json in its PATCH", ac5_publish)

SECRETS = ("MK", tmp, home, "/home/", "/x/u/")
def leaks(b):
    doc(b)
    for n, body in b["files"].items():
        for bad in SECRETS:
            if bad in n or bad in body:
                return "%r in %s" % (bad, n)

check("W08-AC-6 no marker, private repository name, unit or local path in any file of the build", lambda: leaks(first))

def invalid_profile():
    _, b = variant("broken", led(("zed", "broken")))
    why = leaks(b)
    p = doc(b)["pools"][1]
    return why or ((p["state"] != "off" or not all(w in (p["reason"] or "") for w in ("broken", "KEY=value"))) and "broken pool is %r" % p)
check("W08-AC-6 an invalid profile's pool is off with its reason, with no path or profile text", invalid_profile)

def bad_budget():
    put(budget, "MONTHLY_USD=MK-bad\n")
    try:
        _, b = variant("badbudget", led())
    finally:
        put(budget, get(fx + "/budget"))
    why = leaks(b)
    p = doc(b)["pools"][1]
    return why or (("monthly budget" not in (p["reason"] or "") or doc(b)["month"] is not None)
                   and "paid reason %r, month %r" % (p["reason"], doc(b)["month"]))
check("W08-AC-6 a bad budget file's reason is published without its path or text", bad_budget)

def readme():
    s = get(os.path.dirname(src) + "/README.md")
    m = re.search(r"^## Status site\n(.*?)(?=^## |\Z)", s, re.M | re.S)
    said = " ".join(p for p in re.split(r"\n\s*\n", m.group(1)) if "pools.json" in p)
    said = re.sub(r"\s+", " ", said).lower()
    if not said:
        return "the status-site section does not list pools.json"
    want = {"when it is written (two or more pools)": r"two or more|at least two|more than one",
            "never": r"\bnever\b|\bno\b", "credentials": r"credential|\bkeys?\b", "endpoints": r"endpoint",
            "repository names": r"repositor", "paths": r"\bpaths?\b"}
    missing = [k for k, rx in want.items() if not re.search(rx, said)]
    return missing and "the text on pools.json does not say: %s" % ", ".join(missing)
check("W08-AC-6 the README's status-site section lists pools.json, when it is written and what it never holds", readme)
# ---- W08-AC-3 / AC-6: what recent may publish from a session folder's profile and harness files
def session_build(tag, *sessions):
    """A copy of the runtime root with the capacity record and more sessions, each (unit id, seconds before NOW,
    profile text, harness text); FIFO as a text makes that path a FIFO with no writer. The build is bounded."""
    r = "%s/root-%s" % (tmp, tag)
    shutil.copytree(root, r)
    put(r + "/state/capacities.json", json.dumps(led()))
    for uid, ago, prof, harn in sessions:
        d = "%s/state/%s/node/%s" % (r, A, uid)
        os.makedirs(d)
        for n, body in (("profile", prof), ("harness", harn)):
            if body is FIFO:
                os.mkfifo(d + "/" + n)
                os.utime(d + "/" + n, (NOW - ago, NOW - ago))
            elif body is not None:
                put(d + "/" + n, body + "\n", NOW - ago)
    out = "%s/out-%s" % (tmp, tag)
    p = subprocess.run([sys.executable, "-I", "-B", src + "/site.py", "build", "--data-root", r, "--repos",
                        fx + "/repos", "--out", out, "--now", str(NOW)], cwd=tmp, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=20)
    return {"rc": p.returncode, "err": p.stderr,
            "files": {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}}

FIFO = object()

def recent_is(b, added):
    return leaks(b) or equal(doc(b)["recent"], (added + RECENT)[:10])

for tag, what, value in (
        ("url", "a URL with a password", "https://MKuser:MKpassword@MK-endpoint.example/v1"),
        ("assign", "a key assignment and a repository name", "ANTHROPIC_API_KEY=MKx acme/MKprivate-repo"),
        ("huge", "2 MB of text", "MK" * (1 << 20))):
    check("W08-AC-6 a profile file holding %s leaves that session out of recent" % what,
          lambda: recent_is(session_build("prof-" + tag, ("odd", 10, value, None)), []))

# hyphenated, so that no run is long enough for site.py's token filter to redact it
FITS, OVER = ("b" * 31 + "-") * 2, ("a" * 31 + "-") * 2 + "a"
check("W08-AC-3 a profile name of 64 characters is published, one of 65 leaves its session out",
      lambda: recent_is(session_build("prof-long", ("long", 10, OVER, None), ("fits", 20, FITS, None)),
                        [rec(FITS, None, "node", 20)]))

ODD_HARNESS = "https://MKuser:MKpassword@MK-endpoint.example ANTHROPIC_API_KEY=MKx"
check("W08-AC-6 an odd harness file is replaced by the pool's harness",
      lambda: recent_is(session_build("harn-pool", ("odd", 10, "zed", ODD_HARNESS)),
                        [rec("zed", "claude-code", "node", 10)]))
check("W08-AC-6 an odd harness file of an unrecorded pool is published as null",
      lambda: recent_is(session_build("harn-null", ("odd", 10, "gone", ODD_HARNESS)),
                        [rec("gone", None, "node", 10)]))

def fifo_profile():
    b = session_build("fifo-prof", ("fifo", 10, FIFO, None))
    if b["rc"] != 0:
        return "rc=%s %r" % (b["rc"], b["err"][-150:])
    # the contract does not say whether such a session is left out or counted as having no profile file
    return recent_is(b, []) and recent_is(b, [rec("anthropic", None, "node", 10)])
check("W08-AC-3 a FIFO named profile does not hang the build", fifo_profile)
check("W08-AC-3 a FIFO named harness does not hang the build and the pool's harness is published",
      lambda: recent_is(session_build("fifo-harn", ("fifo", 10, "zed", FIFO)),
                        [rec("zed", "claude-code", "node", 10)]))
# ---- W08-AC-3: the profile of a folder that capacity.py pools itself reads (session.pid or session.jsonl)
USAGE_LINE = json.dumps({"type": "rate_limit_event", "rate_limit_info": {
    "status": "allowed", "rateLimitType": "five_hour", "resetsAt": RESET, "utilization": 0.1}}) + "\n"

def pools_build(tag, profile, extra):
    """One more node session with profile (FIFO, or its bytes) and a session.pid or session.jsonl beside it. The build
    has 15 s; its whole process group is then killed, so that no reader stays blocked on the FIFO."""
    r = "%s/root-%s" % (tmp, tag)
    shutil.copytree(root, r)
    put(r + "/state/capacities.json", json.dumps(led()))
    d = "%s/state/%s/node/odd" % (r, A)
    os.makedirs(d)
    if profile is FIFO:
        os.mkfifo(d + "/profile")
    else:
        with open(d + "/profile", "wb") as f:
            f.write(profile)
    os.utime(d + "/profile", (NOW - 10, NOW - 10))
    if extra == "session.pid":
        put(d + "/" + extra, "%d\n" % os.getpid())   # not a run-session.sh: no running session is added
    else:
        put(d + "/" + extra, USAGE_LINE)   # its real mtime: usage.py skips a log older than a week
    out = "%s/out-%s" % (tmp, tag)
    p = subprocess.Popen([sys.executable, "-I", "-B", src + "/site.py", "build", "--data-root", r, "--repos",
                          fx + "/repos", "--out", out, "--now", str(NOW)], cwd=tmp, stdin=subprocess.DEVNULL,
                         stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, start_new_session=True)
    try:
        _, err = p.communicate(timeout=15)
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, 9)
        p.communicate()
        raise AssertionError("the build did not finish in 15 s")
    return {"rc": p.returncode, "err": err,
            "files": {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}}

def pools_and_recent(b, *recents):
    """pools.json is written, the three pools are reported as without that session, and recent is one of recents."""
    if b["rc"] != 0:
        return "rc=%s %r" % (b["rc"], b["err"][-150:])
    why = [recent_is(b, added) for added in recents]
    return equal(doc(b)["pools"], POOLS) or (all(why) and why[0])

# as above: a session whose profile is a FIFO is left out or counted as having no profile file
NO_FILE = ([], [rec("anthropic", None, "node", 10)])
for extra, what in (("session.pid", "a session.pid"), ("session.jsonl", "a session.jsonl with a usage event")):
    check("W08-AC-3 a FIFO named profile beside %s does not hang the build and pools.json is written" % what,
          lambda: pools_and_recent(pools_build("fifo-" + extra, FIFO, extra), *NO_FILE))
    check("W08-AC-3 a non-UTF-8 profile beside %s leaves that session alone out and pools.json is written" % what,
          lambda: pools_and_recent(pools_build("utf8-" + extra, b"\xff\xfeMK\n", extra), []))
# ---- W08-AC-1 / AC-4: the published verdict is select's, and loop.sh runs select with the weekly pace hold on by default
def paced(tag, value):
    """zed's state and summary.open when its 7-day window is far ahead of pace (90% used at a seventh of the week) and
    USAGE_7D_PACE is value (None: unset) in the build's environment."""
    d = led()
    d["profiles"]["zed"]["windows"]["seven_day"].update(utilization=0.9, resetsAt=NOW + 6 * 86400)
    r = "%s/root-%s" % (tmp, tag)
    shutil.copytree(root, r)
    put(r + "/state/capacities.json", json.dumps(d))
    out = "%s/out-%s" % (tmp, tag)
    env = dict(os.environ) if value is None else dict(os.environ, USAGE_7D_PACE=value)
    p = run(["build", "--data-root", r, "--repos", fx + "/repos", "--out", out, "--now", str(NOW)], env=env)
    got = doc({"rc": p.returncode, "err": p.stderr,
               "files": {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}})
    return next(q["state"] for q in got["pools"] if q["name"] == "zed"), got["summary"]["open"]

HELD, FREE = ("soft_hold", ["codex"]), ("eligible", ["zed", "codex"])

def pace_unset():
    got = paced("pace-unset", None), paced("pace-off", "0")
    return got != (HELD, FREE) and "(unset, 0) gave %r, want %r" % (got, (HELD, FREE))
check("W08-AC-1 W08-AC-4 a pool ahead of its 7-day pace is soft_hold and not open with USAGE_7D_PACE unset, and "
      "eligible with USAGE_7D_PACE=0", pace_unset)

def pace_empty():
    got = paced("pace-empty", "")
    return got != HELD and "gave %r, want %r" % (got, HELD)
check("W08-AC-1 W08-AC-4 a pool ahead of its 7-day pace is soft_hold and not open with USAGE_7D_PACE empty", pace_empty)

# ---- W08-AC-6: fields are chosen by name, never dumped
STAND_IN = """import json, os, subprocess, sys
REAL = os.path.join(os.path.dirname(os.path.abspath(__file__)), "capacity_real.py")

def extra(v):
    if isinstance(v, list):
        return [extra(x) for x in v]
    if isinstance(v, dict):
        return dict({k: extra(x) for k, x in v.items()}, odd_field="MK-extra")
    return v

if __name__ == "__main__":
    p = subprocess.run([sys.executable, "-I", "-B", REAL] + sys.argv[1:], capture_output=True, text=True)
    sys.stderr.write(p.stderr)
    if p.returncode:
        sys.exit(p.returncode)
    print(json.dumps(extra(json.loads(p.stdout))))
else:  # site.py also imports capacity
    with open(REAL, encoding="utf-8") as f:
        exec(compile(f.read(), REAL, "exec"))
"""

def extra_keys():
    """site.py runs the capacity.py beside it: a copy of the scheduler folder whose capacity.py adds a key to every
    object the real one prints."""
    sched = tmp + "/sched-extra"
    shutil.copytree(src, sched, ignore=shutil.ignore_patterns("__pycache__"))
    shutil.copy(src + "/capacity.py", sched + "/capacity_real.py")
    put(sched + "/capacity.py", STAND_IN)
    out = tmp + "/out-extra"
    p = subprocess.run([sys.executable, "-I", "-B", sched + "/site.py", "build", "--data-root", main_root, "--repos",
                        fx + "/repos", "--out", out, "--now", str(NOW)], cwd=tmp, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=60)
    b = {"rc": p.returncode, "err": p.stderr,
         "files": {n: get(os.path.join(out, n)) for n in os.listdir(out)} if os.path.isdir(out) else {}}
    got = doc(b)
    return leaks(b) or valid(got, EXPECTED) or equal(got["pools"], POOLS)
check("W08-AC-6 an extra key the pools command prints (in a pool, window, spend or month) does not reach pools.json",
      extra_keys)
sys.exit(1 if fails else 0)
PY
python3 -I -B "$tmp/check.py" "$src" "$tmp"
