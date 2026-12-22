#!/usr/bin/env python3
"""The cases of scheduler/forge-g14.test.sh, the fix of slice 1 (G14-AC-2): the `auto_merge` and `labels` keys of `pr list --fields`
when the GitHub backend reads `gh pr list --json autoMergeRequest,labels`, and `complete` of `pr files` at GitHub's cap of 3000
files. Run beside g14.py and g14b.py.

  g14c.py <workdir> <git>    run every case and print one PASS:/FAIL: line per check (details after the name), then "DONE".

<workdir> is made as g14.py's is (bin/gh: the emulator fakegh.py; the GitHub backend over its state <workdir>/gh-state, repository
acme/widgets; the fake forge over <workdir>/fake-state). Each backend is driven through the Python interface (forge.open(spec).
pr_list(state=, fields=[...]), pr_view(number=), pr_files(number=)) and the CLI (`forge.py --repo SPEC pr list --state all --fields
a --fields b`, `pr view --number N`, `pr files --number N`). This file does not import g14.py (that file runs its cases at import).

THE SHAPES THIS FILE ASSUMES OF THE FAKE WORLD (those of g14.py's header, plus):
  prs.json     a PR may hold "auto_merge_by_app": true: `gh pr list --json autoMergeRequest` then gives `enabledBy` in gh's real Author
               shape of a Bot, {"is_bot": true, "login": "app/<slug>"} (no id, no [bot]; the slug is the stored enabled_by without its
               [bot]). A PR whose auto_merge enabled_by is a user's login gets a user's Author shape ({"id", "is_bot": false, "login",
               "name"}). The REST forms (pulls/N for pr view, pulls[...] for pr list without fields) give the login with [bot] as ever.
  files.json   3000 rows for a PR: the emulator pages them (one `gh api --paginate` call, pages of $FAKE_GH_PAGE entries); the fake
               forge reads the list; the PR's "changed_files" is the number it changes. Written by this file's setup() (no generator).
The world of setup(): PR 5 (auto-merge off, labels noodle/node, bug, area/forge), PR 6 (auto-merge on by noodlebot[bot], an App, labels
none), PR 22 (open, auto-merge on by the user ada, labels zeta, alpha), PR 24 (open, auto-merge on by the App other-app[bot], labels
beta), PR 23 (open, changed_files 3000, 3000 files listed).
THE RESULTS THE CASES FIX: pr list with fields gives, for each PR, "auto_merge" = {"method": "squash", "enabled_by": "<slug>[bot]"}
for an App (the same as pr view and the REST pr list give), {"method": "squash", "enabled_by": "<login>"} for a user, null when off,
and "labels" = the sorted names; pr files of a PR that changes exactly as many files as the forge lists (3000, the cap) is complete
true (false only when the forge lists fewer files than the PR changes).
"""
import json
import os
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

fails = 0
BOT = "noodlebot[bot]"
ALL_CAPS = ["pin", "resolve_threads", "site", "visibility"]
SQ = "squash"
# number -> (auto_merge as the interface gives it, labels sorted)
WANT = {5: (None, ["area/forge", "bug", "noodle/node"]),
        6: ({"method": SQ, "enabled_by": BOT}, []),
        22: ({"method": SQ, "enabled_by": "ada"}, ["alpha", "zeta"]),
        24: ({"method": SQ, "enabled_by": "other-app[bot]"}, ["beta"])}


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


def get(b, name):
    return json.load(open(os.path.join(STATE[b], name + ".json")))


