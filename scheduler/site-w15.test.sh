#!/bin/sh
# W15 (W15-AC-3, W15-AC-4, W15-AC-5): a repository file of `site.py build` carries `groups` (the graph's block) and each
# node's home `issue`; a repository that stops being public loses its file from the gist. Every check prints PASS or
# FAIL on a line of its own, and the file runs to its end whatever is missing.
#   sh scheduler/site-w15.test.sh   (make test)
#
# Repositories (all made here): acme/good (valid block, hostile names, every home-issue source), acme/faulty (one of
# each faulty entry), acme/plain (no block), acme/shaped (groups is not a list), acme/priv (private).
set -u
src=$(cd "$(dirname "$0")" && pwd -P)
tmp=$(mktemp -d) && [ -d "$tmp" ] || exit 1
trap 'chmod -R u+rwX "$tmp" 2>/dev/null; rm -rf "$tmp"' EXIT
for v in $(env | sed -n 's/^\(SCHED_[A-Za-z0-9_]*\|NOODLEBOT_[A-Za-z0-9_]*\)=.*/\1/p'); do unset "$v"; done
unset GH_TOKEN
HOME=$tmp/home
export HOME GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_SYSTEM=/dev/null
mkdir -p "$HOME" "$tmp/bin" "$tmp/cwd"

# the fake forge: gh keeps each request body and answers 200
cat >"$tmp/bin/gh" <<'FAKE'
#!/bin/sh
d=$(dirname "$0")/..
n=$(date +%s%N).$$
prev=
for a in "$@"; do
	if [ "$prev" = --input ]; then cp "$a" "$d/call.$n.body"; fi
	prev=$a
done
echo '{"id":"x","files":{}}'
FAKE
chmod +x "$tmp/bin/gh"

cat >"$tmp/check.py" <<'PY'
import glob, json, os, subprocess, sys

src, tmp = sys.argv[1:3]
root = tmp + "/data"
NOW = 1795089600
GID = "0123abcd0123abcd0123abcd0123abcd"
TOK = "ghp_A1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q7r8"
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

def eq(got, want):
    return None if got == want else "got %r, want %r" % (got, want)

def put(path, body):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(body)

def git(*args):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@t"] + list(args), check=True,
                   stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

def node(i, name, **more):
    return dict({"id": i, "track": "now", "name": name, "deps": [], "summary": "s " + i}, **more)

def repo(name, graph, specs=None, visibility="public", main_graph=None):
    """A clone with origin/main (main_graph, else the graph, and the node specs) and the loop's cached graph."""
    origin = "%s/origin-%s" % (tmp, name)
    git("init", "-q", "-b", "main", origin)
    put(origin + "/docs/graph.yaml", json.dumps(main_graph or graph))  # JSON is YAML
    for f, body in (specs or {}).items():
        put(origin + "/nodes/" + f, body)
    git("-C", origin, "add", "-A")
    git("-C", origin, "commit", "-q", "-m", "init")
    git("clone", "-q", origin, "%s/repos/%s" % (root, name))
    state = "%s/state/%s" % (root, name)
    put(state + "/visibility", visibility + "\n")
    put(state + "/graph.yaml", json.dumps(graph))
    return state

def spec(i, resolves=None):
    line = "**Resolves:** %s\n" % resolves if resolves else ""
    return "# %s\n\nSee #999 first.\n\n| Track | Deps | Unlocks | Size |\n|---|---|---|---|\n| now | - | - | S |\n\n%s\n## Purpose\nWith #998.\n" % (i, line)

# ---- acme/good: a valid block in an order that is neither sorted nor the graph's, hostile names, the issue sources
HOSTILE_SYS = "Zeta %s at /srv/secret/place" % TOK
LONG = "word " * 14 + TOK + " tail"
good_nodes = [node("N%02d" % k, "n%02d" % k) for k in range(1, 12)]
good_groups = [
    {"system": HOSTILE_SYS, "subsystems": [{"name": LONG, "nodes": ["N03", "N01"]},
                                           {"name": "In " + root + " here", "nodes": ["N02"]}]},
    {"system": "Alpha", "subsystems": [{"name": "Core", "nodes": ["N05", "N04"]}]},
]
specs = {}
for i, resolves in (("N01", "#523"), ("N02", "#31, #32"), ("N03", None), ("N05", "#41"), ("N06", "#42"), ("N07", "#43"),
                    ("N10", "#44"), ("N11", "#45")):
    specs["%s-%s.md" % (i, i.lower())] = spec(i, resolves)
