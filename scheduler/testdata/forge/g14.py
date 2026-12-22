#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh. Slice 1: G14-AC-1 and G14-AC-2 (pr auto-merge, pr auto-merge-off, `auto_merge` and
`labels` of pr view and pr list, pr files, the README rows of the three operations).

  g14.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> holds what forge-g14.test.sh made: bin/gh (the emulator fakegh.py, recording each call in <state>/calls.jsonl). The
GitHub backend runs over the emulator (state <workdir>/gh-state, repository acme/widgets), the fake forge over
<workdir>/fake-state (its calls are recorded by fake.py in <workdir>/fake-calls.jsonl, $FAKE_FORGE_CALLS). Each backend is driven
through the Python interface (forge.open(spec).pr_auto_merge(number=, head=), pr_auto_merge_off(number=), pr_files(number=),
pr_view, pr_list) and through the CLI (`forge.py --repo SPEC pr auto-merge --number N --head SHA`, `pr auto-merge-off --number N`,
`pr files --number N`; the result is one JSON value on stdout). Environment: GH_TOKEN and NOODLEBOT_FORGE* are unset by the caller;
HOME is a scratch folder. Later slices append their cases above main().

THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD (testdata/forge/world.py, the state folder; fake.py and fakegh.py serve them):
  prs.json     a PR may hold "auto_merge" ({"method": "squash", "enabled_by": login} or null), "labels" ([name], any order),
               "merge_state" ("CLEAN": the forge would merge the PR now, so it refuses to turn auto-merge on; absent: not
               mergeable yet) and "changed_files" (how many files the PR changes; absent = the number files.json lists).
  files.json   (new) {"<pr number>": [{"path", "status", "previous_path"}]}: the files the forge lists for the PR, in its order
               (status added|modified|removed|renamed; previous_path null unless renamed). The GitHub emulator pages
               GET pulls/N/files (per_page up to 100, page=P; --paginate pages of $FAKE_GH_PAGE = 2) and gives a renamed file's
               `previous_filename`. A PR whose "changed_files" exceeds the files listed is the truncated list (GitHub lists at most
               3000 files, and the PR's `changed_files` says how many it changes): the fake gh serves `changed_files` in the
               REST answer of pulls/N, the fake forge compares the two itself; `complete` is false then. No 3000 real rows.
  forge.json   "allow_auto_merge": false = the repository does not allow auto-merge (the emulator refuses the GraphQL mutation with
               "Auto merge is not allowed for this repository"; absent = allowed). "capabilities": the fake forge's capability list;
               a fake forge has auto_merge only when the list names it (world.ALL_CAPS, the default list, does not), so setup()
               writes the four of ALL_CAPS plus auto_merge and commit_status, and the "without" cases drop auto_merge.
The world of setup(): the fixture's PRs 4 (closed), 5 (open, head 5*40, labels noodle/node, bug, area/forge, auto-merge off, 230
files in all with one rename), 6 (open, head 6*40, auto-merge on by noodlebot[bot], no labels, a rename and one more file) and 7
(merged); PR 20 (open, head 2*40... merge_state CLEAN, no files), PR 21 (open, head 1*40, 5 files listed, changed_files 3200).
The GitHub emulator's GraphQL answer to a mutation holds no auto_merge: the caller reads the PR again. A failed mutation is `gh api
graphql`'s: the errors body on stdout, `gh: <message>` on stderr (no HTTP status), exit 1.
The operations' shapes: pr_auto_merge(number=, head=) and pr_auto_merge_off(number=) return {"number": N, "auto_merge": {"method":
"squash", "enabled_by": "noodlebot[bot]"} | null}; pr_files(number=) returns {"files": [{"path", "status", "previous_path"}],
"complete": bool}; pr_view and pr_list give "auto_merge" (the same object | null) and "labels" (sorted names) on every PR. A failed
call is exit 1 / ForgeError with the forge's message; the repository not allowing auto-merge (GitHub) and a fake forge without the
capability are exit 3 / forge.CapabilityOff with `forge <name> lacks auto_merge`.
"""
import json
import os
import re
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
SCHED = os.path.dirname(os.path.dirname(HERE))
WORK = os.path.abspath(sys.argv[1])
REAL_GIT = sys.argv[2]
sys.path.insert(0, SCHED)
sys.path.insert(0, HERE)

GH_STATE = os.path.join(WORK, "gh-state")
FK_STATE = os.path.join(WORK, "fake-state")
FK_CALLS = os.path.join(WORK, "fake-calls.jsonl")
STATE = {"github": GH_STATE, "fake": FK_STATE}
SPEC = {"github": "acme/widgets", "fake": "fake:" + FK_STATE}
BACKENDS = ("github", "fake")
MODES = ("py", "cli")

os.environ["FAKE_GH_DIR"] = GH_STATE
os.environ["FAKE_FORGE_CALLS"] = FK_CALLS
os.environ["PATH"] = os.path.join(WORK, "bin") + ":" + os.environ["PATH"]

import forge  # noqa: E402

BV = getattr(forge, "BadValue", None)
CO = getattr(forge, "CapabilityOff", None)
RF = getattr(forge, "Refused", None)
fails = 0
BOT = "noodlebot[bot]"
SHA5, SHA6, SHA20, SHA21, WRONG = "5" * 40, "6" * 40, "2" * 40, "1" * 40, "9" * 40
ALL_CAPS = ["pin", "resolve_threads", "site", "visibility"]
OLD_KEYS = ["number", "title", "body", "state", "head", "head_sha", "base", "mergeable", "created_at", "merged_at", "closed_at"]


def report(ok, name, detail=""):
    global fails
    if ok:
        print("PASS: " + name)
    else:
        fails += 1
        print("FAIL: %s%s" % (name, (": " + detail) if detail else ""))
    sys.stdout.flush()


def section(fn, *a):
    try:
        fn(*a)
    except BaseException as e:  # noqa: BLE001 (a crash of a section is a FAIL line, never a crash of the harness)
        report(False, "%s: the cases ran to their end" % fn.__name__, "%s: %s" % (type(e).__name__, e))


def put(b, name, value):
    with open(os.path.join(STATE[b], name + ".json"), "w") as f:
        json.dump(value, f)


def get(b, name, empty=None):
    p = os.path.join(STATE[b], name + ".json")
    return json.load(open(p)) if os.path.exists(p) else empty


def setup(b, caps=True, **forge_edit):
    """A fresh state for backend b (see the header). caps False: the fake forge's list lacks auto_merge."""
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    if os.path.exists(FK_CALLS):
        os.remove(FK_CALLS)
    fj = get(b, "forge")
    fj["capabilities"] = ALL_CAPS + (["auto_merge", "commit_status"] if caps else ["commit_status"])
    fj.update(forge_edit)
    put(b, "forge", fj)
    prs = get(b, "prs")
    for p in prs:
        if p["number"] == 5:
            p.update(auto_merge=None, labels=["noodle/node", "bug", "area/forge"])
        if p["number"] == 6:
            p.update(auto_merge={"method": "squash", "enabled_by": BOT}, labels=[])
    base = {"title": "T", "body": "B", "state": "open", "base": "main", "mergeable": "UNKNOWN", "created_at": "2026-05-03T10:00:00Z",
            "merged_at": None, "closed_at": None, "author": {"login": "ada", "is_bot": False, "is_owner": False}}
    prs.append(dict(base, number=20, head="clean/pr", head_sha=SHA20, merge_state="CLEAN"))
    prs.append(dict(base, number=21, head="big/pr", head_sha=SHA21, changed_files=3200))
    put(b, "prs", prs)
    big = [{"path": "src/f%03d.py" % i, "status": "added" if i % 2 else "modified", "previous_path": None} for i in range(229)]
    big.append({"path": "docs/new name.md", "status": "renamed", "previous_path": "docs/old name.md"})
    put(b, "files", {"5": big,
                     "6": [{"path": "new/name.py", "status": "renamed", "previous_path": "old/name.py"},
                           {"path": "README.md", "status": "modified", "previous_path": None}],
                     "21": [{"path": "a%d.txt" % i, "status": "added", "previous_path": None} for i in range(5)]})


def calls(b):
    p = os.path.join(GH_STATE, "calls.jsonl") if b == "github" else FK_CALLS
    return [json.loads(l) for l in open(p) if l.strip()] if os.path.exists(p) else []


def writes(res):
    """The calls of the GitHub backend that change the forge."""
    return [c for c in res.calls if c.get("method") in ("POST", "PUT", "PATCH", "DELETE")]


def automerge_calls(res):
    return [c for c in writes(res) if (c.get("path") or "") == "graphql"
            and "enablePullRequestAutoMerge" in ((c.get("body") or {}).get("query") or "")]


class Res:
    """rc: 0 done, 1 a failed call, 2 a rejected value, 3 a capability off, 4 refused, -1 never ran. value: the result (JSON)."""

    def __init__(self, rc, b, value=None, exc="", msg="", out="", err=""):
        self.rc, self.value, self.exc, self.msg, self.out, self.err = rc, value, exc, msg, out, err
        self.calls = calls(b)

    def brief(self):
        return "rc=%s %s %r stdout=%r calls=%d" % (self.rc, self.exc, (self.msg or self.err)[:140], self.out[:40], len(self.calls))

    @property
    def text(self):
        return self.msg if self.exc else self.err


def method_of(op):
    return op.replace(" ", "_").replace("-", "_")


def call_py(b, op, kw):
    try:
        v = getattr(forge.open(SPEC[b]), method_of(op))(**kw)
        return Res(0, b, value=json.loads(json.dumps(v, default=str)))
    except BaseException as e:  # noqa: BLE001 (a missing method is a failed case, never a crash of the harness)
        rc = 2 if (BV is not None and isinstance(e, BV)) else 3 if (CO is not None and isinstance(e, CO)) else \
            4 if (RF is not None and isinstance(e, RF)) else 1
        return Res(rc, b, exc=type(e).__name__, msg=str(e))


def call_cli(b, op, kw):
    args = []
    for k, v in kw.items():
        args += ["--" + k.replace("_", "-"), str(v)]
    r = subprocess.run([sys.executable, "-I", os.path.join(SCHED, "forge.py"), "--repo", SPEC[b]] + op.split(" ", 1) + args,
                       capture_output=True, text=True, timeout=60, stdin=subprocess.DEVNULL)
    try:
        v = json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        v = None
    return Res(r.returncode, b, value=v, out=r.stdout, err=r.stderr)


def call(b, mode, op, kw):
    return (call_py if mode == "py" else call_cli)(b, op, kw)


def read(b, mode, op, kw):
    res = call(b, mode, op, kw)
    return res.value if res.rc == 0 else None


def ok_result(res, mode):
    why = []
    if res.rc != 0:
        why.append("failed: %s" % res.brief())
    if mode == "cli" and res.rc == 0 and not res.out.strip():
        why.append("no JSON on stdout")
    return why


def failed_call(res, mode, mention, one_line=False):
    """A failed call (exit 1, never a rejected value or a capability): nothing on stdout, a message that names every `mention`."""
    why = []
    if res.rc != 1 or res.exc == "AttributeError" or "usage:" in res.text:
        return ["not a failed call of an operation that exists: %s" % res.brief()]
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty: %r" % res.out[:60])
    missing = [m for m in mention if m not in res.text]
    if missing:
        why.append("the message does not name %s: %r" % (missing, res.text[:200]))
    if one_line and mode == "cli" and len(res.err.strip().splitlines()) != 1:
        why.append("stderr is not one line: %r" % res.err[:200])
    return why


def cap_off(res, mode, backend, capability):
    why = []
    if res.rc != 3 or res.exc == "AttributeError":
        return ["not a capability refusal (exit 3): %s" % res.brief()]
    if "forge %s lacks %s" % (backend, capability) not in res.text:
        why.append("the message is not `forge %s lacks %s`: %r" % (backend, capability, res.text[:140]))
    if mode == "cli" and res.out.strip():
        why.append("stdout not empty: %r" % res.out[:60])
    return why


def state_of(b):
    return {n: get(b, n) for n in ("prs", "files", "forge")}


def am_of(b, mode, n):
    v = read(b, mode, "pr view", {"number": n})
    return v.get("auto_merge", "<MISSING auto_merge>") if isinstance(v, dict) else "<no pr view>"


# ---- G14-AC-1: pr auto-merge and pr auto-merge-off -----------------------------------------------------------------------
ON = {"method": "squash", "enabled_by": BOT}


def am_on_case(b, mode):
    name = "G14-AC-1: %s pr auto-merge --number 5 --head <its head> on a PR not yet mergeable, %s: auto_merge on, read back" % (mode, b)
    setup(b)
    res = call(b, mode, "pr auto-merge", {"number": 5, "head": SHA5})
    why = ok_result(res, mode)
    if res.rc == 0 and res.value != {"number": 5, "auto_merge": ON}:
        why.append("the result is %r, want %r" % (res.value, {"number": 5, "auto_merge": ON}))
    got = am_of(b, mode, 5)
    if res.rc == 0 and got != ON:
        why.append("pr view auto_merge is %r, want %r" % (got, ON))
    if b == "github":
        em = automerge_calls(res)
        if len(em) != 1 or len(writes(res)) != 1:
            why.append("%d enablePullRequestAutoMerge calls and %d writes in all, want one call" % (len(em), len(writes(res))))
        else:
            body = em[0].get("body") or {}
            q, var = body.get("query") or "", body.get("variables") or {}
            vals = [v for v in var.values() if isinstance(v, str)]
            if not (re.search(r"mergeMethod:\s*SQUASH\b", q) or ("SQUASH" in vals and re.search(r"mergeMethod:\s*\$", q))):
                why.append("the query does not set mergeMethod SQUASH: %r" % q[:200])
            if not re.search(r"expectedHeadOid:\s*\$\w+", q) or SHA5 not in vals:
                why.append("expectedHeadOid is not a variable holding the sha: query %r variables %r" % (q[:200], var))
            if not any(v == "PR_node_5" for v in vals):
                why.append("the PR's node id is not a variable: %r" % (var,))
            if SHA5 in q or "PR_node_5" in q or re.search(r"\b[0-9a-f]{40}\b", q):
                why.append("a value is spliced into the query text: %r" % q[:200])
    report(not why, name, "; ".join(why))


def am_wrong_head_case(b, mode):
    name = "G14-AC-1: %s pr auto-merge with another head than the PR's, %s: exit 1 naming both shas, auto-merge stays off" % (mode, b)
    setup(b)
    before = state_of(b)
    res = call(b, mode, "pr auto-merge", {"number": 5, "head": WRONG})
    why = failed_call(res, mode, [SHA5, WRONG], one_line=True)
    if state_of(b) != before:
        why.append("the world changed")
    got = am_of(b, mode, 5)
    if got is not None:
        why.append("pr view auto_merge is %r, want null" % (got,))
    report(not why, name, "; ".join(why))


def am_clean_case(b, mode):
    name = "G14-AC-1: %s pr auto-merge of a PR that is already mergeable (clean status), %s: exit 1 with the forge's message, no result" % (mode, b)
    setup(b)
    before = state_of(b)
    res = call(b, mode, "pr auto-merge", {"number": 20, "head": SHA20})
    why = failed_call(res, mode, ["clean status"])
    if res.rc == 1 and res.value is not None:
        why.append("a result was given: %r" % (res.value,))
    if state_of(b) != before:
        why.append("the world changed")
    report(not why, name, "; ".join(why))


def am_capability_case(b, mode):
    if b == "github":
        name = "G14-AC-1: %s pr auto-merge on a repository that does not allow auto-merge, github: exit 3 `forge github lacks auto_merge`, nothing changed" % mode
        setup(b, allow_auto_merge=False)
    else:
        name = "G14-AC-1: %s pr auto-merge on a fake forge without the auto_merge capability: exit 3 `forge fake lacks auto_merge`, nothing changed" % mode
        setup(b, caps=False)
    before = state_of(b)
    res = call(b, mode, "pr auto-merge", {"number": 5, "head": SHA5})
    why = cap_off(res, mode, b, "auto_merge")
    if state_of(b) != before:
        why.append("the world changed")
    if b == "github" and automerge_calls(res) and len(writes(res)) != 1:
        why.append("more than the one refused call was sent")
    report(not why, name, "; ".join(why))


def am_off_case(b, mode, n, was_on):
    name = "G14-AC-1: %s pr auto-merge-off of a PR with auto-merge %s, %s: prints auto_merge null, read back null" % (
        mode, "on" if was_on else "already off", b)
    setup(b)
    res = call(b, mode, "pr auto-merge-off", {"number": n})
    why = ok_result(res, mode)
    if res.rc == 0 and res.value != {"number": n, "auto_merge": None}:
        why.append("the result is %r, want %r" % (res.value, {"number": n, "auto_merge": None}))
    got = am_of(b, mode, n)
    if got is not None:
        why.append("pr view auto_merge is %r, want null" % (got,))
    report(not why, name, "; ".join(why))


def ac1():
    for b in BACKENDS:
        for mode in MODES:
            section(am_on_case, b, mode)
            section(am_wrong_head_case, b, mode)
            section(am_clean_case, b, mode)
            section(am_capability_case, b, mode)
            section(am_off_case, b, mode, 6, True)
            section(am_off_case, b, mode, 5, False)


# ---- G14-AC-2: auto_merge and labels of pr view and pr list, pr files --------------------------------------------------------
def view_keys_case(b, mode):
    name = "G14-AC-2: %s pr view gives auto_merge (null when off, else method and who) and labels (sorted), the old keys unchanged, %s" % (mode, b)
    setup(b)
    why = []
    prs = {p["number"]: p for p in get(b, "prs")}
    for n, am, labels in ((5, None, ["area/forge", "bug", "noodle/node"]), (6, ON, []), (7, None, [])):
        v = read(b, mode, "pr view", {"number": n})
        if not isinstance(v, dict):
            why.append("pr view %d: no result" % n)
            continue
        if v.get("auto_merge", "<MISSING>") != am:
            why.append("pr %d auto_merge %r, want %r" % (n, v.get("auto_merge", "<MISSING>"), am))
        if v.get("labels", "<MISSING>") != labels:
            why.append("pr %d labels %r, want %r" % (n, v.get("labels", "<MISSING>"), labels))
        for k in OLD_KEYS:
            if v.get(k, "<MISSING %s>" % k) != prs[n][k]:
                why.append("pr %d key %s is %r, want %r" % (n, k, v.get(k, "<MISSING>"), prs[n][k]))
        if (v.get("author") or {}).get("login") != prs[n]["author"]["login"] or not v.get("url"):
            why.append("pr %d author or url changed: %r" % (n, v.get("author")))
    report(not why, name, "; ".join(why[:6]))


def list_keys_case(b, mode):
    name = "G14-AC-2: %s pr list gives auto_merge and labels on every PR, the old keys unchanged, %s" % (mode, b)
    setup(b)
    why = []
    prs = {p["number"]: p for p in get(b, "prs")}
    lst = read(b, mode, "pr list", {"state": "all"})
    if not isinstance(lst, list) or sorted(p.get("number") for p in lst) != sorted(prs):
        return report(False, name, "pr list state all gives %r" % ([p.get("number") for p in lst] if isinstance(lst, list) else lst))
    for v in lst:
        n = v["number"]
        am = v.get("auto_merge", "<MISSING>")
        labels = v.get("labels", "<MISSING>")
        want_am = ON if n == 6 else None
        if am != want_am:
            why.append("pr %d auto_merge %r, want %r" % (n, am, want_am))
        want_labels = sorted(prs[n].get("labels") or [])
        if labels != want_labels:
            why.append("pr %d labels %r, want %r" % (n, labels, want_labels))
        for k in OLD_KEYS:
            if v.get(k, "<MISSING %s>" % k) != prs[n][k]:
                why.append("pr %d key %s is %r, want %r" % (n, k, v.get(k, "<MISSING>"), prs[n][k]))
    report(not why, name, "; ".join(why[:6]))


def files_case(b, mode):
    name = "G14-AC-2: %s pr files gives every changed path over all pages, a rename's both paths, complete true, %s" % (mode, b)
    setup(b)
    why = []
    v = read(b, mode, "pr files", {"number": 5})
    want = get(b, "files")["5"]
    if not isinstance(v, dict) or set(v) != {"files", "complete"}:
        why.append("pr files 5 is not {files, complete}: %r" % (str(v)[:100],))
    else:
        rows = v["files"]
        if v["complete"] is not True:
            why.append("complete is %r, want true" % (v["complete"],))
        if not isinstance(rows, list) or any(not isinstance(r, dict) or set(r) != {"path", "status", "previous_path"} for r in rows):
            why.append("a file is not {path, status, previous_path}")
        elif sorted((r["path"], r["status"], r["previous_path"]) for r in rows) != sorted((r["path"], r["status"], r["previous_path"]) for r in want):
            why.append("%d files, want the %d listed (paths, statuses, previous paths)" % (len(rows), len(want)))
    v6 = read(b, mode, "pr files", {"number": 6})
    want6 = [{"path": "new/name.py", "status": "renamed", "previous_path": "old/name.py"},
             {"path": "README.md", "status": "modified", "previous_path": None}]
    if not isinstance(v6, dict) or sorted(map(json.dumps, v6.get("files") or []), key=str) != sorted(map(json.dumps, want6)) or v6.get("complete") is not True:
        why.append("pr files 6 is %r, want the rename (both paths) and README.md, complete true" % (str(v6)[:200],))
    v20 = read(b, mode, "pr files", {"number": 20})
    if v20 != {"files": [], "complete": True}:
        why.append("pr files 20 (no files) is %r" % (v20,))
    report(not why, name, "; ".join(why))


def files_truncated_case(b, mode):
    name = "G14-AC-2: %s pr files of a PR that changes more files than the forge lists: complete false, the listed files given, %s" % (mode, b)
    setup(b)
    v = read(b, mode, "pr files", {"number": 21})
    why = []
    if not isinstance(v, dict) or v.get("complete") is not False:
        why.append("pr files 21 is %r, want complete false" % (str(v)[:160],))
    elif sorted(r.get("path") for r in v.get("files") or []) != ["a%d.txt" % i for i in range(5)]:
        why.append("the files given are %r" % ([r.get("path") for r in v.get("files") or []],))
    report(not why, name, "; ".join(why))


def ac2():
    for b in BACKENDS:
        for mode in MODES:
            section(view_keys_case, b, mode)
            section(list_keys_case, b, mode)
            section(files_case, b, mode)
            section(files_truncated_case, b, mode)


# ---- the README rows of the new operations (G14-AC-1) ----------------------------------------------------------------------
def readme_rows():
    text = open(os.path.join(SCHED, "forges", "README.md")).read()
    m = re.search(r"^## Operations\s*$(.*?)(?=^## |\Z)", text, re.M | re.S)
    rows = []
    for l in (m.group(1) if m else "").splitlines():
        l = l.strip()
        if l.startswith("|"):
            rows.append([c.strip() for c in l.strip("|").split("|")])
    return rows


def readme():
    rows = readme_rows()
    for op in ("pr auto-merge", "pr auto-merge-off", "pr files"):
        row = [r for r in rows if r and r[0].strip("`") == op]
        why = []
        if len(row) != 1 or len(row[0]) != 5:
            why.append("%d rows with five cells for `%s`" % (len(row), op))
        else:
            for col, cell in zip(("GitHub", "GitLab", "Gitea", "Forgejo"), row[0][1:]):
                if not (re.search(r"\]\(https://[^)\s]+\)", cell) or cell.startswith("none: capability off")):
                    why.append("%s: %r" % (col, cell[:60]))
        report(not why, "G14-AC-1: scheduler/forges/README.md has a row for `%s` with four filled cells (links to API documentation)" % op,
               "; ".join(why))


def main():
    section(ac1)
    section(ac2)
    section(readme)
    print("DONE")


main()