def setup(b):
    shutil.rmtree(STATE[b], ignore_errors=True)
    shutil.copytree(os.path.join(HERE, "fixture"), STATE[b])
    fj = get(b, "forge")
    fj["capabilities"] = ALL_CAPS + ["auto_merge", "commit_status"]
    put(b, "forge", fj)
    prs = get(b, "prs")
    for p in prs:
        if p["number"] == 5:
            p.update(auto_merge=None, labels=["noodle/node", "bug", "area/forge"])
        if p["number"] == 6:
            p.update(auto_merge={"method": SQ, "enabled_by": BOT}, auto_merge_by_app=True, labels=[])
    base = {"title": "T", "body": "B", "state": "open", "base": "main", "mergeable": "UNKNOWN", "created_at": "2026-05-03T10:00:00Z",
            "merged_at": None, "closed_at": None, "author": {"login": "ada", "is_bot": False, "is_owner": False}}
    prs.append(dict(base, number=22, head="user/pr", head_sha="3" * 40, auto_merge={"method": SQ, "enabled_by": "ada"},
                    labels=["zeta", "alpha"]))
    prs.append(dict(base, number=24, head="other/pr", head_sha="4" * 40, auto_merge={"method": SQ, "enabled_by": "other-app[bot]"},
                    auto_merge_by_app=True, labels=["beta"]))
    prs.append(dict(base, number=23, head="cap/pr", head_sha="7" * 40, changed_files=3000))
    put(b, "prs", prs)
    put(b, "files", {"23": [{"path": "d%02d/f%04d.txt" % (i // 100, i), "status": "added", "previous_path": None} for i in range(3000)]})


class Res:
    def __init__(self, rc, value=None, exc="", msg="", out="", err=""):
        self.rc, self.value, self.exc, self.msg, self.out, self.err = rc, value, exc, msg, out, err

    def brief(self):
        return "rc=%s %s %r stdout=%r" % (self.rc, self.exc, (self.msg or self.err)[:140], self.out[:40])


def call_py(b, op, kw):
    try:
        v = getattr(forge.open(SPEC[b]), op.replace(" ", "_"))(**kw)
        return Res(0, value=json.loads(json.dumps(v, default=str)))
    except BaseException as e:  # noqa: BLE001 (a failed call is a failed case, never a crash of the harness)
        return Res(1, exc=type(e).__name__, msg=str(e))


def call_cli(b, op, kw):
    args = []
    for k, v in kw.items():
        for one in (v if isinstance(v, list) else [v]):  # a list argument is the flag repeated
            args += ["--" + k.replace("_", "-"), str(one)]
    r = subprocess.run([sys.executable, "-I", os.path.join(SCHED, "forge.py"), "--repo", SPEC[b]] + op.split(" ", 1) + args,
                       capture_output=True, text=True, timeout=120, stdin=subprocess.DEVNULL)
    try:
        v = json.loads(r.stdout) if r.stdout.strip() else None
    except ValueError:
        v = None
    return Res(r.returncode, value=v, out=r.stdout, err=r.stderr)


def read(b, mode, op, kw):
    res = (call_py if mode == "py" else call_cli)(b, op, kw)
    return res.value if res.rc == 0 else res


def list_fields_case(b, mode, fields):
    name = "G14-AC-2: %s pr list --fields %s gives auto_merge as pr view does (an App as <slug>[bot], a user as the login, null off) " \
           "and sorted labels, %s" % (mode, ",".join(fields), b)
    setup(b)
    lst = read(b, mode, "pr list", {"state": "all", "fields": fields})
    if not isinstance(lst, list):
        return report(False, name, "pr list: %s" % (lst.brief() if isinstance(lst, Res) else lst))
    why = []
    if "number" in fields:
        by = {r.get("number"): r for r in lst}
        for n, (am, labels) in sorted(WANT.items()):
            r = by.get(n)
            if r is None:
                why.append("pr %d is not listed" % n)
                continue
            if "auto_merge" in fields and r.get("auto_merge", "<MISSING>") != am:
                why.append("pr %d auto_merge %r, want %r" % (n, r.get("auto_merge", "<MISSING>"), am))
            if "labels" in fields and r.get("labels", "<MISSING>") != labels:
                why.append("pr %d labels %r, want %r" % (n, r.get("labels", "<MISSING>"), labels))
    else:
        for k in fields:
            vals = [json.dumps(r.get(k, "<MISSING>"), sort_keys=True) for r in lst]
            want = [json.dumps(w[0 if k == "auto_merge" else 1], sort_keys=True) for w in WANT.values()]
            miss = [w for w in want if w not in vals]
            if miss:
                why.append("%s: the values %s are not in the list's %s" % (k, miss, sorted(vals)))
    report(not why, name, "; ".join(why[:6]))


def view_agrees_case(b, mode):
    name = "G14-AC-2: %s pr list --fields number,auto_merge,labels gives the same enabled_by as pr view of the same PR, %s" % (mode, b)
    setup(b)
    lst = read(b, mode, "pr list", {"state": "all", "fields": ["number", "auto_merge", "labels"]})
    why = []
    if not isinstance(lst, list):
        return report(False, name, "pr list: %s" % (lst.brief() if isinstance(lst, Res) else lst))
    by = {r.get("number"): r for r in lst}
    for n in (6, 22, 24):
        v = read(b, mode, "pr view", {"number": n})
        am = (v or {}).get("auto_merge") if isinstance(v, dict) else None
        lam = (by.get(n) or {}).get("auto_merge")
        if not isinstance(am, dict) or am != lam:
            why.append("pr %d: pr view auto_merge %r, pr list %r" % (n, am, lam))
        elif am["enabled_by"] != WANT[n][0]["enabled_by"]:
            why.append("pr %d: enabled_by %r, want %r" % (n, am["enabled_by"], WANT[n][0]["enabled_by"]))
    report(not why, name, "; ".join(why))


def files_cap_case(b, mode):
    name = "G14-AC-2: %s pr files of a PR that changes 3000 files with 3000 listed (GitHub's cap) is complete true, %s" % (mode, b)
    setup(b)
    v = read(b, mode, "pr files", {"number": 23})
    why = []
    if isinstance(v, Res):
        why.append("pr files 23: %s" % v.brief())
    elif not isinstance(v, dict) or v.get("complete") is not True:
        why.append("complete is %r, want true (3000 changed, 3000 listed)" % ((v or {}).get("complete") if isinstance(v, dict) else v,))
    elif len(v.get("files") or []) != 3000:
        why.append("%d files given, want 3000" % len(v.get("files") or []))
    report(not why, name, "; ".join(why))


def main():
    for b in BACKENDS:
        for mode in MODES:
            for fields in (["number", "auto_merge", "labels"], ["auto_merge"], ["labels"]):
                section(list_fields_case, b, mode, fields)
            section(view_agrees_case, b, mode)
            section(files_cap_case, b, mode)
    print("DONE")


main()