good = repo("good", {"nodes": good_nodes, "groups": good_groups, "out_of_scope": ["OOSMARKER"], "extra_top": "TOPMARKER"},
            specs, main_graph={"nodes": good_nodes,
                               "groups": [{"system": "ORIGINMARKER", "subsystems": [{"name": "o", "nodes": ["N01"]}]}]})
put(good + "/node/N01/issue", "12 home issue\n")
put(good + "/node/N01/QUESTION.md", "Which?\n")
put(good + "/node/N05/issue", "not-a-number 7\n")
os.makedirs(good + "/node/N06/issue")  # a record that cannot be read: a folder
put(good + "/node/N07/issue", "77\n")
if os.geteuid():
    os.chmod(good + "/node/N07/issue", 0)
else:
    os.unlink(good + "/node/N07/issue")
    os.makedirs(good + "/node/N07/issue")
put(good + "/node/N08/issue", "55\n")
put(good + "/node/N09/issue", "none yet\n")
put(good + "/node/N10/issue", "\u00b2\n")
put(good + "/merged-prs.tsv", "40 node/N08-n08\n")
put(good + "/merged-prs.txt", "40\n")

# ---- acme/faulty
def sub(name, *ids):
    return {"name": name, "nodes": list(ids)}

faulty_nodes = [node("F%02d" % k, "f%02d" % k) for k in range(1, 10)] + [{"id": "X09", "track": "now"}]  # X09: unpublished
faulty_groups = [
    "not-a-mapping",
    {"system": 5, "subsystems": [sub("bad-int-system", "F01")]},
    {"system": "   ", "subsystems": [sub("bad-blank-system", "F01")]},
    {"subsystems": [sub("bad-no-system", "F01")]},
    {"system": "bad-subsystems-not-list", "subsystems": {"name": "x", "nodes": ["F01"]}},
    {"system": "First", "extra_key": "EXTRASYS", "subsystems": [
        "not-a-mapping",
        sub(["bad-list-name"], "F01"),
        sub("  ", "F01"),
        {"nodes": ["F01"]},
        {"name": "bad-nodes-not-list", "nodes": "F01"},
        {"name": "A", "extra_key": "EXTRASUB", "nodes": ["F02", "Z99", 7, {"a": 1}, ["F03"], "X09", "F02", "F01"]},
        sub("A", "F03"),
        sub("B", "F01", "F04"),
    ]},
    {"system": "First", "subsystems": [sub("bad-repeated-system", "F05")]},
    {"system": "Second", "subsystems": [sub("A", "F02", "F03", "F05")]},
]
repo("faulty", {"nodes": faulty_nodes, "groups": faulty_groups})
repo("plain", {"nodes": [node("P01", "p01")]})
repo("shaped", {"nodes": [node("S01", "s01")], "groups": {"system": "SHAPEDMARKER", "subsystems": []}})
priv = repo("priv", {"nodes": [node("H01", "PRIVNODE")],
                     "groups": [{"system": "PRIVSYSTEM", "subsystems": [sub("PRIVSUB", "H01")]}]},
            {"H01-PRIVNODE.md": spec("H01", "#4242")}, visibility="private")
put(priv + "/node/H01/issue", "4343\n")
put(tmp + "/repos", "acme/good\nacme/faulty\nacme/plain\nacme/shaped\nacme/priv\n")

def site(*args):
    env = dict(os.environ, PATH=tmp + "/bin:" + os.environ["PATH"], GH_TOKEN="faketoken")
    return subprocess.run([sys.executable, "-I", "-B", src + "/site.py"] + list(args), cwd=tmp + "/cwd", env=env,
                          stdin=subprocess.DEVNULL, capture_output=True, text=True, errors="replace", timeout=25)

out = tmp + "/out"
built = site("build", "--data-root", root, "--repos", tmp + "/repos", "--out", out, "--now", str(NOW))

def J(name):
    with open("%s/repo.acme.%s.json" % (out, name), encoding="utf-8") as f:
        return json.load(f)

def allbytes():
    fs = sorted(os.listdir(out))
    assert "repo.acme.good.json" in fs, "no repository file was built"
    return b"".join(open(os.path.join(out, f), "rb").read() for f in fs)

def absent(*marks):
    b = allbytes()
    return next(("output holds %r" % m for m in marks if m.encode() in b), None)

check("W15-AC-3 build exits 0 and writes a file for each public repository", lambda:
      eq((built.returncode, sorted(os.path.basename(p) for p in glob.glob(out + "/repo.*.json"))),
         (0, ["repo.acme.%s.json" % n for n in ("faulty", "good", "plain", "shaped")])))

# ---- W15-AC-3: the schema
GROUPS_T = {"array": {"object": {"system": "string", "subsystems": {"array": {"object": {
    "name": "string", "nodes": {"array": "string"}}}}}}}

def schema():
    with open(src + "/site-schema.json", encoding="utf-8") as f:
        return json.load(f)

check("W15-AC-3 site-schema.json names groups of a repository file (version stays 1)", lambda:
      eq((schema()["version"], schema()["files"]["repo"]["object"].get("groups")), (1, GROUPS_T)))
check("W15-AC-3 site-schema.json names issue of a node as a nullable integer", lambda:
      eq(schema()["files"]["repo"]["object"]["nodes"]["array"]["object"].get("issue"), {"nullable": "integer"}))

def validate(t, v, path="$"):
    """The first mismatch of v against the schema type t, or None."""
    if t in ("string", "integer", "boolean"):
        want = {"string": str, "integer": int, "boolean": bool}[t]
        return None if type(v) is want else path + " is not " + t
    if t == "number":
        return None if type(v) in (int, float) else path + " is not a number"
    if "nullable" in t:
        return None if v is None else validate(t["nullable"], v, path)
    if "array" in t:
        if type(v) is not list:
            return path + " is not an array"
        return next(filter(None, (validate(t["array"], x, "%s[%d]" % (path, i)) for i, x in enumerate(v))), None)
    if type(v) is not dict or set(v) != set(t["object"]):
        return path + " keys differ: " + str(sorted(set(v) ^ set(t["object"])) if type(v) is dict else v)
    return next(filter(None, (validate(k, v[n], path + "." + n) for n, k in t["object"].items())), None)

def matches(name):
    s = schema()["files"]["repo"]
    missing = [k for k, o in (("groups", s["object"]), ("issue", s["object"]["nodes"]["array"]["object"])) if k not in o]
    if missing:
        return "the schema does not name " + ", ".join(missing)
    return validate(s, J(name))

for n in ("good", "faulty", "plain", "shaped"):
    check("W15-AC-3 the file of %s matches the schema (exact keys and types)" % n, lambda n=n: matches(n))

# ---- W15-AC-3: the valid block
def cleaned(s):
    return s.replace(root, "\u2026").replace("/srv/secret/place", "\u2026").replace(TOK, "[redacted]")

def good_want():
    want = json.loads(json.dumps(good_groups))
    for s in want:
        s["system"] = cleaned(s["system"])[:80]
        for b in s["subsystems"]:
            b["name"] = cleaned(b["name"])[:80]
    return want

check("W15-AC-3 a valid block is published in its order, names filtered then cut to 80, from the loop's cached graph",
      lambda: eq(J("good")["groups"], good_want()))
check("W15-AC-3 no token, local path, other graph key or origin/main block is in the output", lambda:
      absent(TOK[4:], "ghp_", "/srv/secret", root, "OOSMARKER", "out_of_scope", "TOPMARKER", "extra_top", "ORIGINMARKER"))

# ---- W15-AC-3: the faulty block
check("W15-AC-3 faulty entries are left out and the rest published; unpublished and unknown IDs dropped; each ID in its "
      "first published subsystem only", lambda: eq(J("faulty")["groups"], [
          {"system": "First", "subsystems": [sub("A", "F02", "F01"), sub("B", "F04")]},
          {"system": "Second", "subsystems": [sub("A", "F03", "F05")]}]))
check("W15-AC-3 no extra key of an entry is published", lambda:
      absent("extra_key", "EXTRASYS", "EXTRASUB") or eq("groups" in J("faulty"), True))
check("W15-AC-3 a graph without the block gives groups []", lambda: eq(J("plain")["groups"], []))
check("W15-AC-3 a groups value that is not a list gives groups [] and nothing of it", lambda:
      eq(J("shaped")["groups"], []) or absent("SHAPEDMARKER"))
check("W15-AC-3 none of a private repository's names or issue numbers is in the output, and the public ones have groups",
      lambda: absent("PRIVSYSTEM", "PRIVSUB", "PRIVNODE", "acme/priv", "4242", "4343") or eq("groups" in J("good"), True))

# ---- W15-AC-4
def issue(i):
    return next(n for n in J("good")["nodes"] if n["id"] == i)["issue"]

for i, want, what in (
        ("N01", 12, "the recorded home issue comes before the Resolves number"),
        ("N08", 55, "the recorded home issue of a merged node without a spec"),
        ("N02", 31, "without a record, the first number on the Resolves line"),
        ("N11", 45, "without a node folder, the Resolves number"),
        ("N03", None, "null when the spec has no Resolves line and there is no record"),
        ("N04", None, "null with neither a record nor a spec"),
        ("N05", 41, "a non-numeric record gives the Resolves number"),
        ("N06", 42, "a record that is a folder gives the Resolves number"),
        ("N07", 43, "an unreadable record gives the Resolves number"),
        ("N09", None, "a non-numeric record without a spec gives null"),
        ("N10", 44, "a record of a non-ASCII digit gives the Resolves number")):
    check("W15-AC-4 %s: %s" % (i, what), lambda i=i, want=want: eq(issue(i), want))

# ---- W15-AC-5
def publish(now):
    before = set(glob.glob(tmp + "/call.*.body"))
    r = site("publish", "--data-root", root, "--repos", tmp + "/repos", "--gist", GID, "--now", str(now))
    new = sorted(set(glob.glob(tmp + "/call.*.body")) - before)
    bodies = []
    for p in new:
        with open(p, encoding="utf-8") as f:
            bodies.append(json.load(f)["files"])
    return r.returncode, bodies

GOOD = "repo.acme.good.json"
rc1, b1 = publish(NOW)
put(good + "/visibility", "private\n")
rc2, b2 = publish(NOW + 100)

def held_both():
    d = json.loads(b1[0][GOOD]["content"])
    numbers = {n["id"]: n.get("issue") for n in d["nodes"]}
    return eq((rc1, len(b1), d.get("groups"), numbers.get("N01"), numbers.get("N02")), (0, 1, good_want(), 12, 31))

check("W15-AC-5 while public, the published file holds the groups and the issue numbers", held_both)
check("W15-AC-5 after the loss of visibility that file, groups and issue numbers included, is removed from the gist",
      lambda: held_both() or eq((rc2, len(b2), GOOD in b2[0] and b2[0][GOOD] is None,
                                 GOOD in json.loads(b2[0]["manifest.json"]["content"])["files"],
                                 "Alpha" in json.dumps(b2[0])), (0, 1, True, False, False)))

# ---- W15-AC-3: a name that cannot be written as UTF-8 (the YAML escape of an unpaired surrogate) is a faulty entry.
# acme/surrogate, built on its own: the good ID of each left-out entry comes again later, so it must not be placed by it.
repo("surrogate", {"nodes": [node("U01", "u01"), node("U02", "u02")], "groups": [
    {"system": "x\ud800", "subsystems": [sub("in-bad-system", "U01")]},
    {"system": "Kept", "subsystems": [sub("y\ud800", "U02"), sub("Ok", "U01", "U02")]},
]})
put(tmp + "/repos-surrogate", "acme/surrogate\n")
out = tmp + "/out-surrogate"
site("build", "--data-root", root, "--repos", tmp + "/repos-surrogate", "--out", out, "--now", str(NOW))

check("W15-AC-3 a system or subsystem name holding an unpaired surrogate is left out, places no ID, and the rest of the "
      "file is published", lambda: eq((J("surrogate")["groups"], [n["id"] for n in J("surrogate")["nodes"]]),
                                      ([{"system": "Kept", "subsystems": [sub("Ok", "U01", "U02")]}], ["U01", "U02"])))

sys.exit(1 if fails else 0)
PY
python3 -I -B "$tmp/check.py" "$src" "$tmp"
rc=$?
[ "$rc" -le 1 ] || echo "FAIL: W15 the check harness itself failed (rc $rc)"
[ "$rc" -eq 0 ] || { echo "site-w15: failed"; exit 1; }
echo "all checks passed"
